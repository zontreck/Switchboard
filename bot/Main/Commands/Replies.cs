using LibSwitchboard.Api;
using NetCord;
using NetCord.Rest;
using switchboard.Proxying;

namespace switchboard.Commands;

/// <summary>
/// An answer that only the person who used the command sees.
/// </summary>
record Reply(string? Text)
{
    public IEnumerable<EmbedProperties>? Embeds { get; init; }
    public IEnumerable<IMessageComponentProperties>? Components { get; init; }

    public static implicit operator Reply(string text) => new(text);
}

static class Replies
{
    /// <summary>
    /// Answers privately with what the work returns. Discord wants an answer within three seconds, so it gets a placeholder first.
    /// </summary>
    public static async Task Private(Interaction interaction, Func<Task<Reply>> work)
    {
        await interaction.SendResponseAsync(InteractionCallback.DeferredMessage(MessageFlags.Ephemeral));
        var reply = await Try(work);
        await interaction.ModifyResponseAsync(m =>
        {
            m.Content = reply.Text;
            m.Embeds = reply.Embeds;
            m.Components = reply.Components;
            m.AllowedMentions = AllowedMentionsProperties.None;
        });
    }

    private static async Task<Reply> Try(Func<Task<Reply>> work)
    {
        try
        {
            return await work();
        }
        catch (Exception e)
        {
            return Explain(e);
        }
    }

    /// <summary>
    /// What to tell someone about a problem. It never has details that aren't meant for them.
    /// </summary>
    public static string Explain(Exception problem)
    {
        switch (problem)
        {
            case ProxyProblemException:
                return problem.Message;
            case ApiException { Problem: ApiProblem.NotSetUp }:
                return "This bot isn't set up for the Switchboard server that you chose. Use `/server user clear` to go back to the default one, or ask whoever runs the bot to add a token for it.";
            case ApiException { Problem: ApiProblem.NotFound }:
                return NotLinked;
            case ApiException { Problem: ApiProblem.Unreachable }:
                return "Switchboard can't be reached at the moment. Please try again later.";
            case ApiException { Problem: ApiProblem.Unauthorized }:
                Log.Problem("The Switchboard server refused the bot's token", problem);
                return "The Switchboard server doesn't accept this bot at the moment. Please tell whoever runs the bot.";
            default:
                Log.Problem("A command failed", problem);
                return "Something went wrong. Please try again later.";
        }
    }

    public const string NotLinked = "Your Discord account isn't linked to Switchboard. Use `/link` to do that.";
}
