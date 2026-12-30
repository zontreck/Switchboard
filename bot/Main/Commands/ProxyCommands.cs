using System.Collections.Concurrent;
using LibSwitchboard.Api;
using LibSwitchboard.Packets;
using LibSwitchboard.Proxying;
using NetCord;
using NetCord.Rest;
using NetCord.Services.ApplicationCommands;
using switchboard.Proxying;

namespace switchboard.Commands;

/// <summary>
/// Suggests the alters of whoever is typing.
/// </summary>
public class AlterAutocomplete : IAutocompleteProvider<AutocompleteInteractionContext>
{
    public async ValueTask<IEnumerable<ApplicationCommandOptionChoiceProperties>?> GetChoicesAsync(ApplicationCommandInteractionDataOption option, AutocompleteInteractionContext context)
    {
        try
        {
            var user = context.User.Id;
            var alters = await BotServices.Current.Links.GetAlters(DataStore.ServerFor(user, context.Interaction.GuildId), user)
                .WaitAsync(TimeSpan.FromSeconds(2));
            var typed = option.Value?.Trim() ?? "";
            return (alters ?? [])
                .Where(a => a.Name.Contains(typed, StringComparison.CurrentCultureIgnoreCase) || a.DisplayName.Contains(typed, StringComparison.CurrentCultureIgnoreCase))
                .OrderByDescending(a => a.Name.StartsWith(typed, StringComparison.CurrentCultureIgnoreCase))
                .Where(a => !string.IsNullOrWhiteSpace(a.Name))
                .Take(25)
                .Select(a => new ApplicationCommandOptionChoiceProperties(DiscordText.Truncate(a.Name, 100), a.Id));
        }
        catch (Exception e) when (e is ApiException or TimeoutException)
        {
            return [];
        }
    }
}

public class ProxyCommandModule : ApplicationCommandModule<ApplicationCommandContext>
{
    private const string WhoSends = "Who sends it. Otherwise it goes by proxy tags, and then by who fronts or, if sticky, was last";

