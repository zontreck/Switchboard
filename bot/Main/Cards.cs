using LibSwitchboard.Packets;
using LibSwitchboard.Proxying;
using NetCord;
using NetCord.Rest;

namespace switchboard;

/// <summary>
/// Shows alters as embeds.
/// </summary>
static class Cards
{
    /// <summary>The most embeds in one message.</summary>
    public const int MaxCards = 10;
    /// <summary>The most characters that all embeds of a message may have together.</summary>
    private const int MaxTotal = 6000;

    /// <summary>
    /// A profile: name, pronouns, color, pictures and description.
    /// </summary>
    /// <param name="alter">Whose profile it is.</param>
    /// <param name="sender">The Discord account to name on the card.</param>
    /// <param name="cards">How many cards the message has.</param>
    public static EmbedProperties Profile(AlterCard alter, string? sender = null, int cards = 1)
    {
        var name = DiscordText.Truncate(alter.Name, 200);
        var pronouns = DiscordText.Truncate(alter.Pronouns?.Trim(), 100);

        List<EmbedFieldProperties> fields = [];
        if (pronouns.Length > 0) fields.Add(new() { Name = "Pronouns", Value = DiscordText.Escape(pronouns), Inline = true });
        if (alter.Start is > 0) fields.Add(new() { Name = "Fronting since", Value = $"<t:{alter.Start}:R>", Inline = true });
        if (sender != null) fields.Add(new() { Name = "Discord account", Value = $"<@{sender}>", Inline = true });

        int used = name.Length * 2 + fields.Sum(f => f.Name!.Length + f.Value!.Length) + 10;
        var bio = DiscordText.Bio(alter.Bio, Math.Min(4096, MaxTotal / cards - used));
        return new()
        {
            Title = string.IsNullOrWhiteSpace(name) ? "Unnamed" : DiscordText.Escape(name),
            Description = bio.Length > 0 ? bio : null,
            Color = Color(alter),
            Thumbnail = DiscordText.ImageUrl(alter.Avatar) is { } avatar ? new(avatar) : null,
            Image = DiscordText.ImageUrl(alter.Banner) is { } banner ? new(banner) : null,
            Fields = fields,
        };
    }

    /// <summary>
    /// A message as an alter, for places without webhooks.
    /// </summary>
    public static EmbedProperties Message(AlterCard alter, string text, string? image) => new()
    {
        Author = new()
        {
            Name = DiscordText.Truncate(string.IsNullOrWhiteSpace(alter.DisplayName) ? "Unnamed" : alter.DisplayName, 256),
            IconUrl = DiscordText.ImageUrl(alter.Avatar),
        },
        Description = text,
        Color = Color(alter),
        Image = image != null ? new(image) : null,
    };

    private static Color Color(AlterCard alter) => DiscordText.Rgb(alter.Color) is { } rgb ? new(rgb) : default;
}
