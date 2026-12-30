using System.Net.Http.Headers;
using System.Text;
using LibSwitchboard.Packets;
using LibSwitchboard.Security;
using Newtonsoft.Json;

namespace LibSwitchboard.Api;

public enum ApiProblem
{
    /// <summary>This bot has no token for the server, so it wasn't asked.</summary>
    NotSetUp,
    /// <summary>No usable answer: it is down, slow, or something else answered.</summary>
    Unreachable,
    /// <summary>The server doesn't have it (or the Discord account isn't linked).</summary>
    NotFound,
    /// <summary>The server refused the bot's token.</summary>
    Unauthorized,
    /// <summary>Any other refusal.</summary>
    Refused,
}

public class ApiException(ApiProblem problem, string? reason = null) : Exception($"{problem} {reason}".TrimEnd())
{
    public ApiProblem Problem { get; } = problem;
    /// <summary>The server's error code.</summary>
    public string? Reason { get; } = reason;
}

/// <summary>
/// The part of the Switchboard API that the bot uses.
/// </summary>
public class SwitchboardApi(HttpClient client, ServerTokens tokens)
{
    private static readonly JsonSerializerSettings Json = new() { DateParseHandling = DateParseHandling.None };

    public ServerTokens Tokens => tokens;

    public Task<LinkCode> StartLink(string server, ulong discordId, string discordName) =>
        Ask<LinkCode>(server, HttpMethod.Post, "/discord/link", new { discord_id = discordId.ToString(), discord_name = discordName });

    public Task<LinkedAccount> FinishLink(string server, ulong discordId, string confirmation) =>
        Ask<LinkedAccount>(server, HttpMethod.Put, "/discord/link", new { discord_id = discordId.ToString(), confirmation });

    public Task Unlink(string server, ulong discordId) =>
        Send(server, HttpMethod.Delete, "/discord", new { discord_id = discordId.ToString() });

    public Task SetProxyMode(string server, ulong discordId, string mode) =>
        Send(server, HttpMethod.Patch, "/discord", new { discord_id = discordId.ToString(), proxy_mode = mode });

    /// <summary>
    /// Changes what is added to names, except for what is null, and answers with what it is then.
    /// </summary>
    public Task<NameSettings> ChangeNames(string server, ulong discordId, string? tag = null, bool? tagOn = null)
    {
        var body = new Dictionary<string, object> { ["discord_id"] = discordId.ToString() };
        if (tag != null) body["tag"] = tag;
        if (tagOn is { } on) body["tag_on"] = on;
        return Ask<NameSettings>(server, HttpMethod.Patch, "/discord/settings", body);
    }

    public Task<LinkedUser> GetUser(string server, ulong discordId) =>
        Ask<LinkedUser>(server, HttpMethod.Get, $"/discord/users/{discordId}");

    public Task<List<AlterCard>> GetAlters(string server, ulong discordId) =>
        Ask<List<AlterCard>>(server, HttpMethod.Get, $"/discord/alters/{discordId}");

    public Task<FrontChanges> GetFrontChanges(string server, long since) =>
        Ask<FrontChanges>(server, HttpMethod.Get, $"/discord/fronting?since={since}");

    public Task SaveMessage(string server, ulong messageId, ulong channelId, ulong? guildId, ulong discordId, string alter)
    {
        var body = new Dictionary<string, string>
        {
            ["message_id"] = messageId.ToString(),
            ["channel_id"] = channelId.ToString(),
            ["discord_id"] = discordId.ToString(),
            ["alter"] = alter,
        };
        if (guildId is { } guild) body["guild_id"] = guild.ToString();
        return Send(server, HttpMethod.Post, "/discord/messages", body);
    }

    public Task<ProxiedMessage> GetMessage(string server, ulong messageId) =>
        Ask<ProxiedMessage>(server, HttpMethod.Get, $"/discord/messages/{messageId}");

    public Task DeleteMessage(string server, ulong messageId) =>
        Send(server, HttpMethod.Delete, $"/discord/messages/{messageId}");

    private async Task<T> Ask<T>(string server, HttpMethod method, string path, object? body = null) where T : class =>
        (await Request<T>(server, method, path, body)).Data ?? throw new ApiException(ApiProblem.Unreachable);

    private Task Send(string server, HttpMethod method, string path, object? body = null) =>
        Request<object>(server, method, path, body);

    private async Task<Envelope<T>> Request<T>(string server, HttpMethod method, string path, object? body) where T : class
    {
        if (tokens.TokenFor(server) is not { } token || !ServerUrls.TryNormalize(server, out var url))
            throw new ApiException(ApiProblem.NotSetUp);

        using var request = new HttpRequestMessage(method, url + path);
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        if (body != null)
            request.Content = new StringContent(JsonConvert.SerializeObject(body), Encoding.UTF8, "application/json");

        Envelope<T>? envelope;
        try
        {
            using var reply = await client.SendAsync(request);
            envelope = JsonConvert.DeserializeObject<Envelope<T>>(await reply.Content.ReadAsStringAsync(), Json);
        }
        catch (Exception e) when (e is HttpRequestException or TaskCanceledException or JsonException)
        {
            throw new ApiException(ApiProblem.Unreachable);
        }

        if (envelope is { Success: true }) return envelope;
        throw new ApiException(envelope?.Reason switch
        {
            null or "" or "E9F00" or "E2A03" => ApiProblem.Unreachable,
            "E3A00" => ApiProblem.NotFound,
            "E1A01" or "E1A02" or "E1A03" or "E1A04" or "E2A00" => ApiProblem.Unauthorized,
            _ => ApiProblem.Refused,
        }, envelope?.Reason);
    }
}