    [SlashCommand("proxy", "Send a message as an alter",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task Proxy(
        [SlashCommandParameter(Description = "What to send", MaxLength = DiscordText.MaxContent)] string message,
        [SlashCommandParameter(Description = WhoSends, AutocompleteProviderType = typeof(AlterAutocomplete))] string? alter = null,
        [SlashCommandParameter(Description = "A file to send with it")] Attachment? attachment = null)
        => SendAs(message, alter, attachment);

    [SlashCommand("p", "Send a message as an alter. The same as /proxy",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task P(
        [SlashCommandParameter(Description = "What to send", MaxLength = DiscordText.MaxContent)] string message,
        [SlashCommandParameter(Description = WhoSends, AutocompleteProviderType = typeof(AlterAutocomplete))] string? alter = null,
        [SlashCommandParameter(Description = "A file to send with it")] Attachment? attachment = null)
        => SendAs(message, alter, attachment);

    private async Task SendAs(string message, string? alter, Attachment? attachment)
    {
        var interaction = Context.Interaction;
        var permissions = (Context.User as GuildInteractionUser)?.Permissions;
        if (permissions is { } mine)
        {
            // Commands can be used in channels where the person may not write.
            var write = Context.Channel is GuildThread ? Permissions.SendMessagesInThreads : Permissions.SendMessages;
            if (!mine.HasFlag(write) || (attachment != null && !mine.HasFlag(Permissions.AttachFiles)))
            {
                await interaction.SendResponseAsync(InteractionCallback.Message(new InteractionMessageProperties()
                {
                    Content = "You don't have the permission to send that in this channel.",
                    Flags = MessageFlags.Ephemeral
                }));
                return;
            }
        }

        if (Context.Guild is { } guild && permissions is { } author && interaction.AppPermissions.HasFlag(Permissions.ManageWebhooks))
        {
            await Replies.Private(interaction, async () =>
            {
                var (server, link, match) = await Choose(message, alter, attachment != null);
                var sent = await BotServices.Current.Proxy.Send(new(guild, Context.Channel.Id, Context.User.Id, author, match.Alter, link.WebhookName(match.Alter), match.Text)
                {
                    Attachments = attachment != null ? [attachment] : []
                });
                _ = BotServices.Current.Proxy.Record(server, sent.Id, Context.Channel.Id, guild.Id, Context.User.Id, match.Alter.Id);
                return $"Sent as {DiscordText.Escape(match.Alter.DisplayName)}.";
            });
            return;
        }

        // Bots have no webhooks in DMs, nor where only the person installed the app. The answer to the command is the message there.
        await interaction.SendResponseAsync(InteractionCallback.DeferredMessage());
        try
        {
            var (server, link, match) = await Choose(message, alter, attachment != null);
            FileCopy? file = null;
            string? image = null;
            if (attachment != null)
            {
                file = (await BotServices.Current.Proxy.Download([attachment], interaction.AttachmentSizeLimit))[0];
                if (attachment.ContentType is "image/png" or "image/jpeg" or "image/gif" or "image/webp" && !file.Name.StartsWith("SPOILER_"))
                {
                    // A name without characters that Discord would change, as the embed has to refer to it.
                    file = file with { Name = "image." + attachment.ContentType["image/".Length..] };
                    image = "attachment://" + file.Name;
                }
            }

            var avatar = await BotServices.Current.Proxy.DownloadAvatar(match.Alter);
            // Sent along, or else Discord has to fetch it.
            var avatarUrl = avatar != null ? "attachment://" + avatar.Name : DiscordText.ImageUrl(match.Alter.Avatar);
            FileCopy[] copies = [.. new[] { avatar, file }.OfType<FileCopy>()];

            var sent = await interaction.ModifyResponseAsync(m =>
            {
                m.Embeds = [Cards.Message(match.Alter, link.CardName(match.Alter), match.Text, avatarUrl, image)];
                m.Attachments = copies.Length > 0 ? copies.Select(c => c.ToProperties()) : null;
                m.AllowedMentions = AllowedMentionsProperties.None;
            });
            SentAnswers.Add(sent.Id, interaction);
            await BotServices.Current.Proxy.Record(server, sent.Id, sent.ChannelId, interaction.GuildId, Context.User.Id, match.Alter.Id);
        }
        catch (Exception e)
        {
            await interaction.DeleteResponseAsync();
            await interaction.SendFollowupMessageAsync(new InteractionMessageProperties()
            {
                Content = Replies.Explain(e),
                Flags = MessageFlags.Ephemeral
            });
        }
    }

    private async Task<(string Server, LinkedUser Link, ProxyMatch Match)> Choose(string message, string? wanted, bool hasFile)
    {
        var user = Context.User.Id;
        var server = DataStore.ServerFor(user, Context.Interaction.GuildId);
        var links = BotServices.Current.Links;
        var proxy = BotServices.Current.Proxy;
        if (await links.GetAlters(server, user) is not { } alters || await links.GetUser(server, user) is not { } link)
            throw new ProxyProblemException(Replies.NotLinked);

        if (!string.IsNullOrWhiteSpace(wanted))
        {
            wanted = wanted.Trim();
            var chosen = alters.FirstOrDefault(a => a.Id == wanted)
                ?? alters.FirstOrDefault(a => a.Name.Equals(wanted, StringComparison.CurrentCultureIgnoreCase))
                ?? throw new ProxyProblemException("You have no alter with that name.");
            proxy.Remember(server, user, chosen.Id);
            return (server, link, new(chosen, message, false));
        }
        // The command proxies in every mode, also when messages aren't.
        var mode = link.ProxyMode == ProxyModes.Sticky ? ProxyModes.Sticky : ProxyModes.Front;
        var match = ProxyTags.Pick(mode, message, hasFile, alters, link.Fronting, proxy.LastOf(server, user, link))
            ?? throw new ProxyProblemException("Nobody is fronting, and the message has no proxy tags. Choose an alter with the `alter` option.");
        proxy.Remember(server, user, match.Alter.Id);
        return (server, link, match);
    }
}

/// <summary>
/// Answers to /proxy. Bots can't delete messages in DMs, except for these, during the 15 minutes that an interaction lasts.
/// </summary>
static class SentAnswers
{
    private static readonly TimeSpan Lifetime = TimeSpan.FromMinutes(14);
    private static readonly ConcurrentDictionary<ulong, (Interaction Interaction, DateTimeOffset Expires)> Answers = new();

    public static void Add(ulong messageId, Interaction interaction)
    {
        var now = DateTimeOffset.UtcNow;
        foreach (var (id, answer) in Answers)
            if (answer.Expires < now) Answers.TryRemove(id, out _);
        Answers[messageId] = (interaction, now + Lifetime);
    }

    /// <summary>
    /// Deletes an answer. Returns false if it's too old.
    /// </summary>
    public static async Task<bool> Delete(ulong messageId)
    {
        if (!Answers.TryRemove(messageId, out var answer) || answer.Expires < DateTimeOffset.UtcNow) return false;
        await answer.Interaction.DeleteResponseAsync();
        return true;
    }
}
