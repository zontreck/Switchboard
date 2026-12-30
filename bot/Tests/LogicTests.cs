using LibSwitchboard.Api;
using LibSwitchboard.Packets;
using LibSwitchboard.Proxying;
using LibSwitchboard.Security;

namespace Tests;

public class ProxyTagTests
{
    private static AlterCard Alter(string name, params string[] tags) => new() { Id = name, Name = name, Proxies = tags };

    [Theory]
    [InlineData("A:text", "A:", "")]
    [InlineData("[text]", "[", "]")]
    [InlineData("text -a", "", " -a")]
    [InlineData("A:", "A:", "")]
    [InlineData("Atext", "A", "")]
    [InlineData("context:text", "context:", "")]
    [InlineData("text context", "", " context")]
    public void Splits_tags(string tag, string prefix, string suffix) => Assert.Equal((prefix, suffix), ProxyTags.Split(tag));

    [Theory]
    [InlineData("A:hi", "Ann", "hi")]
    [InlineData("A: hi ", "Ann", "hi")]
    [InlineData("A:B:hi", "Bo", "hi")] // The longest wins.
    [InlineData("{hi}", "Cy", "hi")]
    [InlineData("{hi", null, null)]
    [InlineData("a:hi", null, null)]
    [InlineData("}", null, null)]
    [InlineData("hi", null, null)]
    public void Matches_messages(string content, string? name, string? text)
    {
        var match = ProxyTags.Match(content, [Alter("Ann", "A:text"), Alter("Bo", "A:B:text"), Alter("Cy", "{text}"), Alter("Di", "text", "", " ")]);
        Assert.Equal(name, match?.Alter.Name);
        Assert.Equal(text, match?.Text);
    }

    [Fact]
    public void Overlapping_tags_need_room() => Assert.Null(ProxyTags.Match("*", [Alter("Ann", "*text*")]));

    [Fact]
    public void Picks_by_mode()
    {
        AlterCard[] alters = [Alter("Ann", "A:text"), Alter("Bo")];
        AlterCard[] fronting = [alters[1], alters[0]];
        Assert.Null(ProxyTags.Pick("off", "A:hi", false, alters, fronting));
        Assert.Null(ProxyTags.Pick("tags", "hi", false, alters, fronting));
        Assert.Equal("Bo", ProxyTags.Pick("front", "hi", false, alters, fronting)?.Alter.Name);
        Assert.Equal("Ann", ProxyTags.Pick("front", "A:hi", false, alters, fronting)?.Alter.Name);
        Assert.Null(ProxyTags.Pick("front", "\\A:hi", false, alters, fronting));
        Assert.Null(ProxyTags.Pick("front", "hi", false, alters, []));
        Assert.Null(ProxyTags.Pick("tags", "A:", false, alters, fronting));
        Assert.Equal("", ProxyTags.Pick("tags", "A:", true, alters, fronting)?.Text);
        // Sticky: tags, then who was last, and then who is fronting.
        string ann = alters[0].Id;
        Assert.Equal("Ann", ProxyTags.Pick("sticky", "hi", false, alters, [alters[1]], ann)?.Alter.Name);
        Assert.Equal("Ann", ProxyTags.Pick("sticky", "hi", false, alters, [], ann)?.Alter.Name);
        Assert.Equal("Ann", ProxyTags.Pick("sticky", "A:hi", false, alters, [], alters[1].Id)?.Alter.Name);
        Assert.Equal("Bo", ProxyTags.Pick("sticky", "hi", false, alters, fronting, "deleted")?.Alter.Name);
        Assert.Null(ProxyTags.Pick("sticky", "hi", false, alters, []));
        Assert.Null(ProxyTags.Pick("sticky", "\\hi", false, alters, fronting, ann));
        Assert.Equal("Bo", ProxyTags.Pick("front", "hi", false, alters, fronting, ann)?.Alter.Name);
    }
}

public class DiscordTextTests
{
    [Theory]
    [InlineData("Ann", "Ann")]
    [InlineData("  ", "Unnamed")]
    [InlineData(null, "Unnamed")]
    [InlineData("My DisCord", "My D\u200AisCord")]
    [InlineData("clyde", "c\u200Alyde")]
    [InlineData("Everyone", "E\u200Averyone")]
    [InlineData("a\nb", "ab")]
    public void Cleans_names(string? name, string expected) => Assert.Equal(expected, DiscordText.WebhookName(name));

