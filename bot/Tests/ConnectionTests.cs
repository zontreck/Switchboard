using System.Net;
using LibSwitchboard;
using LibSwitchboard.Security;
using switchboard;
using switchboard.Connections;

namespace Tests;

[Collection("bot")]
public class ConnectionTests
{
    private const string Secret = "client-secret";
    private int _tokens;
    private bool _revoked;

    private async Task<(FakeWorld World, CallbackServer Web, int Port)> Start()
    {
        int port;
        using (var free = new System.Net.Sockets.TcpListener(IPAddress.Loopback, 0))
        {
            free.Start();
            port = ((IPEndPoint)free.LocalEndpoint).Port;
        }
        var world = await FakeWorld.Start(configure: s =>
        {
            s.ClientSecret = Secret;
            s.PublicUrl = "https://bot.example.com/sb/";
            s.HttpPort = port;
        });
        world.Files.Answer = r =>
        {
            if (r.Path.EndsWith("/oauth2/token"))
                return _revoked ? (400, """{"error": "invalid_grant"}""") : (200, $$"""{"access_token": "access{{++_tokens}}", "refresh_token": "refresh{{_tokens}}", "expires_in": 604800, "scope": "identify role_connections.write"}""");
            if (r.Path.EndsWith("/users/@me")) return (200, $$"""{"id": "{{FakeWorld.Author}}"}""");
            if (r.Path.EndsWith("/role-connection")) return r.Authorization == $"Bearer access{_tokens}" ? (200, "{}") : (401, "{}");
            return (200, "{}");
        };
        return (world, BotServices.Current.Web!, port);
    }

    private static HttpClient Browser() => new(new HttpClientHandler() { AllowAutoRedirect = false, UseCookies = false });

    private static HttpRequestMessage Get(string url, string? cookie = null)
    {
        var request = new HttpRequestMessage(HttpMethod.Get, url);
        if (cookie != null) request.Headers.Add("Cookie", cookie);
        return request;
    }

    [Fact]
    public async Task Signs_in_once_in_the_same_browser_and_keeps_tokens_encrypted()
    {
        var (world, web, port) = await Start();
        using var stop = new CancellationTokenSource();
        var running = web.Run(stop.Token);
        using var browser = Browser();
        var local = $"http://localhost:{port}";
        Assert.Equal("https://bot.example.com/sb/connect", web.ConnectUrl);

        async Task<(string State, string Cookie)> Begin()
        {
            var start = await browser.SendAsync(Get(local + "/connect"));
            Assert.Equal(HttpStatusCode.Redirect, start.StatusCode);
            Assert.Equal("discord.com", start.Headers.Location!.Host);
            Assert.Contains(Uri.EscapeDataString("https://bot.example.com/sb/callback"), start.Headers.Location.OriginalString);
            var set = start.Headers.GetValues("Set-Cookie").Single();
            Assert.Contains("Secure; HttpOnly; SameSite=Lax", set);
            var cookie = set.Split(';')[0];
            return (cookie.Split('=')[1], cookie);
        }

        var (state, cookie) = await Begin();
        // Another browser has no cookie, and that uses the state up.
        Assert.Equal(HttpStatusCode.BadRequest, (await browser.SendAsync(Get($"{local}/callback?code=c&state={state}"))).StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, (await browser.SendAsync(Get($"{local}/callback?code=c&state={state}", cookie))).StatusCode);
        Assert.Empty(world.Files.Requests);

        (state, cookie) = await Begin();
        var done = await browser.SendAsync(Get($"{local}/sb/callback?code=c&state={state}", cookie));
        Assert.Contains("Connected", await done.Content.ReadAsStringAsync());
        Assert.Contains("default-src 'none'", done.Headers.GetValues("Content-Security-Policy").Single());
        var shown = await world.Files.WaitFor("PUT", "/role-connection");
        Assert.Equal("Fronting: Bo, Ann", shown.Json["platform_username"]);
        Assert.Equal("Switchboard", shown.Json["platform_name"]);

        var saved = File.ReadAllText(Path.Combine(DataStore.GetDataPath(), "connections.json"));
        Assert.DoesNotContain("refresh1", saved);
        Assert.DoesNotContain("access1", saved);
        if (!OperatingSystem.IsWindows())
            Assert.Equal(UnixFileMode.UserRead | UnixFileMode.UserWrite, File.GetUnixFileMode(Path.Combine(DataStore.GetDataPath(), "connections.json")));

        Assert.True(await BotServices.Current.Connections!.Disconnect(FakeWorld.Author));
        Assert.Equal("{}", world.Files.Requests.Last(r => r.Path.EndsWith("/role-connection")).Body);
        Assert.Contains(world.Files.Requests, r => r.Path.EndsWith("/token/revoke"));
        Assert.False(BotServices.Current.Connections.IsConnected(FakeWorld.Author));

        stop.Cancel();
        await running.WaitAsync(TimeSpan.FromSeconds(5));
    }

