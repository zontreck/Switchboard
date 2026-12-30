using Newtonsoft.Json.Linq;
using LibSwitchboard;
using switchboard;

namespace Tests;

/// <summary>
/// The whole bot against a Discord in memory. These share the bot's static state, so they are in one class and run one by one.
/// </summary>
[Collection("bot")]
public class BotTests
{
    private static string DeleteOriginal => $"/channels/{FakeWorld.Channel}/messages/{FakeWorld.Message}";

    [Fact]
    public async Task Proxies_a_tagged_message_then_deletes_it_and_tells_the_api()
    {
        var world = await FakeWorld.Start();
        world.Write($"A: hi <@123456789012345678> <@&{FakeWorld.OpenRole}> <@&{FakeWorld.ClosedRole}> @everyone");
        var saved = await world.Api.WaitFor("POST", "/discord/messages");

        var sent = (await world.Discord.WaitFor("POST", "/wtoken"));
        Assert.Contains("wait=", sent.Path, StringComparison.OrdinalIgnoreCase);
        Assert.Equal("Ann", sent.Json["username"]);
        Assert.Equal("https://cdn.example.com/Ann", sent.Json["avatar_url"]);
        Assert.StartsWith("hi <@", (string?)sent.Json["content"]);
        var mentions = sent.Json["allowed_mentions"]!;
        Assert.DoesNotContain("everyone", mentions["parse"]?.Select(p => (string?)p) ?? []);
        Assert.DoesNotContain("roles", mentions["parse"]?.Select(p => (string?)p) ?? []);
        Assert.Equal([FakeWorld.OpenRole.ToString()], mentions["roles"]!.Select(r => (string?)r));
        Assert.Equal(["123456789012345678"], mentions["users"]!.Select(r => (string?)r));

        var order = world.Discord.Requests.Select(r => r.Method + r.Path).ToList();
        Assert.True(order.FindIndex(r => r.Contains("/wtoken")) < order.FindIndex(r => r.StartsWith("DELETE") && r.EndsWith(DeleteOriginal)));
        Assert.Equal(FakeWorld.Copy.ToString(), saved.Json["message_id"]);
        Assert.Equal(FakeWorld.Channel.ToString(), saved.Json["channel_id"]);
        Assert.Equal(FakeWorld.Guild.ToString(), saved.Json["guild_id"]);
        Assert.Equal(FakeWorld.Ann, saved.Json["alter"]);
        Assert.Equal("Bearer atp_admin", saved.Authorization);
        Assert.All(world.Api.Requests, r => Assert.Equal("api.systemswitchboard.com", r.Host));
    }

    [Fact]
    public async Task Front_mode_uses_the_newest_front_and_reuses_the_webhook()
    {
        var world = await FakeWorld.Start();
        world.ProxyMode = "front";
        world.Write("\\as myself");
        world.Write("one");
        world.Write("two");
        for (int i = 0; i < 300 && world.Api.Requests.Count(r => r.Path == "/discord/messages") < 2; i++) await Task.Delay(10);

        var sent = world.Discord.Requests.Where(r => r.Path.Contains("/wtoken")).Select(r => r.Json).ToList();
        Assert.Equal(["one", "two"], sent.Select(s => (string?)s["content"]));
        Assert.All(sent, s => Assert.Equal("Bo", s["username"]));
        Assert.Single(world.Discord.Requests, r => r.Method == "POST" && r.Path.EndsWith("/webhooks"));
        Assert.Single(world.Api.Requests, r => r.Path.StartsWith("/discord/users/"));
    }

