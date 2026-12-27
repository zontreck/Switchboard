using LibSwitchboard;
using LibSwitchboard.Api;
using LibSwitchboard.Security;
using NetCord.Gateway;
using switchboard.Connections;
using switchboard.Proxying;

namespace switchboard;

/// <summary>
/// What the commands work with.
/// </summary>
class BotServices
{
    public static BotServices Current { get; private set; } = null!;

    public SwitchboardApi Api { get; }
    public LinkCache Links { get; }
    public ProxyService Proxy { get; }
    /// <summary>Null unless DISCORD_CLIENT_SECRET and PUBLIC_URL are set.</summary>
    public ConnectionService? Connections { get; }
    public CallbackServer? Web { get; }

    /// <param name="settings">What was read from the environment.</param>
    /// <param name="client">The connection to Discord.</param>
    /// <param name="api">Sends requests to API servers.</param>
    /// <param name="discord">Sends the requests to Discord that don't use the bot's token: files, and OAuth2.</param>
    public BotServices(MemoryState settings, GatewayClient client, HttpClient api, HttpClient discord)
    {
        var perServer = ServerTokens.Parse(settings.ServerTokens, out var problem);
        if (problem != null) Console.WriteLine(problem);
        Api = new(api, new ServerTokens(settings.AccessToken, perServer, () => DataStore.Memory.GlobalURL));
        Links = new(Api);
        Proxy = new(client, Api, Links, discord);

        if (settings.ClientSecret != null && settings.PublicUrl != null)
        {
            if (ServerUrls.TryNormalize(settings.PublicUrl, out var publicUrl))
            {
                var oauth = new DiscordOAuth(discord, client.Id, settings.ClientSecret, CallbackServer.RedirectUri(publicUrl));
                Connections = new(new ConnectionStore(new TokenVault(settings.ClientSecret)), oauth, Api);
                Web = new(Connections, oauth, publicUrl, settings.HttpPort);
            }
            else
            {
                Console.WriteLine("PUBLIC_URL isn't an https address, so linked connections are off.");
            }
        }
        Current = this;
    }
}
