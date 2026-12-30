using System.Collections.Concurrent;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using LibSwitchboard.Api;
using NetCord.Rest;

namespace switchboard.Connections;

/// <summary>
/// The small web server where people sign in with Discord. A reverse proxy in front of it has to provide https.
/// </summary>
public class CallbackServer(ConnectionService connections, DiscordOAuth discord, string publicUrl, int port)
{
    private const string Cookie = "__Host-switchboard-state";
    private static readonly TimeSpan StateLifetime = TimeSpan.FromMinutes(10);
    private const int MaxStates = 10_000;

    /// <summary>Something that is waited for. <paramref name="For"/> is null for those who didn't come from the command.</summary>
    private record Pending(DateTimeOffset Expires, ConnectFor? For);

    private readonly ConcurrentDictionary<string, Pending> _states = new();
    private readonly ConcurrentDictionary<string, Pending> _links = new();
    private readonly SemaphoreSlim _requests = new(32, 32);
    private readonly string _basePath = new Uri(publicUrl).AbsolutePath.TrimEnd('/');

    public string ConnectUrl { get; } = publicUrl + "/connect";

    /// <summary>
    /// A link for one person. It knows who may use it, so they can also finish in another browser: on phones, the Discord app
    /// takes over in between, and comes back in the usual browser.
    /// </summary>
    public string LinkFor(ulong user, string server) => ConnectUrl + "?for=" + Remember(_links, new(user, server));

    private static string Remember(ConcurrentDictionary<string, Pending> pending, ConnectFor? who)
    {
        var now = DateTimeOffset.UtcNow;
        foreach (var (old, value) in pending)
            if (value.Expires < now) pending.TryRemove(old, out _);
        if (pending.Count >= MaxStates && pending.MinBy(s => s.Value.Expires) is { Key: { } oldest }) pending.TryRemove(oldest, out _);

        var key = Convert.ToHexString(RandomNumberGenerator.GetBytes(32));
        pending[key] = new(now + StateLifetime, who);
        return key;
    }

    public static string RedirectUri(string publicUrl) => publicUrl + "/callback";

    /// <summary>
    /// Lets servers link a role to the bot. Discord only shows a connection on the profile of people who have such a role,
    /// and only offers the bot for one while it knows the address where people sign in.
    /// </summary>
    public async Task Register(RestClient rest, ulong applicationId)
    {
        try
        {
            await rest.ModifyCurrentApplicationAsync(a => a.WithRoleConnectionsVerificationUrl(ConnectUrl));
        }
        catch (Exception e)
        {
            Log.Problem($"Could not tell Discord where people connect. Set \"Linked Roles Verification URL\" to {ConnectUrl} in the Developer Portal", e);
        }
        try
        {
            // There is nothing that a role could compare, so it is empty.
            await rest.UpdateApplicationRoleConnectionMetadataRecordsAsync(applicationId, []);
        }
        catch (Exception e)
        {
            Log.Problem("Could not register the linked connection", e);
        }
    }

    /// <summary>
    /// Answers requests until it is stopped.
    /// </summary>
    public async Task Run(CancellationToken stop)
    {
        using var listener = Listen();
        using var registration = stop.Register(listener.Stop);
        while (!stop.IsCancellationRequested)
        {
            HttpListenerContext context;
            try
            {
                context = await listener.GetContextAsync();
            }
            catch (Exception e) when (e is HttpListenerException or ObjectDisposedException or InvalidOperationException)
            {
                if (stop.IsCancellationRequested || !listener.IsListening) return;
                continue;
            }
            await _requests.WaitAsync(CancellationToken.None);
            _ = Task.Run(async () =>
            {
                try
                {
                    await Handle(context);
                }
                catch (Exception e)
                {
                    Log.Problem("Could not answer a web request", e);
                    context.Response.Abort();
                }
                finally
                {
                    _requests.Release();
                }
            }, CancellationToken.None);
        }
    }

    private HttpListener Listen()
    {
        // Windows only allows administrators to listen on all addresses.
        foreach (var host in new[] { "*", "localhost" })
        {
            var listener = new HttpListener();
            listener.Prefixes.Add($"http://{host}:{port}/");
            try
            {
                listener.Start();
                return listener;
            }
            catch (HttpListenerException) when (host == "*" && OperatingSystem.IsWindows())
            {
                listener.Close();
            }
        }
        throw new InvalidOperationException("Could not listen");
    }

    private async Task Handle(HttpListenerContext context)
    {
        var request = context.Request;
        var response = context.Response;
        response.Headers["Cache-Control"] = "no-store";
        response.Headers["Referrer-Policy"] = "no-referrer";
        response.Headers["X-Content-Type-Options"] = "nosniff";
        response.Headers["Content-Security-Policy"] = "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'";

        // The reverse proxy may or may not remove the path of the public address.
        var path = request.Url?.AbsolutePath ?? "/";
        if (_basePath.Length > 0 && path.StartsWith(_basePath + "/", StringComparison.Ordinal)) path = path[_basePath.Length..];

        if (request.HttpMethod != "GET")
        {
            response.Headers["Allow"] = "GET";
            await Page(response, 405, "Not allowed", "This address can only be opened in a browser.");
        }
        else if (path == "/connect")
        {
            await StartSignIn(request, response);
        }
        else if (path == "/callback")
        {
            await FinishSignIn(request, response);
        }
        else
        {
            await Page(response, 404, "Not found", "There is nothing here. Use /connect on Discord to get the right link.");
        }
    }