    [Fact]
    public async Task Threads_use_the_webhook_of_their_channel_and_replies_get_a_link()
    {
        var world = await FakeWorld.Start();
        world.Write("A:yes", m =>
        {
            m["channel_id"] = FakeWorld.Thread.ToString();
            m["type"] = 19;
            m["message_reference"] = JObject.FromObject(new { message_id = "11", channel_id = FakeWorld.Thread.ToString(), guild_id = FakeWorld.Guild.ToString() });
            m["mentions"] = JArray.FromObject(new[] { FakeWorld.User(22, "someone") });
            var answered = JObject.FromObject(FakeWorld.MessageJson(11, FakeWorld.Thread));
            answered["author"] = JObject.FromObject(FakeWorld.User(22, "someone"));
            answered.Remove("webhook_id");
            m["referenced_message"] = answered;
        });
        var sent = await world.Discord.WaitFor("POST", "/wtoken");
        Assert.Contains($"thread_id={FakeWorld.Thread}", sent.Path);
        Assert.Equal($"-# ↩ [Reply to](https://discord.com/channels/{FakeWorld.Guild}/{FakeWorld.Thread}/11) <@22>\nyes", sent.Json["content"]);
        Assert.Equal(["22"], sent.Json["allowed_mentions"]!["users"]!.Select(u => (string?)u));
        await world.Discord.WaitFor("POST", $"/channels/{FakeWorld.Channel}/webhooks");
        await world.Discord.WaitFor("DELETE", $"/channels/{FakeWorld.Thread}/messages/{FakeWorld.Message}");
    }

    [Fact]
    public async Task Never_deletes_the_original_if_sending_fails()
    {
        var world = await FakeWorld.Start();
        world.WebhookStatus = 400;
        world.Write("A:hi");
        await world.Discord.WaitFor("POST", "/channels/777/messages");
        Assert.DoesNotContain(world.Discord.Requests, r => r.Method == "DELETE");
        Assert.DoesNotContain(world.Api.Requests, r => r.Path == "/discord/messages");
    }

    [Fact]
    public async Task Takes_the_copy_back_if_the_original_cannot_be_deleted()
    {
        var world = await FakeWorld.Start();
        world.DeleteStatus = 403;
        world.Write("A:hi");
        await world.Discord.WaitFor("DELETE", $"/messages/{FakeWorld.Copy}");
        await world.Discord.WaitFor("POST", "/channels/777/messages");
    }

    [Fact]
    public async Task Carries_files_over_and_leaves_too_large_ones()
    {
        var world = await FakeWorld.Start();
        static JArray File(long size) => JArray.FromObject(new[] { new { id = "1", filename = "SPOILER_cat.png", size, url = "https://cdn.discordapp.com/cat.png", proxy_url = "https://media.discordapp.net/cat.png" } });
        world.Write("A:", m => m["attachments"] = File(12));
        var sent = await world.Discord.WaitFor("POST", "/wtoken");
        Assert.Contains("file content", sent.Body);
        Assert.Contains("SPOILER_cat.png", sent.Body);
        await world.Api.WaitFor("POST", "/discord/messages");

        world.Write("A:big", m => m["attachments"] = File(11 * 1024 * 1024));
        await world.Discord.WaitFor("POST", "/channels/777/messages");
        Assert.Single(world.Discord.Requests, r => r.Path.Contains("/wtoken"));
    }

    [Fact]
    public async Task Leaves_messages_alone_without_the_api_or_permissions()
    {
        var world = await FakeWorld.Start();
        world.ApiDown = true;
        world.Write("A:hi");
        await world.Api.WaitFor("GET", "/discord/users/");
        await Task.Delay(100);
        Assert.DoesNotContain(world.Discord.Requests, r => r.Method == "DELETE" || r.Path.Contains("webhooks"));

        world = await FakeWorld.Start(botPermissions: 0x400);
        world.Write("A:hi");
        var told = (string?)(await world.Discord.WaitFor("POST", "/channels/777/messages")).Json["content"];
        Assert.DoesNotContain(world.Discord.Requests, r => r.Method == "DELETE" || r.Path.Contains("webhooks"));
        Assert.Contains("I don't have Manage Webhooks and Manage Messages there", told);
        Assert.Contains($"permissions=536880128&guild_id={FakeWorld.Guild}", told);

        // The server allows it, but not the channel. Adding the bot again wouldn't help.
        world = await FakeWorld.Start(botPermissions: 0x20002400, channelDenies: 0x2000);
        world.Write("A:hi");
        told = (string?)(await world.Discord.WaitFor("POST", "/channels/777/messages")).Json["content"];
        Assert.Contains("I don't have Manage Messages there", told);
        Assert.Contains("Edit Channel", told);
        Assert.DoesNotContain("oauth2", told);
    }

