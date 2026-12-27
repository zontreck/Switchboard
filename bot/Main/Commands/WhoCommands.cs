using LibSwitchboard.Proxying;
using NetCord;
using NetCord.Rest;
using NetCord.Services.ApplicationCommands;

namespace switchboard.Commands;

public class WhoCommandModule : ApplicationCommandModule<ApplicationCommandContext>
{
    [SlashCommand("whois", "Show the profile of the alter who sent a proxied message",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task WhoIs([SlashCommandParameter(Description = "The link or ID of the message", MaxLength = 200)] string message)
        => Replies.Private(Context.Interaction, async () => DiscordText.TryParseMessage(message, out var id)
            ? await Profile(id, Context.User.Id, Context.Interaction.GuildId)
            : "That isn't the link or ID of a message.");

    [SlashCommand("front", "Show who is fronting",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task Front([SlashCommandParameter(Description = "Whose front to show. Otherwise your own")] User? user = null)
        => Replies.Private(Context.Interaction, async () =>
    {
        var whose = (user ?? Context.User).Id;
        if (await BotServices.Current.Links.GetUser(DataStore.ServerFor(whose, Context.Interaction.GuildId), whose) is not { } link)
            return whose == Context.User.Id ? Replies.NotLinked : $"<@{whose}> hasn't linked a Switchboard account.";

        var fronting = link.Fronting ?? [];
        if (fronting.Count == 0) return $"Nobody is fronting for <@{whose}>.";
        var shown = fronting.Take(Cards.MaxCards).ToList();
        return new Reply($"Fronting for <@{whose}>:" + (fronting.Count > shown.Count ? $" (the last {shown.Count} of {fronting.Count})" : ""))
        {
            Embeds = [.. shown.Select(a => Cards.Profile(a, cards: shown.Count))]
        };
    });

    internal static async Task<Reply> Profile(ulong messageId, ulong askedBy, ulong? guildId) =>
        await BotServices.Current.Proxy.Find(messageId, askedBy, guildId) is { } found
            ? new Reply((string?)null) { Embeds = [Cards.Profile(found.Message.Alter, found.Message.DiscordId)] }
            : "That isn't a proxied message, or it is older than 90 days.";
}

public class WhoMessageCommandModule : ApplicationCommandModule<MessageCommandContext>
{
    [MessageCommand("Who is this?",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task WhoIsThis() => Replies.Private(Context.Interaction, () => WhoCommandModule.Profile(Context.Target.Id, Context.User.Id, Context.Interaction.GuildId));

    [MessageCommand("Delete proxied message",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task DeleteProxied() => Replies.Private(Context.Interaction, async () =>
    {
        var target = Context.Target;
        if (await BotServices.Current.Proxy.Find(target.Id, Context.User.Id, Context.Interaction.GuildId) is not { } found)
            return "That isn't a proxied message, or it is older than 90 days.";
        if (found.Message.DiscordId != Context.User.Id.ToString())
            return "Only the person who sent it can delete it this way.";

        try
        {
            if (!await SentAnswers.Delete(target.Id)) await Context.Client.Rest.DeleteMessageAsync(target.ChannelId, target.Id);
        }
        catch (RestException e)
        {
            Log.Problem("Could not delete a proxied message", e);
            return Context.Interaction.GuildId == null
                ? "In DMs, Discord only lets me delete a message during the first 15 minutes."
                : "I don't have the permission to delete messages in that channel.";
        }
        await BotServices.Current.Api.DeleteMessage(found.Server, target.Id);
        return "Deleted.";
    });
}