    [Fact]
    public async Task A_link_for_one_person_works_in_any_browser_but_for_nobody_else()
    {
        var (world, web, port) = await Start();
        using var stop = new CancellationTokenSource();
        var running = web.Run(stop.Token);
        using var browser = Browser();
        async Task<HttpResponseMessage> Finish(string link)
        {
            var start = await browser.SendAsync(Get(link.Replace("https://bot.example.com/sb", $"http://localhost:{port}")));
            var state = System.Text.RegularExpressions.Regex.Match(start.Headers.Location!.OriginalString, "state=([0-9A-F]+)").Groups[1].Value;
            // No cookie: a phone comes back in another browser.
            return await browser.SendAsync(Get($"http://localhost:{port}/callback?code=c&state={state}"));
        }

        var other = await Finish(web.LinkFor(1, GlobalConsts.OfficialServer));
        Assert.Equal(HttpStatusCode.Forbidden, other.StatusCode);
        Assert.False(BotServices.Current.Connections!.IsConnected(FakeWorld.Author));
        Assert.DoesNotContain(world.Files.Requests, r => r.Path.EndsWith("/role-connection"));

        Assert.Contains("<h1>Connected", await (await Finish(web.LinkFor(FakeWorld.Author, GlobalConsts.OfficialServer))).Content.ReadAsStringAsync());
        Assert.True(BotServices.Current.Connections.IsConnected(FakeWorld.Author));
        Assert.Equal(HttpStatusCode.BadRequest, (await browser.SendAsync(Get($"http://localhost:{port}/connect?for=nonsense"))).StatusCode);

        stop.Cancel();
        await running.WaitAsync(TimeSpan.FromSeconds(5));
    }

    [Fact]
    public async Task Only_says_connected_if_Discord_took_it()
    {
        var (world, _, _) = await Start();
        var service = BotServices.Current.Connections!;
        var usual = world.Files.Answer;
        var status = 500;
        world.Files.Answer = r => r.Path.EndsWith("/role-connection") ? (status, "{}") : usual(r);
        Assert.Equal(ConnectResult.Later, await service.Connect("code"));
        Assert.True(service.IsConnected(FakeWorld.Author)); // It is tried again.
        status = 403;
        await Assert.ThrowsAsync<AccessRevokedException>(() => service.Connect("code"));
        Assert.False(service.IsConnected(FakeWorld.Author));
    }

    [Fact]
    public async Task Tells_Discord_where_people_connect()
    {
        // Without that, no server can link a role, and no profile shows anything.
        var (world, web, _) = await Start();
        await web.Register(world.Rest, FakeWorld.Bot);
        var set = world.Discord.Requests.Single(r => r.Method == "PATCH" && r.Path.EndsWith("/applications/@me"));
        Assert.Equal("https://bot.example.com/sb/connect", set.Json["role_connections_verification_url"]);
        Assert.Single(set.Json); // Everything else stays as it was set in the portal.
        // Also when the first didn't work.
        Assert.Contains(world.Discord.Requests, r => r.Method == "PUT" && r.Path.EndsWith("/role-connections/metadata"));
    }

    [Fact]
    public async Task Updates_only_changes_and_survives_expired_and_revoked_tokens()
    {
        var (world, _, _) = await Start();
        var service = BotServices.Current.Connections!;
        var changed = "";
        string Changes(int now) => $$$"""{"success": true, "data": {"now": {{{now}}}, "changed": [{{{changed}}}]}}""";
        var answer = world.Api.Answer;
        world.Api.Answer = r => r.Path.StartsWith("/discord/fronting") ? (200, Changes(42)) : answer(r);
        int Shown() => world.Files.Requests.Count(r => r.Path.EndsWith("/role-connection"));

        Assert.Equal(ConnectResult.Connected, await service.Connect("code"));
        Assert.Equal(1, Shown());
        await service.Round();
        Assert.Equal(1, Shown()); // Nothing is different.
        await service.Round();
        Assert.Contains(world.Api.Requests, r => r.Path == "/discord/fronting?since=42");

        // The front changes, and Discord no longer takes the access token.
        _tokens = 5;
        changed = $"\"{FakeWorld.Author}\", \"1\"";
        world.Api.Answer = r => r.Path.StartsWith("/discord/users/") ? (200, answer(r)!.Value.Body.Replace("\"Bo\"", "\"Cy\"")) : r.Path.StartsWith("/discord/fronting") ? (200, Changes(43)) : answer(r);
        await service.Round();
        Assert.Contains(world.Files.Requests, r => r.Path.EndsWith("/oauth2/token") && r.Body.Contains("refresh_token=refresh1"));
        Assert.Equal("Fronting: Cy, Ann", world.Files.Requests.Last(r => r.Path.EndsWith("/role-connection")).Json["platform_username"]);

        // Taken back on Discord: forgotten.
        _revoked = true;
        _tokens = 99;
        world.Api.Answer = r => r.Path.StartsWith("/discord/fronting") ? (200, Changes(44)) : answer(r);
        await service.Round();
        Assert.False(service.IsConnected(FakeWorld.Author));
    }

    [Fact]
    public async Task Is_removed_when_the_account_is_unlinked()
    {
        var (world, _, _) = await Start();
        var service = BotServices.Current.Connections!;
        Assert.Equal(ConnectResult.Connected, await service.Connect("code"));
        world.Api.Answer = _ => (200, """{"success": false, "reason": "E3A00"}""");
        await service.Update(FakeWorld.Author);
        Assert.False(service.IsConnected(FakeWorld.Author));
        Assert.Equal("{}", world.Files.Requests.Last(r => r.Path.EndsWith("/role-connection")).Body);
        Assert.Equal(ConnectResult.NotLinked, await service.Connect("code"));
    }
}