    [Fact]
    public async Task Never_contacts_a_server_that_someone_made_up()
    {
        var world = await FakeWorld.Start();
        DataStore.Memory.UserServerPreference[FakeWorld.Author] = "https://evil.example.com";
        world.Write("A:hi");
        world.Command("link");
        var answer = await world.Discord.WaitFor("PATCH", "/itoken");
        Assert.Contains("isn't set up", (string?)answer.Json["content"]);
        Assert.Empty(world.Api.Requests);
    }

    [Fact]
    public async Task Links_with_a_button_and_a_form()
    {
        var world = await FakeWorld.Start();
        world.Command("link");
        var answer = await world.Discord.WaitFor("PATCH", "/itoken");
        Assert.Contains("ABCD2345", (string?)answer.Json["content"]);
        Assert.Equal("linkconfirm", answer.Json.SelectToken("components[0].components[0].custom_id"));
        Assert.Equal(64, (await world.Discord.WaitFor("POST", "/callback")).Json.SelectToken("data.flags"));

        world.Discord.Requests.Clear();
        world.Interact(3, new { custom_id = "linkconfirm", component_type = 2 }, change: i => i["message"] = JObject.FromObject(FakeWorld.MessageJson(1, FakeWorld.Channel)));
        var modal = await world.Discord.WaitFor("POST", "/callback");
        Assert.Equal(9, modal.Json["type"]);

        foreach (var (code, expected) in new[] { ("WRONG2", "isn't right"), (" GOOD23 ", "has been linked") })
        {
            world.Discord.Requests.Clear();
            world.Interact(5, new { custom_id = "linkmodal", components = new[] { new { type = 18, id = 1, component = new { type = 4, id = 2, custom_id = "linkconf", value = code } } } });
            Assert.Contains(expected, (string?)(await world.Discord.WaitFor("PATCH", "/itoken")).Json["content"]);
        }
    }

    [Fact]
    public async Task Changes_the_mode_and_unlinks()
    {
        var world = await FakeWorld.Start();
        var choices = world.Commands.Single(c => (string?)c["name"] == "proxymode").SelectToken("options[0].choices")!;
        Assert.Equal(["off", "tags", "front", "sticky"], choices.Select(c => (string?)c["name"]));
        world.Command("proxymode", [new { name = "mode", type = (int)choices.Parent!.Parent!["type"]!, value = choices[2]!["value"] }]);
        Assert.Equal("front", (await world.Api.WaitFor("PATCH", "/discord")).Json["proxy_mode"]);
        world.Command("unlink");
        Assert.Equal(FakeWorld.Author.ToString(), (await world.Api.WaitFor("DELETE", "/discord")).Json["discord_id"]);
    }

    [Fact]
    public async Task Names_have_the_pronouns_and_the_system_tag()
    {
        var world = await FakeWorld.Start();
        world.Command("systemtag", [new { name = "tag", type = 3, value = "🦊 pack" }]);
        Assert.Contains("Name 🦊 pack", (string?)(await world.Discord.WaitFor("PATCH", "/itoken")).Json["content"]);
        var change = (await world.Api.WaitFor("PATCH", "/discord/settings")).Json;
        Assert.Equal((FakeWorld.Author.ToString(), true), ((string?)change["discord_id"], (bool?)change["tag_on"]));

        world.Write("A: hi");
        Assert.Equal("Ann 🦊 pack", (await world.Discord.WaitFor("POST", "/wtoken")).Json["username"]);

        world = await FakeWorld.Start();
        (world.Tag, world.ShowPronouns) = ("🦊 pack", true);
        world.Command("proxy", [new { name = "message", type = 3, value = "hi" }, new { name = "alter", type = 3, value = FakeWorld.Ann }]);
        Assert.Equal("Ann (she/her) 🦊 pack", (await world.Discord.WaitFor("PATCH", "/itoken")).Json.SelectToken("embeds[0].author.name"));

        world = await FakeWorld.Start();
        world.Tag = "old";
        world.Command("systemtag", [new { name = "shown", type = 5, value = false }]);
        Assert.Contains("turned off", (string?)(await world.Discord.WaitFor("PATCH", "/itoken")).Json["content"]);
        Assert.Null((await world.Api.WaitFor("PATCH", "/discord/settings")).Json["tag"]);

        world = await FakeWorld.Start();
        world.Command("systemtag", [new { name = "tag", type = 3, value = "<:fox:123456789012345678>" }]);
        Assert.Contains("emojis of servers", (string?)(await world.Discord.WaitFor("PATCH", "/itoken")).Json["content"]);
        Assert.DoesNotContain(world.Api.Requests, r => r.Path == "/discord/settings");
    }