    [Fact]
    public void Names_fit()
    {
        Assert.Equal(80, DiscordText.WebhookName(new string('a', 81)).Length);
        var clydes = DiscordText.WebhookName(string.Concat(Enumerable.Repeat("clyde", 16)));
        Assert.True(clydes.Length <= 80);
        Assert.DoesNotContain("clyde", clydes);
    }

    [Theory]
    [InlineData("Tara", "She/they", "tagtag tag tag", "Tara (She/they) tagtag tag tag")]
    [InlineData("Tara", " ", "🦊", "Tara 🦊")]
    [InlineData("Tara", "she", null, "Tara (she)")]
    [InlineData("", "she", "x", "Unnamed (she) x")]
    [InlineData("Tara", null, "Discord", "Tara D\u200Aiscord")]
    public void Adds_pronouns_and_the_tag(string name, string? pronouns, string? tag, string expected) =>
        Assert.Equal(expected, DiscordText.WebhookName(name, pronouns, tag));

    [Fact]
    public void The_tag_stays_if_the_name_is_long()
    {
        var name = new string('a', 70);
        Assert.Equal(name + " tag", DiscordText.WebhookName(name, "she/they", "tag"));
        var cut = DiscordText.WebhookName(new string('a', 90), "she/they", "tag");
        Assert.Equal(80, cut.Length);
        Assert.EndsWith("a… tag", cut);
        Assert.True(DiscordText.WebhookName(new string('a', 90), "x", string.Concat(Enumerable.Repeat("clyde", 12))).Length <= 80);
    }

    [Fact]
    public void Does_not_cut_characters_in_half()
    {
        Assert.Equal("a…", DiscordText.Truncate("a😀b", 3));
        Assert.Equal("a😀b", DiscordText.Truncate("a😀b", 4));
        Assert.Equal("", DiscordText.Truncate(null, 4));
        Assert.Equal("", DiscordText.Truncate("abc", 0));
    }

    [Fact]
    public void Front_line_fits()
    {
        Assert.Equal("Fronting: Ann, Bo", DiscordText.FrontLine(["Ann", "Bo"]));
        Assert.Equal("Nobody is fronting", DiscordText.FrontLine([]));
        Assert.Equal("Fronting: Ann +2", DiscordText.FrontLine(["Ann", "Bobby", "Cy"], 18));
        var line = DiscordText.FrontLine([new string('a', 200), "b"]);
        Assert.Equal(100, line.Length);
        Assert.EndsWith("… +1", line);
    }

    [Theory]
    [InlineData("500000000000000001", true)]
    [InlineData("https://discord.com/channels/1/2/500000000000000001", true)]
    [InlineData("https://ptb.discord.com/channels/@me/2/500000000000000001", true)]
    [InlineData("https://evil.com/channels/1/2/500000000000000001", false)]
    [InlineData("hello", false)]
    public void Reads_message_links(string input, bool good)
    {
        Assert.Equal(good, DiscordText.TryParseMessage(input, out var id));
        Assert.Equal(good ? 500000000000000001ul : 0, id);
    }

    [Fact]
    public void Reads_colors_images_and_bios()
    {
        Assert.Equal(0x336699, DiscordText.Rgb("FF336699"));
        Assert.Null(DiscordText.Rgb("red"));
        Assert.Null(DiscordText.ImageUrl("http://example.com/a.png"));
        Assert.Null(DiscordText.ImageUrl(""));
        Assert.Equal("Hi cat!", DiscordText.Bio("Hi ![cat](https://example.com/a.png)!", 100));
        Assert.Equal(@"\[a\]\(b\) \*c\*", DiscordText.Escape("[a](b) *c*"));
    }
}

public class ServerTests
{
    [Theory]
    [InlineData("https://api.example.com/", "https://api.example.com")]
    [InlineData("HTTPS://API.Example.com:8443/v1/", "https://api.example.com:8443/v1")]
    [InlineData("http://api.example.com", null)]
    [InlineData("https://user:pass@example.com", null)]
    [InlineData("https://api.systemswitchboard.com@evil.com", null)]
    [InlineData("https://example.com?x=1", null)]
    [InlineData("https://example.com#x", null)]
    [InlineData("example.com", null)]
    [InlineData("/version", null)]
    [InlineData("", null)]
    public void Checks_addresses(string input, string? expected) =>
        Assert.Equal(expected, ServerUrls.TryNormalize(input, out var url) ? url : null);

