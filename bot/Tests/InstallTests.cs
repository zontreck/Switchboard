using Newtonsoft.Json.Linq;
using switchboard;

namespace Tests;

[Collection("bot")]
public class InstallTests
{
    /// <summary>Starts with these settings at Discord, and returns what was changed.</summary>
    private static async Task<JObject?> Complete(string configuration)
    {
        var world = await FakeWorld.Start();
        var before = world.Discord.Answer;
        var app = $$"""{"id": "{{FakeWorld.Bot}}", "name": "Switchboard", "description": "", "bot_public": true, "bot_require_code_grant": false, "verify_key": "k", "integration_types_config": {{configuration}}}""";
        world.Discord.Answer = r => r.Path.EndsWith("/applications/@me") ? (200, app) : before(r);
        await InstallSettings.Complete(world.Rest);
        Assert.Contains(world.Discord.Requests, r => r.Method == "GET" && r.Path.EndsWith("/applications/@me"));
        return world.Discord.Requests.SingleOrDefault(r => r.Method == "PATCH" && r.Path.EndsWith("/api/v10/applications/@me"))?.Json;
    }

    [Fact]
    public async Task Asks_for_the_permissions_that_were_not_set()
    {
        var set = await Complete("""{"0": {"oauth2_install_params": {"scopes": ["applications.commands"], "permissions": "2048"}}, "1": {"oauth2_install_params": {"scopes": ["applications.commands"], "permissions": "0"}}}""");
        Assert.Single(set!); // Everything else stays as it was set in the portal.
        var server = set!["integration_types_config"]!["0"]!["oauth2_install_params"]!;
        Assert.Equal(["applications.commands", "bot"], server["scopes"]!.Select(s => (string)s!).Order());
        Assert.Equal(536880128UL | 2048, (ulong)server["permissions"]!);
        Assert.Equal(["applications.commands"], set["integration_types_config"]!["1"]!["oauth2_install_params"]!["scopes"]!.Select(s => (string)s!));
    }

    [Theory]
    [InlineData("""{"0": {}, "1": {}}""")]
    [InlineData("""{"0": {}}""")]
    public async Task Works_when_nothing_was_set(string configuration)
    {
        var set = await Complete(configuration);
        Assert.Equal(536880128UL, (ulong)set!["integration_types_config"]!["0"]!["oauth2_install_params"]!["permissions"]!);
        Assert.Equal(configuration.Contains("\"1\""), set["integration_types_config"]!["1"] != null);
    }

    [Theory]
    [InlineData("536880128")]
    [InlineData("8")] // Administrator
    public async Task Leaves_enough_as_it_is(string permissions) =>
        Assert.Null(await Complete($$$$"""{"0": {"oauth2_install_params": {"scopes": ["bot", "applications.commands"], "permissions": "{{{{permissions}}}}"}}}"""));

    [Fact]
    public async Task The_bot_starts_without_an_answer()
    {
        var world = await FakeWorld.Start();
        await InstallSettings.Complete(world.Rest);
        Assert.DoesNotContain(world.Discord.Requests, r => r.Method == "PATCH");
    }
}
