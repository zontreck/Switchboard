using Newtonsoft.Json;

namespace LibSwitchboard.Security;

/// <summary>
/// Checks addresses of API servers. Anybody on Discord can suggest one with /server user custom.
/// </summary>
public static class ServerUrls
{
    /// <summary>
    /// Accepts an absolute https address without credentials, query or fragment, and removes slashes at its end.
    /// </summary>
    public static bool TryNormalize(string? input, out string url)
    {
        url = "";
        input = input?.Trim();
        if (string.IsNullOrEmpty(input) || input.Length > 200 || input.Contains('@') || input.Contains('\\')) return false;
        if (!Uri.TryCreate(input, UriKind.Absolute, out var uri)) return false;
        if (uri.Scheme != Uri.UriSchemeHttps || uri.IdnHost.Length == 0) return false;
        if (uri.UserInfo.Length > 0 || uri.Query.Length > 0 || uri.Fragment.Length > 0) return false;

        url = Origin(uri) + uri.AbsolutePath.TrimEnd('/');
        return true;
    }

    /// <summary>
    /// The scheme, host and port of an address, or null if it isn't an acceptable one.
    /// </summary>
    public static string? OriginOf(string? input) => TryNormalize(input, out var url) ? Origin(new Uri(url)) : null;

    private static string Origin(Uri uri) =>
        "https://" + uri.IdnHost.ToLowerInvariant() + (uri.IsDefaultPort ? "" : ":" + uri.Port);
}

/// <summary>
/// Decides which token a server gets. The administrator's token can read every account, so it goes to the official servers
/// and the one that a developer made the default, and never to an address that somebody typed into Discord.
/// </summary>
public class ServerTokens
{
    private readonly string? _adminToken;
    private readonly Dictionary<string, string> _perServer;
    private readonly Func<string> _globalUrl;

    public ServerTokens(string? adminToken, IReadOnlyDictionary<string, string>? perServer, Func<string> globalUrl)
    {
        _adminToken = adminToken;
        _globalUrl = globalUrl;
        _perServer = [];
        foreach (var (address, token) in perServer ?? new Dictionary<string, string>())
        {
            var origin = ServerUrls.OriginOf(address);
            if (origin != null && !string.IsNullOrWhiteSpace(token)) _perServer[origin] = token.Trim();
        }
    }

    /// <summary>
    /// The token for this server, or null if it must not be contacted.
    /// </summary>
    public string? TokenFor(string? url)
    {
        var origin = ServerUrls.OriginOf(url);
        if (origin == null) return null;
        if (_perServer.TryGetValue(origin, out var token)) return token;
        return OfficialOrigins().Contains(origin) ? _adminToken : null;
    }

    /// <summary>
    /// Every server that this bot is set up with.
    /// </summary>
    public IReadOnlyList<string> KnownServers() =>
        [.. OfficialOrigins().Concat(_perServer.Keys).Distinct().Where(o => TokenFor(o) != null)];

    private IEnumerable<string> OfficialOrigins() =>
        new[] { _globalUrl(), GlobalConsts.OfficialServer, GlobalConsts.OfficialTestServer }
            .Select(ServerUrls.OriginOf).OfType<string>();

    /// <summary>
    /// Reads SWITCHBOARD_TOKENS: a JSON object of server address to token. Problems never include a token.
    /// </summary>
    public static Dictionary<string, string> Parse(string? json, out string? problem)
    {
        problem = null;
        if (string.IsNullOrWhiteSpace(json)) return [];
        try
        {
            var parsed = JsonConvert.DeserializeObject<Dictionary<string, string>>(json) ?? [];
            var bad = parsed.Keys.Where(k => ServerUrls.OriginOf(k) == null).ToList();
            if (bad.Count > 0) problem = $"SWITCHBOARD_TOKENS has {bad.Count} address(es) that aren't valid https addresses. They are ignored.";
            return parsed;
        }
        catch (JsonException)
        {
            problem = "SWITCHBOARD_TOKENS isn't a JSON object of server address to token. It is ignored.";
            return [];
        }
    }
}
