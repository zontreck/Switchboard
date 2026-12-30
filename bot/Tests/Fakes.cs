using System.Collections.Concurrent;
using System.Net;
using System.Text;
using System.Threading.Channels;
using LibSwitchboard;
using NetCord;
using NetCord.Gateway;
using NetCord.Gateway.Compression;
using NetCord.Gateway.WebSockets;
using NetCord.Rest;
using Newtonsoft.Json.Linq;
using switchboard;

namespace Tests;

public record Sent(string Method, string Host, string Path, string? Authorization, string Body)
{
    public JObject Json
    {
        get
        {
            // Messages with files are multipart, with the JSON in the first part.
            int start = Body.IndexOf('{');
            using var reader = new Newtonsoft.Json.JsonTextReader(new StringReader(Body[start..])) { SupportMultipleContent = true };
            return JObject.Load(reader);
        }
    }
}

/// <summary>
/// Answers HTTP requests from a function, and remembers them.
/// </summary>
public class FakeHttp : HttpMessageHandler
{
    public ConcurrentQueue<Sent> Requests { get; } = new();
    public Func<Sent, (int Status, string Body)?> Answer { get; set; } = _ => null;
    public string MediaType { get; set; } = "application/json";

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        var body = request.Content == null ? "" : await request.Content.ReadAsStringAsync(cancellationToken);
        var sent = new Sent(request.Method.Method, request.RequestUri!.Host, request.RequestUri.PathAndQuery, request.Headers.Authorization?.ToString(), body);
        Requests.Enqueue(sent);
        var (status, text) = Answer(sent) ?? (404, "{\"message\": \"Unknown\", \"code\": 0}");
        return new((HttpStatusCode)status) { Content = new StringContent(text, Encoding.UTF8, MediaType), RequestMessage = request };
    }

    public async Task<Sent> WaitFor(string method, string pathPart)
    {
        for (int i = 0; i < 300; i++)
        {
            if (Requests.FirstOrDefault(r => r.Method == method && r.Path.Contains(pathPart)) is { } found) return found;
            await Task.Delay(10);
        }
        throw new TimeoutException($"No {method} {pathPart}. There were: {string.Join(", ", Requests.Select(r => r.Method + " " + r.Path))}");
    }
}

/// <summary>
/// The bot, connected to a Discord and a Switchboard server that only exist in memory.
/// </summary>
sealed class FakeWorld : IWebSocketConnectionProvider, IWebSocketConnection
{
    public const ulong Bot = 900000000000000001, Guild = 200000000000000001, Channel = 300000000000000001, Thread = 300000000000000002,
        Author = 400000000000000001, Message = 500000000000000001, Webhook = 600000000000000001, Copy = 700000000000000001,
        EveryoneRole = Guild, BotRole = 800000000000000001, OpenRole = 800000000000000002, ClosedRole = 800000000000000003;

    public const string Ann = "aaaaaaaa-0000-4000-8000-000000000001", Bo = "bbbbbbbb-0000-4000-8000-000000000002";

    public FakeHttp Discord { get; } = new();
    public FakeHttp Api { get; } = new();
    public FakeHttp Files { get; } = new();
    public string ProxyMode { get; set; } = "tags";
    public string? Last { get; set; }
    public string Tag { get; set; } = "";
    public bool TagOn { get; set; } = true;
    public bool ShowPronouns { get; set; }
    /// <summary>Where the avatars are.</summary>
    public string Images { get; set; } = "https://cdn.example.com/";
    public int WebhookStatus { get; set; } = 200;
    public int DeleteStatus { get; set; } = 204;
    public bool ApiDown { get; set; }

    private readonly Channel<string> _events = System.Threading.Channels.Channel.CreateUnbounded<string>();
    private readonly string _data = Directory.CreateTempSubdirectory("switchboard-bot-tests").FullName;
    private byte[] _rest = [];
    private int _sequence;
    private GatewayClient _client = null!;
    public RestClient Rest => _client.Rest;

