using System.Collections.Concurrent;
using LibSwitchboard.Api;
using LibSwitchboard.Proxying;
using switchboard.Proxying;

namespace switchboard.Connections;

public enum ConnectResult
{
    Connected,
    /// <summary>Discord or Switchboard didn't answer. The next round tries again.</summary>
    Later,
    /// <summary>The Discord account isn't linked to Switchboard.</summary>
    NotLinked,
    /// <summary>Somebody else is signed in to Discord than who asked for the link.</summary>
    OtherAccount,
}

/// <summary>Who a link to connect was made for, and the API server that they use where they asked.</summary>
public record ConnectFor(ulong User, string Server);

/// <summary>
/// Shows who is fronting as a linked connection on the Discord profile of people who asked for it.
/// </summary>
public class ConnectionService(ConnectionStore store, DiscordOAuth discord, SwitchboardApi api)
{
    private static readonly TimeSpan Interval = TimeSpan.FromSeconds(60);
    /// <summary>How often everybody is checked. This notices new names and accounts that were unlinked in the app.</summary>
    private static readonly TimeSpan CheckAll = TimeSpan.FromHours(1);

    private readonly KeyedLocks _locks = new();
    private readonly ConcurrentDictionary<string, long> _since = [];
    private readonly HashSet<ulong> _waiting = [];
    private DateTimeOffset _checkedAll = DateTimeOffset.MinValue;

    public bool IsConnected(ulong user) => store.Get(user) != null;

    /// <summary>
    /// Finishes signing in: keeps the tokens and fills in the profile. Throws <see cref="AccessRevokedException"/> if Discord refuses.
    /// </summary>
    /// <param name="code">What Discord gave the browser.</param>
    /// <param name="wanted">Who has to have signed in. Null if anybody may.</param>
    public async Task<ConnectResult> Connect(string code, ConnectFor? wanted = null)
    {
        var tokens = await discord.Exchange(code);
        ulong user = await discord.GetUserId(tokens.Access);
        // Nothing is given back, as that would also end a connection which that person has already.
        if (wanted != null && wanted.User != user) return ConnectResult.OtherAccount;
        var server = wanted?.Server ?? DataStore.ServerFor(user, null);
        try
        {
            await api.GetUser(server, user);
        }
        catch (ApiException e)
        {
            await discord.Revoke(tokens);
            if (e.Problem == ApiProblem.NotFound) return ConnectResult.NotLinked;
            throw;
        }

        using (await _locks.Enter(user))
        {
            store.Set(user, new() { Server = server, Tokens = store.Encrypt(user, tokens) });
        }
        _since.TryAdd(server, Now());
        try
        {
            await Update(user);
        }
        catch (Exception e) when (e is HttpRequestException or ApiException)
        {
            Log.Problem("Could not fill in a new linked connection yet", e); // The next round does.
            return ConnectResult.Later;
        }
        // It is forgotten if Discord didn't take it.
        return IsConnected(user) ? ConnectResult.Connected : throw new AccessRevokedException();
    }

    /// <summary>Unix time, a little early in case the server's clock is behind.</summary>
    private static long Now() => DateTimeOffset.UtcNow.ToUnixTimeSeconds() - 60;

    /// <summary>
    /// Removes the connection from the profile and forgets the tokens. Returns false if there was none.
    /// </summary>
    public async Task<bool> Disconnect(ulong user)
    {
        using (await _locks.Enter(user))
        {
            if (store.Get(user) is not { } connection) return false;
            await Clear(user, connection);
            return true;
        }
    }

    /// <summary>
    /// Brings the profile of someone up to date.
    /// </summary>
    public async Task Update(ulong user)
    {
        using (await _locks.Enter(user))
        {
            if (store.Get(user) is not { } connection) return;

            string line;
            try
            {
                var linked = await api.GetUser(connection.Server, user);
                line = DiscordText.FrontLine((linked.Fronting ?? []).Select(a => a.Name));
            }
            catch (ApiException e) when (e.Problem == ApiProblem.NotFound)
            {
                await Clear(user, connection); // Unlinked.
                return;
            }

            if (line == connection.Shown) return;
            try
            {
                if (await SetConnection(user, connection, line) is { } updated) store.Set(user, updated with { Shown = line });
            }
            catch (AccessRevokedException)
            {
                store.Remove(user);
            }
        }
    }

    private async Task Clear(ulong user, Connection connection)
    {
        try
        {
            if (await SetConnection(user, connection, null) is { } updated && store.Decrypt(user, updated) is { } tokens)
                await discord.Revoke(tokens);
        }
        catch (AccessRevokedException)
        {
        }
        store.Remove(user);
    }

    /// <summary>
    /// Sets the connection, with a new token if needed. Returns null if the tokens can't be read.
    /// </summary>
    private async Task<Connection?> SetConnection(ulong user, Connection connection, string? line)
    {
        if (store.Decrypt(user, connection) is not { } tokens)
        {
            // Kept, because the right secret may come back.
            Console.WriteLine($"The connection of {user} was saved with another DISCORD_CLIENT_SECRET. They have to use /connect again.");
            return null;
        }

        async Task Refresh()
        {
            tokens = await discord.Refresh(tokens);
            // Discord gives a new refresh token each time, so it has to be saved before anything can go wrong.
            connection = connection with { Tokens = store.Encrypt(user, tokens) };
            store.Set(user, connection);
        }

        bool refreshed = tokens.Expires < DateTimeOffset.UtcNow.AddMinutes(5);
        if (refreshed) await Refresh();
        try
        {
            await discord.SetConnection(tokens.Access, line);
        }
        catch (AccessRevokedException) when (!refreshed)
        {
            await Refresh();
            await discord.SetConnection(tokens.Access, line);
        }
        return connection;
    }

    /// <summary>
    /// Keeps the profiles up to date until it is stopped.
    /// </summary>
    public async Task Run(CancellationToken stop)
    {
        using var timer = new PeriodicTimer(Interval);
        try
        {
            do await Round();
            while (await timer.WaitForNextTickAsync(stop));
        }
        catch (OperationCanceledException)
        {
        }
    }

    /// <summary>
    /// Asks whose front changed since the last time, and updates only them.
    /// </summary>
    public async Task Round()
    {
        var connections = store.All();
        foreach (var group in connections.GroupBy(c => c.Value.Server))
        {
            try
            {
                var changes = await api.GetFrontChanges(group.Key, _since.GetOrAdd(group.Key, _ => Now()));
                _since[group.Key] = changes.Now;
                var changed = (changes.Changed ?? []).ToHashSet();
                _waiting.UnionWith(group.Select(c => c.Key).Where(id => changed.Contains(id.ToString())));
            }
            catch (ApiException e)
            {
                Log.Problem("Could not ask whose front changed", e);
            }
        }

        _waiting.UnionWith(connections.Where(c => c.Value.Shown == null).Select(c => c.Key));
        if (DateTimeOffset.UtcNow - _checkedAll >= CheckAll)
        {
            _checkedAll = DateTimeOffset.UtcNow;
            _waiting.UnionWith(connections.Select(c => c.Key));
        }

        foreach (var user in _waiting.ToList())
        {
            try
            {
                await Update(user);
                _waiting.Remove(user);
            }
            catch (Exception e)
            {
                Log.Problem("Could not update a linked connection. It will be tried again", e);
            }
        }
    }
}