    [Theory]
    [InlineData("https://api.systemswitchboard.com", "admin")]
    [InlineData("https://apitest.systemswitchboard.com/", "admin")]
    [InlineData("https://chosen.example.com", "admin")]
    [InlineData("https://own.example.com", "own")]
    [InlineData("http://api.systemswitchboard.com", null)]
    [InlineData("https://api.systemswitchboard.com:444", null)]
    [InlineData("https://api.systemswitchboard.com.evil.com", null)]
    [InlineData("https://evil.com/https://api.systemswitchboard.com", null)]
    [InlineData("https://api.systemswitchboard.com\\@evil.com", null)]
    [InlineData("https://evil.com", null)]
    public void Tokens_only_go_to_trusted_servers(string url, string? token)
    {
        var tokens = new ServerTokens("admin", ServerTokens.Parse("""{"https://own.example.com/": "own"}""", out var problem), () => "https://chosen.example.com");
        Assert.Null(problem);
        Assert.Equal(token, tokens.TokenFor(url));
    }

    [Fact]
    public void Reports_bad_settings_without_tokens()
    {
        Assert.Empty(ServerTokens.Parse("{oops secret", out var problem));
        Assert.DoesNotContain("secret", problem);
        var parsed = ServerTokens.Parse("""{"http://own.example.com": "secret"}""", out problem);
        Assert.DoesNotContain("secret", problem);
        Assert.Null(new ServerTokens(null, parsed, () => "").TokenFor("http://own.example.com"));
    }

    [Fact]
    public async Task Remembers_links_for_a_minute()
    {
        var http = new FakeHttp() { Answer = _ => (200, """{"success": false, "reason": "E3A00"}""") };
        var api = new SwitchboardApi(new HttpClient(http), new ServerTokens("t", null, () => ""));
        var time = new Clock();
        var cache = new LinkCache(api, time);
        const string server = "https://api.systemswitchboard.com";

        Assert.Null(await cache.GetUser(server, 1));
        Assert.Null(await cache.GetUser(server, 1));
        Assert.Single(http.Requests);
        cache.Invalidate(1);
        await cache.GetUser(server, 1);
        time.Now += TimeSpan.FromSeconds(61);
        await cache.GetUser(server, 1);
        Assert.Equal(3, http.Requests.Count);

        // A server that is down is asked again sooner.
        http.Answer = _ => (503, """{"success": false, "reason": "E2A03"}""");
        Assert.Equal(ApiProblem.Unreachable, (await Assert.ThrowsAsync<ApiException>(() => cache.GetUser(server, 2))).Problem);
        await Assert.ThrowsAsync<ApiException>(() => cache.GetUser(server, 2));
        Assert.Equal(4, http.Requests.Count);
        time.Now += TimeSpan.FromSeconds(16);
        await Assert.ThrowsAsync<ApiException>(() => cache.GetUser(server, 2));
        Assert.Equal(5, http.Requests.Count);
    }

    private class Clock : TimeProvider
    {
        public DateTimeOffset Now = DateTimeOffset.UnixEpoch;
        public override DateTimeOffset GetUtcNow() => Now;
    }
}

public class TokenVaultTests
{
    [Fact]
    public void Only_the_same_secret_and_owner_can_decrypt()
    {
        var vault = new TokenVault("secret");
        var encrypted = vault.Encrypt("token", "1");
        Assert.NotEqual(encrypted, vault.Encrypt("token", "1"));
        Assert.Equal("token", new TokenVault("secret").Decrypt(encrypted, "1"));
        Assert.Null(vault.Decrypt(encrypted, "2"));
        Assert.Null(new TokenVault("other").Decrypt(encrypted, "1"));
        Assert.Null(vault.Decrypt("nonsense", "1"));

        var bytes = Convert.FromBase64String(encrypted);
        bytes[^1] ^= 1;
        Assert.Null(vault.Decrypt(Convert.ToBase64String(bytes), "1"));
    }
}