    public static async Task<FakeWorld> Start(long botPermissions = 0x7FFFFFFF, long channelDenies = 0, Action<MemoryState>? configure = null)
    {
        var world = new FakeWorld();
        var settings = MemoryState.Instance;
        settings.LoadFromEnvironment(name => name == "SWITCHBOARD_TOKEN" ? "atp_admin" : null);
        settings.DataPath = world._data;
        configure?.Invoke(settings);
        DataStore.Memory.GlobalURL = GlobalConsts.OfficialServer;
        DataStore.Memory.UserServerPreference.Clear();
        DataStore.Memory.GuildServerPreference.Clear();

        world.Discord.Answer = world.AnswerDiscord;
        world.Api.Answer = world.AnswerApi;
        world.Files.Answer = _ => (200, "file content");

        var token = new BotToken(Convert.ToBase64String(Encoding.UTF8.GetBytes(Bot.ToString())) + ".AAAAAA.AAAA");
        var client = world._client = new GatewayClient(token, new GatewayClientConfiguration()
        {
            WebSocketConnectionProvider = world,
            Compression = new UncompressedGatewayCompression(),
            Intents = GatewayIntents.AllNonPrivileged | GatewayIntents.MessageContent,
            RestClientConfiguration = new() { RequestHandler = new RestRequestHandler(world.Discord) },
        });
        _ = new BotServices(settings, client, NetworkInterface.CreateClient(world.Api), new HttpClient(world.Files));
        var manager = Program.SetUp(client);
        await manager.RegisterCommandsAsync(client.Rest, client.Id);

        var ready = new TaskCompletionSource();
        client.GuildCreate += _ => { ready.TrySetResult(); return default; };
        world._events.Writer.TryWrite("""{"op": 10, "d": {"heartbeat_interval": 40000}}""");
        await client.StartAsync();
        world.Event("READY", new { v = 10, user = User(Bot, "Switchboard", true), guilds = Array.Empty<object>(), session_id = "s", resume_gateway_url = "wss://example.com", application = new { id = Bot.ToString(), flags = 0 } });
        world.Event("GUILD_CREATE", JObject.FromObject(new
        {
            id = Guild.ToString(), name = "Guild", owner_id = "1", premium_tier = 0, joined_at = "2026-01-01T00:00:00Z", large = false, member_count = 2,
            afk_timeout = 0, verification_level = 0, default_message_notifications = 0, explicit_content_filter = 0, mfa_level = 0, nsfw_level = 0,
            system_channel_flags = 0, preferred_locale = "en-US", premium_progress_bar_enabled = false,
            features = Array.Empty<object>(), emojis = Array.Empty<object>(), stickers = Array.Empty<object>(), voice_states = Array.Empty<object>(),
            presences = Array.Empty<object>(), stage_instances = Array.Empty<object>(), guild_scheduled_events = Array.Empty<object>(), soundboard_sounds = Array.Empty<object>(),
            roles = new[] { Role(EveryoneRole, 0x400 | 0x800 | 0x4000 | 0x8000), Role(BotRole, botPermissions), Role(OpenRole, 0, true), Role(ClosedRole, 0) },
            members = new[] { new { user = User(Bot, "Switchboard", true), roles = new[] { BotRole.ToString() }, joined_at = "2026-01-01T00:00:00Z", deaf = false, mute = false, flags = 0 } },
            channels = new[] { new { id = Channel.ToString(), type = 0, name = "general", position = 0, permission_overwrites = new[] { new { id = BotRole.ToString(), type = 0, allow = "0", deny = channelDenies.ToString() } } } },
            threads = new[] { new { id = Thread.ToString(), type = 11, name = "thread", parent_id = Channel.ToString(), owner_id = "1", message_count = 1, member_count = 1, total_message_sent = 1,
                thread_metadata = new { archived = false, auto_archive_duration = 60, archive_timestamp = "2026-01-01T00:00:00Z", locked = false } } },
        }));
        await ready.Task.WaitAsync(TimeSpan.FromSeconds(5));
        return world;
    }

    private static object Role(ulong id, long permissions, bool mentionable = false) => new
    {
        id = id.ToString(), name = "role", permissions = permissions.ToString(), mentionable, position = 0, color = 0, colors = new { primary_color = 0 }, hoist = false, managed = false, flags = 0
    };

    public static object User(ulong id, string name, bool bot = false) => new { id = id.ToString(), username = name, discriminator = "0", bot };

    public void Event(string name, object data) =>
        _events.Writer.TryWrite(new JObject { ["op"] = 0, ["s"] = ++_sequence, ["t"] = name, ["d"] = JToken.FromObject(data) }.ToString());

