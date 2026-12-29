using System.Collections.Concurrent;
using NetCord.Rest;

namespace switchboard.Proxying;

/// <summary>
/// The bot's own webhook in each channel. It is created once and found again after a restart.
/// </summary>
public class WebhookCache(RestClient rest, ulong applicationId)
{
    private const string Name = "Switchboard Proxy";

    private readonly ConcurrentDictionary<ulong, Lazy<Task<IncomingWebhook>>> _webhooks = new();

    public async Task<IncomingWebhook> Get(ulong channelId)
    {
        var entry = _webhooks.GetOrAdd(channelId, id => new(() => FindOrCreate(id)));
        try
        {
            return await entry.Value;
        }
        catch
        {
            _webhooks.TryRemove(new(channelId, entry));
            throw;
        }
    }

    public void Forget(ulong channelId) => _webhooks.TryRemove(channelId, out _);

    private async Task<IncomingWebhook> FindOrCreate(ulong channelId)
    {
        var existing = (await rest.GetChannelWebhooksAsync(channelId))
            .OfType<IncomingWebhook>()
            .FirstOrDefault(w => w.ApplicationId == applicationId && !string.IsNullOrEmpty(w.Token));
        return existing ?? await rest.CreateWebhookAsync(channelId, new WebhookProperties(Name));
    }
}