    [Fact]
    public async Task Proxy_command_answers_in_DMs_and_uses_the_webhook_in_guilds()
    {
        var world = await FakeWorld.Start();
        world.Command("proxy", [new { name = "message", type = 3, value = "hi" }, new { name = "alter", type = 3, value = FakeWorld.Ann }]);
        var answer = await world.Discord.WaitFor("PATCH", "/itoken");
        Assert.Equal("Ann", answer.Json.SelectToken("embeds[0].author.name"));
        Assert.Equal("hi", answer.Json.SelectToken("embeds[0].description"));
        Assert.Null((await world.Api.WaitFor("POST", "/discord/messages")).Json["guild_id"]);

        world.Command("proxy", [new { name = "message", type = 3, value = "hi" }], guild: true);
        Assert.Equal("Bo", (await world.Discord.WaitFor("POST", "/wtoken")).Json["username"]);

        world = await FakeWorld.Start();
        world.Command("proxy", [new { name = "message", type = 3, value = "hi" }], guild: true, permissions: "1024");
        Assert.Contains("permission", (string?)(await world.Discord.WaitFor("POST", "/callback")).Json.SelectToken("data.content"));
        Assert.DoesNotContain(world.Discord.Requests, r => r.Path.Contains("/wtoken"));
    }

    [Fact]
    public async Task Sends_the_avatar_with_the_card()
    {
        object[] options = [new { name = "message", type = 3, value = "hi" }, new { name = "alter", type = 3, value = FakeWorld.Ann }];
        var world = await FakeWorld.Start();
        world.Images = "https://cdn.systemswitchboard.com/files/avatars/x/";
        world.Files.MediaType = "image/png";
        world.Command("p", options);
        var answer = await world.Discord.WaitFor("PATCH", "/itoken");
        Assert.Equal("attachment://alter-avatar.png", answer.Json.SelectToken("embeds[0].thumbnail.url"));
        Assert.Contains("file content", answer.Body);
        Assert.Equal("/files/avatars/x/Ann", Assert.Single(world.Files.Requests).Path);

        // Discord tries by itself if the CDN gives no image.
        world = await FakeWorld.Start();
        world.Images = "https://cdn.systemswitchboard.com/files/avatars/x/";
        world.Command("p", options);
        Assert.Equal(world.Images + "Ann", (await world.Discord.WaitFor("PATCH", "/itoken")).Json.SelectToken("embeds[0].thumbnail.url"));

        // The bot opens no other addresses.
        world = await FakeWorld.Start();
        world.Images = "https://cdn.systemswitchboard.com.example.com/";
        world.Command("p", options);
        Assert.Equal(world.Images + "Ann", (await world.Discord.WaitFor("PATCH", "/itoken")).Json.SelectToken("embeds[0].thumbnail.url"));
        Assert.Empty(world.Files.Requests);
    }

    private static async Task<List<string?>> Names(FakeWorld world, int count)
    {
        for (int i = 0; i < 300 && world.Api.Requests.Count(r => r.Path == "/discord/messages") < count; i++) await Task.Delay(10);
        return [.. world.Discord.Requests.Where(r => r.Path.Contains("/wtoken")).Select(r => (string?)r.Json["username"])];
    }

    [Fact]
    public async Task Sticky_mode_stays_with_whoever_was_last()
    {
        var world = await FakeWorld.Start();
        world.ProxyMode = "sticky";
        world.Write("one"); // Nobody was last, and Bo came to the front last.
        world.Write("A: two");
        world.Write("three");
        world.Write("\\not proxied");
        world.Write("four");
        world.Write("B: five");
        world.Write("six");
        Assert.Equal(["Bo", "Ann", "Ann", "Ann", "Bo", "Bo"], await Names(world, 6));

        // The command switches too, and goes on as whoever was last.
        world.Command("proxy", [new { name = "message", type = 3, value = "hi" }, new { name = "alter", type = 3, value = FakeWorld.Ann }]);
        Assert.Equal("Ann", (await world.Discord.WaitFor("PATCH", "/itoken")).Json.SelectToken("embeds[0].author.name"));
        world.Write("seven");
        Assert.Equal("Ann", (await Names(world, 8)).Last());
    }

