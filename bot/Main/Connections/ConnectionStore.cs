using LibSwitchboard.Security;
using Newtonsoft.Json;

namespace switchboard.Connections;

/// <summary>
/// What Discord gave us to update someone's linked connection.
/// </summary>
public record OAuthTokens(string Access, string Refresh, DateTimeOffset Expires);

public record Connection
{
    /// <summary>The API server that says who is fronting.</summary>
    public string Server { get; init; } = "";
    /// <summary>The <see cref="OAuthTokens"/>, encrypted.</summary>
    public string Tokens { get; init; } = "";
    /// <summary>What is on the profile now.</summary>
    public string? Shown { get; init; }
}

/// <summary>
/// The people who connected their Discord profile, in connections.json.
/// </summary>
public class ConnectionStore
{
    private const string FileName = "connections.json";

    private readonly TokenVault _vault;
    private readonly object _lock = new();
    private readonly Dictionary<ulong, Connection> _connections;

    public ConnectionStore(TokenVault vault)
    {
        _vault = vault;
        string path = Path.Combine(DataStore.GetDataPath(), FileName);
        _connections = File.Exists(path)
            ? JsonConvert.DeserializeObject<Dictionary<ulong, Connection>>(File.ReadAllText(path)) ?? []
            : [];
    }

    public Connection? Get(ulong user)
    {
        lock (_lock) return _connections.GetValueOrDefault(user);
    }

    public List<KeyValuePair<ulong, Connection>> All()
    {
        lock (_lock) return [.. _connections];
    }

    public void Set(ulong user, Connection connection)
    {
        lock (_lock)
        {
            _connections[user] = connection;
            Save();
        }
    }

    public void Remove(ulong user)
    {
        lock (_lock)
        {
            if (_connections.Remove(user)) Save();
        }
    }

    public string Encrypt(ulong user, OAuthTokens tokens) => _vault.Encrypt(JsonConvert.SerializeObject(tokens), user.ToString());

    /// <summary>
    /// The tokens, or null if they were encrypted with another client secret.
    /// </summary>
    public OAuthTokens? Decrypt(ulong user, Connection connection) =>
        _vault.Decrypt(connection.Tokens, user.ToString()) is { } json ? JsonConvert.DeserializeObject<OAuthTokens>(json) : null;

    private void Save() => DataStore.WriteFile(FileName, JsonConvert.SerializeObject(_connections, Formatting.Indented));
}
