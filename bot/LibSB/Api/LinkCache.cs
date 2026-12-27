using System.Collections.Concurrent;
using LibSwitchboard.Packets;

namespace LibSwitchboard.Api;

/// <summary>
/// Remembers for a minute who is linked and which alters they have, so that the API isn't asked for every message.
/// </summary>
public class LinkCache(SwitchboardApi api, TimeProvider? time = null)
{
    private static readonly TimeSpan Keep = TimeSpan.FromSeconds(60);
    /// <summary>How long to wait before asking again after the server couldn't be reached.</summary>
    private static readonly TimeSpan KeepFailure = TimeSpan.FromSeconds(15);
    private const int MaxEntries = 20_000;

    private record Entry<T>(Lazy<Task<T?>> Value, DateTimeOffset Since);

    private readonly TimeProvider _time = time ?? TimeProvider.System;
    private readonly ConcurrentDictionary<(string, ulong), Entry<LinkedUser>> _users = new();
    private readonly ConcurrentDictionary<(string, ulong), Entry<List<AlterCard>>> _alters = new();

    /// <summary>The linked account, or null if there is none.</summary>
    public Task<LinkedUser?> GetUser(string server, ulong discordId) =>
        Get(_users, server, discordId, () => api.GetUser(server, discordId));

    /// <summary>All alters, or null if the account isn't linked.</summary>
    public Task<List<AlterCard>?> GetAlters(string server, ulong discordId) =>
        Get(_alters, server, discordId, () => api.GetAlters(server, discordId));

    /// <summary>Forgets what is known of someone, on all servers.</summary>
    public void Invalidate(ulong discordId)
    {
        foreach (var key in _users.Keys.Where(k => k.Item2 == discordId)) _users.TryRemove(key, out _);
        foreach (var key in _alters.Keys.Where(k => k.Item2 == discordId)) _alters.TryRemove(key, out _);
    }

    private Task<T?> Get<T>(ConcurrentDictionary<(string, ulong), Entry<T>> cache, string server, ulong discordId, Func<Task<T>> ask) where T : class
    {
        var now = _time.GetUtcNow();
        if (cache.Count > MaxEntries)
            foreach (var (key, old) in cache)
                if (!IsFresh(old, now)) cache.TryRemove(key, out _);

        Entry<T> Create() => new(new(() => OrNull(ask)), now);
        return cache.AddOrUpdate((server, discordId), _ => Create(), (_, old) => IsFresh(old, now) ? old : Create()).Value.Value;
    }

    private static bool IsFresh<T>(Entry<T> entry, DateTimeOffset now) =>
        now - entry.Since < (entry.Value is { IsValueCreated: true, Value.IsFaulted: true } ? KeepFailure : Keep);

    private static async Task<T?> OrNull<T>(Func<Task<T>> ask) where T : class
    {
        try
        {
            return await ask();
        }
        catch (ApiException e) when (e.Problem == ApiProblem.NotFound)
        {
            return null;
        }
    }
}