    /// <summary>Somebody writes a message in the guild.</summary>
    public void Write(string content, Action<JObject>? change = null)
    {
        var message = JObject.FromObject(new
        {
            id = Message.ToString(), channel_id = Channel.ToString(), guild_id = Guild.ToString(), content, type = 0, flags = 0, tts = false, mention_everyone = false, pinned = false,
            timestamp = "2026-01-01T00:00:00Z", author = User(Author, "ann"),
            member = new { roles = Array.Empty<string>(), joined_at = "2026-01-01T00:00:00Z", deaf = false, mute = false, flags = 0 },
            mentions = Array.Empty<object>(), mention_roles = Array.Empty<object>(), attachments = Array.Empty<object>(), embeds = Array.Empty<object>(),
        });
        change?.Invoke(message);
        Event("MESSAGE_CREATE", message);
    }

    /// <summary>Somebody uses a command, button or form. Without a guild it is in DMs.</summary>
    public void Interact(int type, object data, bool guild = false, string permissions = "2048", Action<JObject>? change = null)
    {
        var interaction = JObject.FromObject(new
        {
            id = "123", application_id = Bot.ToString(), type, data, token = "itoken", version = 1, app_permissions = "2147483647", locale = "en-US", entitlements = Array.Empty<object>(),
            context = guild ? 0 : 2, attachment_size_limit = 10485760, authorizing_integration_owners = new { },
            channel_id = Channel.ToString(), channel = guild ? (object)new { id = Channel.ToString(), type = 0, name = "general", position = 0, permission_overwrites = Array.Empty<object>() } : new { id = Channel.ToString(), type = 1, recipients = Array.Empty<object>() },
        });
        if (guild)
        {
            interaction["guild_id"] = Guild.ToString();
            interaction["guild"] = JObject.FromObject(new { id = Guild.ToString(), locale = "en-US", features = Array.Empty<string>() });
            interaction["member"] = JObject.FromObject(new { user = User(Author, "ann"), roles = Array.Empty<string>(), joined_at = "2026-01-01T00:00:00Z", deaf = false, mute = false, flags = 0, permissions });
        }
        else interaction["user"] = JObject.FromObject(User(Author, "ann"));
        change?.Invoke(interaction);
        Event("INTERACTION_CREATE", interaction);
    }

    /// <summary>The ID that a command was registered with is its place in the list.</summary>
    public void Command(string name, object[]? options = null, bool guild = false, string permissions = "2048", int commandType = 1, object? target = null, int type = 2)
    {
        var data = JObject.FromObject(new { id = CommandId(name), name, type = commandType, options = options ?? [] });
        if (target != null)
        {
            data["target_id"] = Copy.ToString();
            data["resolved"] = JObject.FromObject(new { messages = new Dictionary<string, object> { [Copy.ToString()] = target } });
        }
        Interact(type, data, guild, permissions);
    }

    public JArray Commands => JArray.Parse(Discord.Requests.First(r => r.Method == "PUT" && r.Path.EndsWith("/commands")).Body);

    private string CommandId(string name) => (1000 + Commands.ToList().FindIndex(c => (string?)c["name"] == name)).ToString();

    public static object MessageJson(ulong id, ulong channel) => new
    {
        id = id.ToString(), channel_id = channel.ToString(), content = "", type = 0, flags = 0, tts = false, mention_everyone = false, pinned = false, timestamp = "2026-01-01T00:00:00Z",
        author = User(Webhook, "Ann", true), webhook_id = Webhook.ToString(), mentions = Array.Empty<object>(), mention_roles = Array.Empty<object>(), attachments = Array.Empty<object>(), embeds = Array.Empty<object>(),
    };

    private (int, string)? AnswerDiscord(Sent request)
    {
        static string Json(object value) => JToken.FromObject(value).ToString();
        var path = request.Path.Split('?')[0];
        if (request.Method == "PUT" && path.EndsWith("/commands"))
        {
            var commands = JArray.Parse(request.Body);
            for (int i = 0; i < commands.Count; i++)
            {
                commands[i]["id"] = (1000 + i).ToString();
                commands[i]["application_id"] = Bot.ToString();
                commands[i]["version"] = "1";
                commands[i]["description"] ??= "";
            }
            return (200, commands.ToString());
        }
        if (path.EndsWith("/callback")) return (204, "");
        if (path.Contains("/itoken")) return request.Method == "DELETE" ? (204, "") : (200, Json(MessageJson(Copy, Channel)));
        if (request.Method == "GET" && path.EndsWith("/webhooks")) return (200, "[]");
        if (request.Method == "POST" && path.EndsWith("/webhooks"))
            return (200, Json(new { id = Webhook.ToString(), type = 1, name = "Switchboard Proxy", token = "wtoken", channel_id = Channel.ToString(), application_id = Bot.ToString() }));
        if (request.Method == "POST" && path.EndsWith("/wtoken"))
            return WebhookStatus == 200 ? (200, Json(MessageJson(Copy, Channel))) : (WebhookStatus, """{"message": "No", "code": 50035}""");
        if (request.Method == "DELETE" && path.EndsWith($"/messages/{Message}")) return DeleteStatus == 204 ? (204, "") : (DeleteStatus, """{"message": "No", "code": 50013}""");
        if (request.Method == "DELETE" && path.Contains("/messages/")) return (204, "");
        if (path.EndsWith("/users/@me/channels")) return (200, Json(new { id = "777", type = 1, recipients = new[] { User(Author, "ann") } }));
        if (request.Method == "POST" && path.EndsWith("/channels/777/messages")) return (200, Json(MessageJson(778, 777)));
        return null;
    }