    [Fact]
    public async Task Sticky_mode_survives_a_restart()
    {
        var world = await FakeWorld.Start();
        world.ProxyMode = "sticky";
        world.Last = FakeWorld.Ann;
        world.Write("one");
        Assert.Equal(["Ann"], await Names(world, 1));
    }

    [Fact]
    public async Task Suggests_alters()
    {
        var world = await FakeWorld.Start();
        world.Command("proxy", [new { name = "message", type = 3, value = "hi" }, new { name = "alter", type = 3, value = "an", focused = true }], type: 4);
        var answer = await world.Discord.WaitFor("POST", "/callback");
        Assert.Equal("Ann", answer.Json.SelectToken("data.choices[0].name"));
        Assert.Equal(FakeWorld.Ann, answer.Json.SelectToken("data.choices[0].value"));
        Assert.Single(answer.Json.SelectToken("data.choices")!);
    }

    [Fact]
    public async Task Shows_who_sent_a_message_and_who_is_fronting()
    {
        var world = await FakeWorld.Start();
        world.Command("Who is this?", commandType: 3, target: FakeWorld.MessageJson(FakeWorld.Copy, FakeWorld.Channel));
        var card = (await world.Discord.WaitFor("PATCH", "/itoken")).Json.SelectToken("embeds[0]")!;
        Assert.Equal("Ann", card["title"]);
        Assert.Equal("Hello", card["description"]);
        Assert.Equal(0x336699, card["color"]);
        Assert.Equal("https://cdn.example.com/banner", card.SelectToken("image.url"));
        Assert.Contains($"<@{FakeWorld.Author}>", card["fields"]!.Select(f => (string?)f["value"]));

        world.Discord.Requests.Clear();
        // The commands were registered in requests that are gone now, so look the new ones up in a fresh world.
        world = await FakeWorld.Start();
        world.Command("front");
        Assert.Equal(["Bo", "Ann"], (await world.Discord.WaitFor("PATCH", "/itoken")).Json["embeds"]!.Select(e => (string?)e["title"]));
    }

    [Fact]
    public async Task Only_the_author_can_delete_a_proxied_message()
    {
        await switchboard.Commands.SentAnswers.Delete(FakeWorld.Copy); // Of another test, which had the same ID.
        var world = await FakeWorld.Start();
        world.Command("Delete proxied message", commandType: 3, target: FakeWorld.MessageJson(FakeWorld.Copy, FakeWorld.Channel));
        await world.Discord.WaitFor("DELETE", $"/messages/{FakeWorld.Copy}");
        await world.Api.WaitFor("DELETE", $"/discord/messages/{FakeWorld.Copy}");

        world = await FakeWorld.Start();
        var answer = world.Api.Answer;
        world.Api.Answer = r => r.Method == "GET" ? (200, answer(r)!.Value.Body.Replace(FakeWorld.Author.ToString(), "1")) : answer(r);
        world.Command("Delete proxied message", commandType: 3, target: FakeWorld.MessageJson(FakeWorld.Copy, FakeWorld.Channel));
        Assert.Contains("Only the person", (string?)(await world.Discord.WaitFor("PATCH", "/itoken")).Json["content"]);
        Assert.DoesNotContain(world.Discord.Requests, r => r.Method == "DELETE");
    }

    [Fact]
    public async Task Commands_work_in_guilds_and_for_users()
    {
        var world = await FakeWorld.Start();
        foreach (var name in new[] { "proxy", "p", "whois", "front", "link", "unlink", "proxymode", "connect", "disconnect", "Who is this?", "Delete proxied message" })
        {
            var command = world.Commands.Single(c => (string?)c["name"] == name);
            Assert.Equal([0, 1], command["integration_types"]!.Select(t => (int)t));
            Assert.Equal([0, 1, 2], command["contexts"]!.Select(t => (int)t));
        }
        Assert.Contains(world.Commands, c => (string?)c["name"] == "server");
        // Discord refuses all commands if one of them is longer.
        Assert.All(world.Commands.SelectTokens("$..description"), d => Assert.InRange(((string?)d ?? "").Length, 0, 100));
    }
}
