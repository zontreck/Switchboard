namespace switchboard;

class MemoryState
{
    private static readonly object lck = new object();
    private static MemoryState? instance = null;
    private MemoryState()
    {

    }

    public static MemoryState Instance
    {
        get
        {
            lock (lck)
            {
                if (instance == null) instance = new();
                return instance;
            }
        }
    }
    /// <summary>
    /// This is the discord token used to login to discord's servers. (BOT_TOKEN or --token)
    /// </summary>
    public string? DiscordToken;

    /// <summary>
    /// This is used to control the backend. This is a personal access token with admin access, created within the app by a user with Administrator permissions. It can be revoked there if it is ever leaked. It is only sent to the servers that LibSwitchboard.Security.ServerTokens allows. (SWITCHBOARD_TOKEN)
    /// </summary>
    public string? AccessToken;

    /// <summary>
    /// Tokens for other servers, as a JSON object of address to token. (SWITCHBOARD_TOKENS)
    /// </summary>
    public string? ServerTokens;

    /// <summary>
    /// The OAuth2 client secret of the Discord application. Linked connections need it. (DISCORD_CLIENT_SECRET)
    /// </summary>
    public string? ClientSecret;

    /// <summary>
    /// Where browsers reach the bot's own web server. (PUBLIC_URL)
    /// </summary>
    public string? PublicUrl;

    /// <summary>
    /// The port that the bot's web server listens on. (HTTP_PORT)
    /// </summary>
    public int HttpPort = 8080;

    /// <summary>
    /// Whether the bot installs newer versions of itself. (AUTO_UPDATE)
    /// </summary>
    public bool AutoUpdate = true;

    /// <summary>
    /// The tag of the Docker image that this runs in. The image sets it. (IMAGE_TAG)
    /// </summary>
    public string? ImageTag;

    /// <summary>
    /// Used to indicate where we find the persistent data files
    /// </summary>
    public bool DockerEnv;

    /// <summary>
    /// Replaces the data directory. Used by tests.
    /// </summary>
    public string? DataPath;

    public void LoadFromEnvironment(Func<string, string?> read)
    {
        // The docker image used to declare BOT_TOKEN as NotSet.
        string? Get(string name) => read(name)?.Trim() is { Length: > 0 } value && value != "NotSet" ? value : null;

        DiscordToken = Get("BOT_TOKEN");
        AccessToken = Get("SWITCHBOARD_TOKEN");
        ServerTokens = Get("SWITCHBOARD_TOKENS");
        ClientSecret = Get("DISCORD_CLIENT_SECRET");
        PublicUrl = Get("PUBLIC_URL");
        HttpPort = int.TryParse(Get("HTTP_PORT"), out int port) && port is > 0 and < 65536 ? port : 8080;
        ImageTag = Get("IMAGE_TAG");
        AutoUpdate = Get("AUTO_UPDATE")?.ToLowerInvariant() is not ("false" or "0" or "no" or "off");
    }
}