    private (int, string)? AnswerApi(Sent request)
    {
        static (int, string) Ok(object? data) => (200, new JObject { ["success"] = true, ["reason"] = "", ["data"] = data == null ? null : JToken.FromObject(data) }.ToString());
        object Card(string id, string name, string tag) => new { id, name, proxy_name = "", proxies = new[] { tag }, pronouns = "she/her", color = "FF336699", avatar = Images + name, banner = "https://cdn.example.com/banner", bio = "Hello", start = 1760000000 };

        if (ApiDown) return (502, "<html>Bad gateway</html>");
        if (request.Path == $"/discord/users/{Author}") return Ok(new { user = "u", username = "system", proxy_mode = ProxyMode, last = Last, tag = TagOn ? Tag : "", show_pronouns = ShowPronouns, fronting = new[] { Card(Bo, "Bo", "B:text"), Card(Ann, "Ann", "A:text") } });
        if (request.Path == $"/discord/alters/{Author}") return Ok(new[] { Card(Ann, "Ann", "A:text"), Card(Bo, "Bo", "B:text") });
        if (request.Path == $"/discord/messages/{Copy}" && request.Method == "GET") return Ok(new { discord_id = Author.ToString(), channel_id = Channel.ToString(), alter = Card(Ann, "Ann", "A:text") });
        if (request.Path == "/discord/link" && request.Method == "POST") return Ok(new { code = "ABCD2345", expires = 1760000000 });
        if (request.Path == "/discord/link" && request.Method == "PUT")
            return request.Json["confirmation"]?.ToString() == "GOOD23" ? Ok(new { user = "u", username = "system" }) : (200, """{"success": false, "reason": "E1A05"}""");
        if (request.Path == "/discord/settings")
        {
            Tag = (string?)request.Json["tag"] ?? Tag;
            TagOn = (bool?)request.Json["tag_on"] ?? TagOn;
            return Ok(new { tag = Tag, tag_on = TagOn, show_pronouns = ShowPronouns });
        }
        if (request.Path is "/discord" or "/discord/messages" || request.Path.StartsWith("/discord/messages/") && request.Method == "DELETE") return Ok(null);
        return (200, """{"success": false, "reason": "E3A00"}""");
    }

    // The connection to Discord's gateway.
    IWebSocketConnection IWebSocketConnectionProvider.CreateConnection() => this;
    int? IWebSocketConnection.CloseStatus => null;
    string? IWebSocketConnection.CloseStatusDescription => null;
    ValueTask IWebSocketConnection.OpenAsync(Uri uri, CancellationToken cancellationToken) => default;
    void IWebSocketConnection.Abort() => _events.Writer.TryComplete();
    ValueTask IWebSocketConnection.CloseAsync(int closeStatus, string? closeStatusDescription, CancellationToken cancellationToken) => default;
    ValueTask IWebSocketConnection.SendAsync(ReadOnlyMemory<byte> buffer, WebSocketMessageType messageType, WebSocketMessageFlags messageFlags, CancellationToken cancellationToken) => default;
    void IDisposable.Dispose() { }

    async ValueTask<WebSocketConnectionReceiveResult> IWebSocketConnection.ReceiveAsync(Memory<byte> buffer, CancellationToken cancellationToken)
    {
        if (_rest.Length == 0) _rest = Encoding.UTF8.GetBytes(await _events.Reader.ReadAsync(cancellationToken));
        int count = Math.Min(buffer.Length, _rest.Length);
        _rest.AsSpan(0, count).CopyTo(buffer.Span);
        _rest = _rest[count..];
        return new(count, WebSocketMessageType.Text, _rest.Length == 0);
    }
}
