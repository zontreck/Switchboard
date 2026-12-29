namespace LibSwitchboard;

public class NetworkInterface
{
    /// <summary>
    /// The one client for all requests to API servers. It doesn't follow redirects, so that a token only goes where it was meant to.
    /// </summary>
    public static readonly HttpClient Client = CreateClient(new SocketsHttpHandler()
    {
        AllowAutoRedirect = false,
        UseCookies = false,
        ConnectTimeout = TimeSpan.FromSeconds(5),
        PooledConnectionLifetime = TimeSpan.FromMinutes(10),
    });

    public static HttpClient CreateClient(HttpMessageHandler handler)
    {
        var client = new HttpClient(handler)
        {
            Timeout = TimeSpan.FromSeconds(10),
            MaxResponseContentBufferSize = 32 * 1024 * 1024,
        };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("SwitchboardBot/" + GlobalConsts.Version);
        return client;
    }

    public static async Task<S2CServerVersionPacket> GetServerVersion(string apiServer)
    {
        var reply = await Client.GetAsync($"{apiServer}/version");
        string replyData = await reply.Content.ReadAsStringAsync();
        return S2CServerVersionPacket.Decode(replyData);
    }
}
