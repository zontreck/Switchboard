
using LibSwitchboard.Api;
using LibSwitchboard.Packets;
using LibSwitchboard.Proxying;
using NetCord;
using NetCord.Rest;
using NetCord.Services.ApplicationCommands;
using NetCord.Services.ComponentInteractions;

namespace switchboard.Commands;

public enum ProxyModeChoice
{
    [SlashCommandChoice(Name = "off")] Off,
    [SlashCommandChoice(Name = "tags")] Tags,
    [SlashCommandChoice(Name = "front")] Front,
    [SlashCommandChoice(Name = "sticky")] Sticky,
}

public class LinkCommandModule : ApplicationCommandModule<ApplicationCommandContext>
{
    [SlashCommand("link", "Initiate the process of linking to Switchboard",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task Link() => Replies.Private(Context.Interaction, async () =>
    {
        var user = Context.User;
        var server = DataStore.ServerFor(user.Id, Context.Interaction.GuildId);
        var link = await BotServices.Current.Api.StartLink(server, user.Id, DiscordText.Truncate(user.Username, 64));

        // A modal would close when switching to the app, so the code is in a message and only the confirmation in a modal.
        return new Reply(
            $"Your code is `{link.Code}`. It works until <t:{link.Expires}:t>.\n\n" +
            "1. In the Switchboard App, enter this code to link Discord. The app then shows a confirmation code.\n" +
            "2. Come back here, select **Enter confirmation**, and type in that code.\n\n" +
            "Please NOTE: Do not share any Switchboard Codes with others, it will weaken the security of your account.")
        {
            Components = [new ActionRowProperties([new ButtonProperties("linkconfirm", "Enter confirmation", ButtonStyle.Primary)])]
        };
    });

    [SlashCommand("unlink", "Unlink your Discord account from Switchboard",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task Unlink() => Replies.Private(Context.Interaction, async () =>
    {
        var user = Context.User.Id;
        await BotServices.Current.Api.Unlink(DataStore.ServerFor(user, Context.Interaction.GuildId), user);
        BotServices.Current.Links.Invalidate(user);

        if (BotServices.Current.Connections is { } connections && connections.IsConnected(user))
        {
            try
            {
                await connections.Update(user); // Removes it, as the account isn't linked anymore.
            }
            catch (Exception e)
            {
                Log.Problem("Could not remove a linked connection yet", e); // It is tried again regularly.
            }
        }
        return "Your Discord account is no longer linked to Switchboard. The bot forgot which alters sent your proxied messages.";
    });

    [SlashCommand("proxymode", "Choose which of your messages are sent as an alter",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task ProxyMode(
        [SlashCommandParameter(Description = "off: none. tags: only with proxy tags. front: all, as who fronts. sticky: all, as who was last")] ProxyModeChoice mode)
        => Replies.Private(Context.Interaction, async () =>
    {
        var user = Context.User.Id;
        var (name, text) = mode switch
        {
            ProxyModeChoice.Tags => (ProxyModes.Tags, "Messages with the proxy tags of an alter are now sent as that alter."),
            ProxyModeChoice.Front => (ProxyModes.Front, "Your messages are now sent as the alter who came to the front last, unless they have the proxy tags of another one. Start a message with `\\` to send it as yourself."),
            ProxyModeChoice.Sticky => (ProxyModes.Sticky, "Your messages are now sent as the alter who was proxied last, whether or not they are fronting. Use the proxy tags of another one to switch to them. Start a message with `\\` to send it as yourself."),
            _ => (ProxyModes.Off, "Your messages are no longer proxied. `/proxy` still works."),
        };
        await BotServices.Current.Api.SetProxyMode(DataStore.ServerFor(user, Context.Interaction.GuildId), user, name);
        BotServices.Current.Links.Invalidate(user);
        return text;
    });

    [SlashCommand("systemtag", "Set the system tag, which goes after the names of your alters",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task SystemTag(
        [SlashCommandParameter(Description = "The new tag: words, emojis, or anything else", MaxLength = DiscordText.MaxTag)] string? tag = null,
        [SlashCommandParameter(Description = "Whether it is shown. A tag that is turned off is kept")] bool? shown = null)
        => Replies.Private(Context.Interaction, async () =>
    {
        tag = tag?.Trim();
        if (tag is { Length: > DiscordText.MaxTag }) return $"A system tag can have at most {DiscordText.MaxTag} characters, and most emojis count as two or more.";
        if (tag != null && DiscordText.HasServerEmoji(tag)) return "Discord doesn't show the emojis of servers in names. The usual emojis work.";
        var user = Context.User.Id;
        // Whoever sets a tag wants to see it.
        var now = await BotServices.Current.Api.ChangeNames(DataStore.ServerFor(user, Context.Interaction.GuildId), user, tag, shown ?? (string.IsNullOrEmpty(tag) ? null : true));
        BotServices.Current.Links.Invalidate(user);

        if (string.IsNullOrEmpty(now.Tag)) return "You have no system tag. Set one with the `tag` option, or in the Switchboard App.";
        var example = DiscordText.Escape(DiscordText.WebhookName("Name", now.ShowPronouns ? "pronouns" : null, now.Tag));
        return now.TagOn
            ? $"Your alters are shown like this: {example}"
            : $"Your system tag is {DiscordText.Escape(now.Tag)}, and it is turned off. Use the `shown` option to turn it on.";
    });

    [SlashCommand("connect", "Show who is fronting on your Discord profile",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task Connect() => Replies.Private(Context.Interaction, () => Task.FromResult(BotServices.Current.Web is { } web
        ? new Reply("Discord can show who is fronting as a connection on your profile, in servers where you have a role that is linked to this bot. Everybody who can see your profile there can see it.\n\n" +
            "1. Open the link below and allow it. It is only for you, and works for ten minutes.\n" +
            "2. In the server, open the menu at its name, choose **Linked Roles**, and get the role.\n\n" +
            "If the server has no such role, somebody who can manage roles there can make one: **Server Settings → Roles**, choose or create a role, then **Links → Add requirement**, and choose this bot.")
        {
            Components = [new ActionRowProperties([new LinkButtonProperties(web.LinkFor(Context.User.Id, DataStore.ServerFor(Context.User.Id, Context.Interaction.GuildId)), "Connect")])]
        }
        : NoConnections));

    [SlashCommand("disconnect", "Stop showing who is fronting on your Discord profile",
        IntegrationTypes = [ApplicationIntegrationType.GuildInstall, ApplicationIntegrationType.UserInstall],
        Contexts = [InteractionContextType.Guild, InteractionContextType.BotDMChannel, InteractionContextType.DMChannel])]
    public Task Disconnect() => Replies.Private(Context.Interaction, async () =>
    {
        if (BotServices.Current.Connections is not { } connections) return NoConnections;
        try
        {
            return await connections.Disconnect(Context.User.Id)
                ? "Your profile no longer shows who is fronting, and the bot forgot its access to it."
                : "Your profile isn't connected.";
        }
        catch (HttpRequestException)
        {
            return "Discord can't be reached at the moment, so your profile is still connected. Please try again later.";
        }
    });

    private const string NoConnections = "Whoever runs this bot hasn't set up profile connections.";
}

public class LinkButton : ComponentInteractionModule<ButtonInteractionContext>
{
    [ComponentInteraction("linkconfirm")]
    public Task EnterConfirmation() => Context.Interaction.SendResponseAsync(InteractionCallback.Modal(
        new ModalProperties("linkmodal", "Link Switchboard Account")
        {
            new LabelProperties("Confirmation Code", new TextInputProperties("linkconf", TextInputStyle.Short)
            {
                Required = true,
                MaxLength = 20,
                Placeholder = "0F0F0F"
            })
            {
                Description = "The Switchboard App shows it after you enter the bot's code there."
            }
        }));
}

public class LinkModal : ComponentInteractionModule<ModalInteractionContext>
{
    [ComponentInteraction("linkmodal")]
    public Task HandleModal() => Replies.Private(Context.Interaction, async () =>
    {
        var user = Context.User.Id;
        var confirmation = Context.Components.OfType<Label>()
            .Select(l => l.Component).OfType<TextInput>()
            .FirstOrDefault(t => t.CustomId == "linkconf")?.Value.Trim() ?? "";

        LinkedAccount account;
        try
        {
            account = await BotServices.Current.Api.FinishLink(DataStore.ServerFor(user, Context.Interaction.GuildId), user, confirmation);
        }
        catch (ApiException e) when (e.Problem is ApiProblem.Refused or ApiProblem.NotFound)
        {
            return "That confirmation isn't right, or it has expired. Check it in the Switchboard App and try again. After five wrong ones, or ten minutes, start over with `/link`.";
        }
        BotServices.Current.Links.Invalidate(user);
        return $"Success, your Discord account has been linked to the Switchboard account **{DiscordText.Escape(account.Username)}**.\n\n" +
            "Use `/proxymode` to choose which messages are proxied, `/systemtag` to add something to the names of all your alters, and `/connect` to show who is fronting on your profile.";
    });
}
