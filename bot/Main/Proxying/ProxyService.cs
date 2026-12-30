using System.Collections.Concurrent;
using System.Net;
using System.Text.RegularExpressions;
using LibSwitchboard.Api;
using LibSwitchboard.Packets;
using LibSwitchboard.Proxying;
using NetCord;
using NetCord.Gateway;
using NetCord.Rest;

namespace switchboard.Proxying;

/// <summary>
/// A reason not to proxy that is meant for the person who wrote the message.
/// </summary>
public class ProxyProblemException(string message) : Exception(message);

/// <summary>
/// A file that was downloaded to be sent again.
/// </summary>
public record FileCopy(string Name, string? Description, byte[] Data)
{
    public AttachmentProperties ToProperties() => new(Name, new MemoryStream(Data, false)) { Description = Description };
}

/// <summary>
/// A message to send as an alter through a webhook.
/// </summary>
public record OutgoingMessage(Guild Guild, ulong ChannelId, ulong AuthorId, Permissions AuthorPermissions, AlterCard Alter, string Name, string Text)
{
    /// <summary>What it answers, as one line above the text.</summary>
    public string? ReplyLine { get; init; }
    /// <summary>The person to notify of the answer.</summary>
    public ulong? ReplyMention { get; init; }
    public IReadOnlyList<Attachment> Attachments { get; init; } = [];
    public MessageFlags Flags { get; init; }
}

/// <summary>
/// Sends messages again under the name and picture of an alter.
/// </summary>
public partial class ProxyService(GatewayClient client, SwitchboardApi api, LinkCache links, HttpClient files)
{
    private const long MiB = 1024 * 1024;
    /// <summary>The most that is held in memory for one message.</summary>
    private const long MaxTotalFiles = 100 * MiB;

    /// <summary>Larger ones are left to Discord.</summary>
    private const long MaxAvatar = 8 * MiB;

    private const Permissions Needed = InstallSettings.Needed;

    private static readonly KeyValuePair<Permissions, string>[] NeededNames =
    [
        new(Permissions.ViewChannel, "View Channel"),
        new(Permissions.ManageWebhooks, "Manage Webhooks"),
        new(Permissions.ManageMessages, "Manage Messages"),
    ];

    [GeneratedRegex(@"<@!?(\d{15,20})>")]
    private static partial Regex UserMention();

    [GeneratedRegex(@"<@&(\d{15,20})>")]
    private static partial Regex RoleMention();

    private readonly WebhookCache _webhooks = new(client.Rest, client.Id);
    private readonly KeyedLocks _order = new();
    private readonly SemaphoreSlim _transfers = new(2, 2);
    private readonly ConcurrentDictionary<ulong, DateTimeOffset> _noticed = new();
    private readonly ConcurrentDictionary<string, string> _last = new();
    private readonly ConcurrentDictionary<ulong, string> _sentThrough = new();
    private readonly ConcurrentQueue<ulong> _sentOrder = new();

    /// <summary>
    /// Handles any new message. Never throws.
    /// </summary>
    public async Task HandleMessage(Message message)
    {
        try
        {
            await Handle(message);
        }
        catch (ApiException)
        {
            // Without an answer from the API it isn't known who this is, so the message stays as it is.
        }
        catch (ProxyProblemException e)
        {
            await Notify(message.Author.Id, e.Message);
        }
        catch (Exception e)
        {
            Log.Problem("Could not proxy a message", e);
        }
    }

