using System.Net;
using System.Net.Http.Headers;
using System.Text;
using LibSwitchboard.Proxying;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace switchboard.Connections;

/// <summary>
/// The person took back the access they gave, or the code was no good.
/// </summary>
public class AccessRevokedException() : Exception("Discord access was revoked");

/// <summary>
/// The requests to Discord on behalf of someone who allowed it with OAuth2.
/// </summary>
public class DiscordOAuth(HttpClient client, ulong applicationId, string clientSecret, string redirectUri)
{
    private const string Api = "https://discord.com/api/v10";
    private const string ConnectionScope = "role_connections.write";

    public string AuthorizeUrl(string state) =>
        "https://discord.com/oauth2/authorize?response_type=code" +
        $"&client_id={applicationId}" +
        $"&scope={Uri.EscapeDataString("identify " + ConnectionScope)}" +
        $"&redirect_uri={Uri.EscapeDataString(redirectUri)}" +
        $"&state={Uri.EscapeDataString(state)}" +
        "&prompt=consent";

    public Task<OAuthTokens> Exchange(string code) =>
        GetTokens(new() { ["grant_type"] = "authorization_code", ["code"] = code, ["redirect_uri"] = redirectUri });

    public Task<OAuthTokens> Refresh(OAuthTokens tokens) =>
        GetTokens(new() { ["grant_type"] = "refresh_token", ["refresh_token"] = tokens.Refresh });

    /// <summary>
    /// Gives the access back. It's fine if that fails: the tokens are forgotten either way.
    /// </summary>
    public async Task Revoke(OAuthTokens tokens)
    {
        try
        {
            using var reply = await Send(() => TokenRequest("/oauth2/token/revoke", new() { ["token"] = tokens.Refresh, ["token_type_hint"] = "refresh_token" }));
        }
        catch (HttpRequestException)
        {
        }
    }

    public async Task<ulong> GetUserId(string accessToken)
    {
        using var reply = await Send(() => UserRequest(HttpMethod.Get, "/users/@me", accessToken));
        var user = await ReadObject(reply);
        return ulong.TryParse((string?)user["id"], out var id) ? id : throw new HttpRequestException("Discord's answer has no user");
    }

    /// <summary>
    /// Shows a line under the app's name on the profile. Null removes the connection.
    /// </summary>
    public async Task SetConnection(string accessToken, string? line)
    {
        object body = line == null ? new { } : new { platform_name = "Switchboard", platform_username = line, metadata = new { } };
        using var reply = await Send(() =>
        {
            var request = UserRequest(HttpMethod.Put, $"/users/@me/applications/{applicationId}/role-connection", accessToken);
            request.Content = new StringContent(JsonConvert.SerializeObject(body), Encoding.UTF8, "application/json");
            return request;
        });
        if (reply.StatusCode is HttpStatusCode.Unauthorized or HttpStatusCode.Forbidden) throw new AccessRevokedException();
        if (!reply.IsSuccessStatusCode)
            throw new HttpRequestException($"Discord refused the connection with {(int)reply.StatusCode}: {DiscordText.Truncate(await reply.Content.ReadAsStringAsync(), 500)}");
    }

    private async Task<OAuthTokens> GetTokens(Dictionary<string, string> form)
    {
        using var reply = await Send(() => TokenRequest("/oauth2/token", form));
        if (reply.StatusCode == HttpStatusCode.BadRequest)
        {
            // Only this one means that the person has to do it again. Others, such as invalid_client, are the bot's fault.
            if ((string?)(await ReadObject(reply, false))["error"] == "invalid_grant") throw new AccessRevokedException();
        }
        var tokens = await ReadObject(reply);
        if (!((string?)tokens["scope"] ?? "").Split(' ').Contains(ConnectionScope)) throw new AccessRevokedException();
        return new(
            (string?)tokens["access_token"] ?? throw new HttpRequestException("Discord's answer has no token"),
            (string?)tokens["refresh_token"] ?? throw new HttpRequestException("Discord's answer has no token"),
            DateTimeOffset.UtcNow.AddSeconds((int?)tokens["expires_in"] ?? 0));
    }

    private HttpRequestMessage TokenRequest(string path, Dictionary<string, string> form)
    {
        var request = new HttpRequestMessage(HttpMethod.Post, Api + path) { Content = new FormUrlEncodedContent(form) };
        request.Headers.Authorization = new("Basic", Convert.ToBase64String(Encoding.UTF8.GetBytes($"{applicationId}:{clientSecret}")));
        return request;
    }

    private static HttpRequestMessage UserRequest(HttpMethod method, string path, string accessToken)
    {
        var request = new HttpRequestMessage(method, Api + path);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", accessToken);
        return request;
    }

    /// <summary>
    /// Sends a request, waiting when Discord says that there were too many.
    /// </summary>
    private async Task<HttpResponseMessage> Send(Func<HttpRequestMessage> create)
    {
        for (int attempt = 0; ; attempt++)
        {
            HttpResponseMessage reply;
            using (var request = create())
            {
                try
                {
                    reply = await client.SendAsync(request);
                }
                catch (TaskCanceledException)
                {
                    throw new HttpRequestException("Discord didn't answer in time");
                }
            }
            if (reply.StatusCode != HttpStatusCode.TooManyRequests) return reply;

            var wait = reply.Headers.RetryAfter?.Delta ?? TimeSpan.FromSeconds(5);
            reply.Dispose();
            if (attempt >= 2 || wait > TimeSpan.FromMinutes(1)) throw new HttpRequestException("Discord's rate limit was reached");
            await Task.Delay(wait + TimeSpan.FromMilliseconds(250));
        }
    }

    private static async Task<JObject> ReadObject(HttpResponseMessage reply, bool success = true)
    {
        if (success) reply.EnsureSuccessStatusCode();
        try
        {
            return JObject.Parse(await reply.Content.ReadAsStringAsync());
        }
        catch (JsonException)
        {
            if (!success) return [];
            throw new HttpRequestException("Discord's answer isn't JSON");
        }
    }
}