    private async Task StartSignIn(HttpListenerRequest request, HttpListenerResponse response)
    {
        ConnectFor? who = null;
        if (request.QueryString["for"] is { } key)
        {
            if (!_links.TryGetValue(key, out var link) || link.Expires < DateTimeOffset.UtcNow)
            {
                await Page(response, 400, "This link has expired", "Use /connect on Discord to get a new one. It works for ten minutes.");
                return;
            }
            who = link.For;
        }

        var state = Remember(_states, who);
        response.StatusCode = 302;
        response.AppendHeader("Set-Cookie", SetCookie(state, (int)StateLifetime.TotalSeconds));
        response.RedirectLocation = discord.AuthorizeUrl(state);
        response.Close();
    }

    private async Task FinishSignIn(HttpListenerRequest request, HttpListenerResponse response)
    {
        var query = request.QueryString;
        response.AppendHeader("Set-Cookie", SetCookie("", 0));

        // The state is only good once. Either it is known who has to sign in, or it has to be the browser that it was made for.
        // Otherwise a link could connect somebody else's account.
        var state = query["state"] ?? "";
        bool known = _states.TryRemove(state, out var pending) && pending.Expires >= DateTimeOffset.UtcNow;
        bool sameBrowser = CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(state), Encoding.UTF8.GetBytes(ReadCookie(request) ?? ""));
        if (!known || (pending!.For == null && !sameBrowser))
        {
            await Page(response, 400, "This link has expired", "Use /connect on Discord to get a new one, and finish within ten minutes.");
            return;
        }
        if (query["error"] != null || string.IsNullOrEmpty(query["code"]))
        {
            await Page(response, 200, "Not connected", "You didn't allow it, so nothing was changed.");
            return;
        }

        try
        {
            const string role = "Discord shows who is fronting on your profile in servers where you have a role that is linked to this bot. In such a server, open the menu at its name, choose Linked Roles, and get the role. Use /disconnect on Discord to stop.";
            await (await connections.Connect(query["code"]!, pending.For) switch
            {
                ConnectResult.Connected => Page(response, 200, "Connected", "One more step: " + role),
                ConnectResult.Later => Page(response, 200, "Almost connected", "Discord or Switchboard didn't answer, so the bot tries again every minute. " + role),
                ConnectResult.OtherAccount => Page(response, 403, "Another account", "This browser is signed in to Discord as somebody else than who used /connect, so nothing was changed. Switch the account on Discord's page, and open the link again."),
                _ => Page(response, 200, "Link your account first", "This Discord account isn't linked to Switchboard. Use /link on Discord, and then /connect again."),
            });
        }
        catch (AccessRevokedException)
        {
            await Page(response, 400, "Not connected", "Discord didn't accept the sign-in. Use /connect on Discord to try again.");
        }
        catch (Exception e) when (e is HttpRequestException or ApiException)
        {
            Log.Problem("Could not finish connecting a profile", e);
            await Page(response, 502, "Something went wrong", "Discord or Switchboard didn't answer. Please try again later with /connect on Discord.");
        }
    }

    private static string SetCookie(string value, int seconds) => $"{Cookie}={value}; Path=/; Max-Age={seconds}; Secure; HttpOnly; SameSite=Lax";

    private static string? ReadCookie(HttpListenerRequest request) =>
        (request.Headers["Cookie"] ?? "").Split(';', StringSplitOptions.TrimEntries)
            .Where(c => c.StartsWith(Cookie + "=", StringComparison.Ordinal))
            .Select(c => c[(Cookie.Length + 1)..])
            .FirstOrDefault();

    private static async Task Page(HttpListenerResponse response, int status, string title, string text)
    {
        title = WebUtility.HtmlEncode(title);
        byte[] body = Encoding.UTF8.GetBytes($$"""
            <!DOCTYPE html>
            <html lang="en">
            <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <title>{{title}} - Switchboard</title>
            <style>:root { color-scheme: light dark } body { font: 1.1rem/1.5 system-ui, sans-serif; max-width: 32rem; margin: 20vh auto; padding: 0 1rem }</style>
            </head>
            <body><h1>{{title}}</h1><p>{{WebUtility.HtmlEncode(text)}}</p></body>
            </html>
            """);
        response.StatusCode = status;
        response.ContentType = "text/html; charset=utf-8";
        response.ContentLength64 = body.Length;
        await response.OutputStream.WriteAsync(body);
        response.Close();
    }
}