    private async Task Handle(Message message)
    {
        if (message.GuildId is not { } guildId || message.Guild is not { } guild) return;
        if (message.Author.IsBot || message.WebhookId != null) return;
        if (message.Type is not (MessageType.Default or MessageType.Reply)) return;
        if (message.Id == message.ChannelId) return; // The first post of a forum thread can't be replaced.

        var content = message.Content ?? "";
        bool hasFiles = message.Attachments.Count > 0;
        if (ProxyTags.IsEscaped(content) || (content.Length == 0 && !hasFiles)) return;

        var user = message.Author.Id;
        var server = DataStore.ServerFor(user, guildId);
        if (await links.GetUser(server, user) is not { } link || link.ProxyMode == ProxyModes.Off) return;
        if (await links.GetAlters(server, user) is not { } alters) return;
        if (ProxyTags.Pick(link.ProxyMode, content, hasFiles, alters, link.Fronting, LastOf(server, user, link)) is not { } match) return;

        if (message.Stickers.Count > 0 || message.Poll != null || message.MessageSnapshots is { Count: > 0 } || message.Flags.HasFlag(MessageFlags.IsVoiceMessage))
        {
            if (match.ByTag) throw new ProxyProblemException("Stickers, polls, forwarded and voice messages can't be proxied, so I left your message as it was.");
            return;
        }
        // Before it is sent, as the next message may be here already.
        Remember(server, user, match.Alter.Id);

        RestMessage sent;
        using (await _order.Enter(message.ChannelId))
        {
            var channel = await ParentChannel(guild, message.ChannelId);
            guild.Users.TryGetValue(client.Id, out var me);
            var missing = me == null ? Needed : Needed & ~PermissionsIn(guild, me, channel);
            if (missing != 0)
                throw new ProxyProblemException(Missing(message.ChannelId, guildId, missing, inServer: me == null ? Needed : Needed & ~me.GetPermissions(guild)));

            sent = await Send(new(guild, message.ChannelId, user, PermissionsIn(guild, message.Author, channel), match.Alter, link.WebhookName(match.Alter), match.Text)
            {
                Attachments = message.Attachments,
                Flags = message.Flags & (MessageFlags.SuppressEmbeds | MessageFlags.SuppressNotifications),
                ReplyLine = ReplyLine(message, guildId),
                ReplyMention = message.ReferencedMessage is { WebhookId: null, Author: { } answered } && message.MentionedUsers.Any(u => u.Id == answered.Id) ? answered.Id : null,
            });

            try
            {
                await client.Rest.DeleteMessageAsync(message.ChannelId, message.Id);
            }
            catch (RestException e) when (e.StatusCode == HttpStatusCode.NotFound)
            {
            }
            catch (Exception e)
            {
                Log.Problem("Could not delete the original of a proxied message", e);
                await client.Rest.DeleteMessageAsync(sent.ChannelId, sent.Id);
                throw new ProxyProblemException("I couldn't remove your original message, so I took back the proxied one.");
            }
        }
        await Record(server, sent.Id, message.ChannelId, guildId, user, match.Alter.Id);
    }

    /// <summary>
    /// Sends a message through the webhook of its channel. Throws if it wasn't sent.
    /// </summary>
    public async Task<RestMessage> Send(OutgoingMessage message)
    {
        if (message.Text.Length > DiscordText.MaxContent)
            throw new ProxyProblemException($"Proxied messages can have at most {DiscordText.MaxContent} characters, so I left yours as it was.");

        var channel = await ParentChannel(message.Guild, message.ChannelId);
        bool transfer = message.Attachments.Count > 0;
        if (transfer) await _transfers.WaitAsync();
        try
        {
            var copies = await Download(message.Attachments, FileLimit(message.Guild));
            for (bool retried = false; ; retried = true)
            {
                var webhook = await _webhooks.Get(channel);
                try
                {
                    return await webhook.ExecuteAsync(Build(message, copies), wait: true, threadId: message.ChannelId == channel ? null : message.ChannelId)
                        ?? throw new InvalidOperationException("Discord didn't confirm the message");
                }
                catch (RestException e) when (!retried && e.StatusCode == HttpStatusCode.NotFound)
                {
                    _webhooks.Forget(channel); // Somebody deleted it.
                }
            }
        }
        catch (RestException e) when (e.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.BadRequest or HttpStatusCode.RequestEntityTooLarge)
        {
            Log.Problem("Discord refused a proxied message", e);
            throw new ProxyProblemException(e.Error?.Code switch
            {
                30007 => "This channel has as many webhooks as Discord allows, so I can't proxy there.",
                40005 => "Your files are too large for me to send, so I left your message as it was.",
                50013 => "I don't have the permission Manage Webhooks in that channel, so I can't proxy there.",
                _ => "Discord didn't accept the proxied message, so I left yours as it was.",
            });
        }
        finally
        {
            if (transfer) _transfers.Release();
        }
    }

    private static WebhookMessageProperties Build(OutgoingMessage message, IReadOnlyList<FileCopy> copies)
    {
        var content = message.Text;
        IEnumerable<EmbedProperties>? embeds = null;
        if (message.ReplyLine is { } line)
        {
            if (line.Length + 1 + content.Length <= DiscordText.MaxContent) content = line + "\n" + content;
            else embeds = [new EmbedProperties() { Description = line }];
        }

        var flags = message.Flags;
        if (!message.AuthorPermissions.HasFlag(Permissions.EmbedLinks)) flags |= MessageFlags.SuppressEmbeds;

        return new()
        {
            Username = message.Name,
            AvatarUrl = DiscordText.ImageUrl(message.Alter.Avatar),
            Content = content,
            Embeds = embeds,
            Flags = flags == 0 ? null : flags,
            AllowedMentions = Mentions(message),
            Attachments = copies.Count == 0 ? null : copies.Select(c => c.ToProperties()),
        };
    }

    /// <summary>
    /// Webhooks may mention everyone, so this allows only what the author could have done.
    /// </summary>
    private static AllowedMentionsProperties Mentions(OutgoingMessage message)
    {
        static IEnumerable<ulong> Ids(Regex regex, string text) => regex.Matches(text).Select(m => ulong.TryParse(m.Groups[1].Value, out var id) ? id : 0);

        bool everyone = message.AuthorPermissions.HasFlag(Permissions.MentionEveryone);
        var users = Ids(UserMention(), message.Text);
        if (message.ReplyMention is { } answered) users = users.Prepend(answered);
        var roles = Ids(RoleMention(), message.Text).Where(id => message.Guild.Roles.TryGetValue(id, out var role) && (everyone || role.Mentionable));
        return new()
        {
            Everyone = everyone,
            AllowedUsers = [.. users.Distinct().Take(100)],
            AllowedRoles = [.. roles.Distinct().Take(100)],
        };
    }

    private static string? ReplyLine(Message message, ulong guildId)
    {
        if (message.Type != MessageType.Reply || message.MessageReference is not { } reference) return null;
        var link = $"-# ↩ [Reply to](https://discord.com/channels/{guildId}/{reference.ChannelId}/{reference.MessageId})";
        return message.ReferencedMessage switch
        {
            null => link + " a message",
            { WebhookId: null, Author: { } author } => $"{link} <@{author.Id}>",
            { } proxied => $"{link} {DiscordText.Escape(DiscordText.Truncate(proxied.Author.Username, DiscordText.MaxUsername))}",
        };
    }

    /// <summary>
    /// Downloads files to send them again, if they are small enough.
    /// </summary>
    public async Task<IReadOnlyList<FileCopy>> Download(IReadOnlyList<Attachment> attachments, long limit)
    {
        if (attachments.Any(a => a.Size > limit) || attachments.Sum(a => (long)a.Size) > MaxTotalFiles)
            throw new ProxyProblemException($"I can only send files of up to {limit / MiB} MB here, so I left your message as it was.");

        var copies = new List<FileCopy>();
        foreach (var attachment in attachments)
        {
            try
            {
                using var reply = await files.GetAsync(attachment.Url, HttpCompletionOption.ResponseHeadersRead);
                reply.EnsureSuccessStatusCode();
                await reply.Content.LoadIntoBufferAsync(limit);
                copies.Add(new(attachment.FileName, attachment.Description, await reply.Content.ReadAsByteArrayAsync()));
            }
            catch (Exception e) when (e is HttpRequestException or TaskCanceledException)
            {
                throw new ProxyProblemException("I couldn't copy the files of your message, so I left it as it was.");
            }
        }
        return copies;
    }

    /// <summary>
    /// The avatar of an alter, to send along with a card, so that it doesn't depend on Discord fetching it. Null if there is none, or if Discord has to fetch it after all.
    /// </summary>
    public async Task<FileCopy?> DownloadAvatar(AlterCard alter)
    {
        // Only from the CDN: people can enter any address, and the bot must not open those from where it runs.
        if (DiscordText.ImageUrl(alter.Avatar) is not { } url || !url.StartsWith(GlobalConsts.OfficialCdn + "/", StringComparison.Ordinal)) return null;
        try
        {
            using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(10));
            using var reply = await files.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, limit.Token);
            reply.EnsureSuccessStatusCode();
            var ending = reply.Content.Headers.ContentType?.MediaType switch
            {
                "image/png" => "png",
                "image/gif" => "gif",
                "image/jpeg" => "jpg",
                "image/webp" => "webp",
                var other => throw new HttpRequestException($"It isn't an image, but {other}"),
            };
            await reply.Content.LoadIntoBufferAsync(MaxAvatar, limit.Token);
            return new("alter-avatar." + ending, null, await reply.Content.ReadAsByteArrayAsync(limit.Token));
        }
        catch (Exception e) when (e is HttpRequestException or OperationCanceledException)
        {
            Log.Problem("Could not get an avatar from the CDN", e);
            return null;
        }
    }

    private static string LastKey(string server, ulong user) => $"{user} {server}";

    /// <summary>
    /// The ID of the alter that someone was proxied as last. What the bot saw itself counts before what the server says, as that is up to a minute old.
    /// </summary>
    public string? LastOf(string server, ulong user, LinkedUser link) => _last.TryGetValue(LastKey(server, user), out var id) ? id : link.Last;

    /// <summary>
    /// Remembers who someone is proxied as. The server keeps it for longer, see <see cref="Record"/>.
    /// </summary>
    public void Remember(string server, ulong user, string alter) => _last[LastKey(server, user)] = alter;

    private static long FileLimit(Guild guild) => guild.PremiumTier switch
    {
        >= 3 => 100 * MiB,
        2 => 50 * MiB,
        _ => 10 * MiB,
    };

    /// <summary>
    /// Tells the API who sent a message, so that people can ask. Tries a few times: the message is already there.
    /// </summary>
    public async Task Record(string server, ulong messageId, ulong channelId, ulong? guildId, ulong user, string alter)
    {
        _sentThrough[messageId] = server;
        _sentOrder.Enqueue(messageId);
        while (_sentOrder.Count > 5000 && _sentOrder.TryDequeue(out var old)) _sentThrough.TryRemove(old, out _);

        for (int attempt = 0; ; attempt++)
        {
            try
            {
                await api.SaveMessage(server, messageId, channelId, guildId, user, alter);
                return;
            }
            catch (ApiException e) when (e.Problem == ApiProblem.Unreachable && attempt < 3)
            {
                await Task.Delay(TimeSpan.FromSeconds(2 << (2 * attempt)));
            }
            catch (ApiException e)
            {
                Log.Problem("Could not save who sent a proxied message", e);
                return;
            }
        }
    }

    /// <summary>
    /// Finds who sent a message, and on which server that is known. Null if it isn't a proxied message.
    /// </summary>
    public async Task<(string Server, ProxiedMessage Message)?> Find(ulong messageId, ulong askedBy, ulong? guildId)
    {
        // It was saved on the server of its author, which may be another one than that of whoever asks.
        IEnumerable<string> servers = _sentThrough.TryGetValue(messageId, out var known)
            ? [known]
            : api.Tokens.KnownServers().Prepend(DataStore.ServerFor(askedBy, guildId)).Where(s => api.Tokens.TokenFor(s) != null).Distinct();

        ApiException? problem = null;
        foreach (var server in servers)
        {
            try
            {
                return (server, await api.GetMessage(server, messageId));
            }
            catch (ApiException e)
            {
                if (e.Problem != ApiProblem.NotFound) problem ??= e;
            }
        }
        return problem == null ? null : throw problem;
    }

    /// <summary>
    /// The channel that has the webhooks: that of the message, or the one that its thread is in.
    /// </summary>
    public async Task<ulong> ParentChannel(Guild guild, ulong channelId)
    {
        if (guild.ActiveThreads.TryGetValue(channelId, out var thread)) return thread.ParentId ?? channelId;
        if (guild.Channels.ContainsKey(channelId)) return channelId;
        return await client.Rest.GetChannelAsync(channelId) is GuildThread { ParentId: { } parent } ? parent : channelId;
    }

    /// <summary>
    /// Says what the bot may not do in a channel, and how to change that. What it may not do in the whole server is given by adding the bot again. Otherwise, the channel or its category refuses it.
    /// </summary>
    private string Missing(ulong channel, ulong guild, Permissions missing, Permissions inServer)
    {
        string[] names = [.. from p in NeededNames where missing.HasFlag(p.Key) select p.Value];
        var list = names.Length == 1 ? names[0] : string.Join(", ", names[..^1]) + " and " + names[^1];
        var problem = $"I can't proxy in <#{channel}>, as I don't have {list} there. ";
        return problem + (inServer != 0
            ? $"Somebody who manages the server can [give me what I need](<{InviteUrl(guild)}>)."
            : "My role has what it takes in this server, but that channel or its category refuses it. Somebody who manages it can allow it for my role under Edit Channel → Permissions.");
    }

    /// <summary>Adds the bot with all that it needs, also where it is already.</summary>
    private string InviteUrl(ulong guild) =>
        $"https://discord.com/oauth2/authorize?client_id={client.Id}&scope=bot+applications.commands&permissions={(ulong)Needed}&guild_id={guild}&disable_guild_select=true";

    private static Permissions PermissionsIn(Guild guild, User user, ulong channelId) =>
        user is GuildUser member && guild.Channels.TryGetValue(channelId, out var channel) ? member.GetChannelPermissions(guild, channel) : 0;

    /// <summary>
    /// Tells someone privately why their message wasn't proxied, at most once a minute.
    /// </summary>
    private async Task Notify(ulong user, string text)
    {
        var now = DateTimeOffset.UtcNow;
        if (_noticed.TryGetValue(user, out var last) && now - last < TimeSpan.FromMinutes(1)) return;
        if (_noticed.Count > 1000) _noticed.Clear();
        _noticed[user] = now;
        try
        {
            var channel = await client.Rest.GetDMChannelAsync(user);
            await channel.SendMessageAsync(new MessageProperties() { Content = text });
        }
        catch (Exception e)
        {
            Log.Problem("Could not send a notice", e); // Many people don't accept DMs.
        }
    }
}
