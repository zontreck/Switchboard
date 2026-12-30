using System.Text.RegularExpressions;

namespace LibSwitchboard.Proxying;

/// <summary>
/// Fits text to what Discord accepts.
/// </summary>
public static partial class DiscordText
{
    public const int MaxUsername = 80;
    public const int MaxContent = 2000;
    /// <summary>The longest system tag, as on the server.</summary>
    public const int MaxTag = 60;
    public const int MaxConnectionName = 100;

    [GeneratedRegex("discord|clyde|^everyone$|^here$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex ForbiddenNames();

    [GeneratedRegex(@"<a?:\w+:\d+>")]
    private static partial Regex ServerEmoji();

    [GeneratedRegex(@"!\[([^\]\n]*)\]\([^)\n]*\)")]
    private static partial Regex MarkdownImages();

    [GeneratedRegex(@"^(?:https://(?:(?:ptb|canary)\.)?discord(?:app)?\.com/channels/(?:@me|\d{1,20})/\d{1,20}/)?(\d{15,20})/?$")]
    private static partial Regex MessageLink();

    /// <summary>
    /// Shortens text without cutting a character in half.
    /// </summary>
    public static string Truncate(string? text, int max)
    {
        text ??= "";
        if (text.Length <= max) return text;
        if (max <= 1) return max == 1 ? "…" : "";
        int end = max - 1;
        if (char.IsHighSurrogate(text[end - 1])) end--;
        return text[..end].TrimEnd() + "…";
    }

    /// <summary>
    /// A name that a webhook may use. Discord refuses some words; a hair space in them is all but invisible.
    /// </summary>
    public static string WebhookName(string? name, string? pronouns = null, string? tag = null) =>
        FullName(name, pronouns, tag, MaxUsername, text => ForbiddenNames().Replace(text, m => m.Value[..1] + "\u200A" + m.Value[1..]));

    /// <summary>
    /// "Tara (She/they) tag". If that is too long, the pronouns go first, and then the end of the name, so that the tag is always there.
    /// </summary>
    /// <param name="name">Who it is.</param>
    /// <param name="pronouns">Null or empty for none.</param>
    /// <param name="tag">The same.</param>
    /// <param name="max">How long it may be.</param>
    /// <param name="change">What else to do with the text, which can make it longer.</param>
    public static string FullName(string? name, string? pronouns, string? tag, int max, Func<string, string>? change = null)
    {
        static string Clean(string? text) => new string([.. (text ?? "").Where(c => !char.IsControl(c))]).Trim();
        change ??= text => text;

        var who = Clean(name) is { Length: > 0 } cleaned ? cleaned : "Unnamed";
        var end = Truncate(Clean(tag), MaxTag) is { Length: > 0 } text ? " " + text : "";
        if (Clean(pronouns) is { Length: > 0 } words && change($"{who} ({words}){end}") is var full && full.Length <= max) return full;
        if (change(who + end) is var shorter && shorter.Length <= max) return shorter;
        end = change(end);
        return Truncate(change(who), max - end.Length) + end;
    }

    /// <summary>
    /// Whether there are emojis of a Discord server in it, which can't be in names: they would show as text.
    /// </summary>
    public static bool HasServerEmoji(string text) => ServerEmoji().IsMatch(text);

    /// <summary>
    /// "Fronting: Ann, Bo" for the profile. Names that don't fit are counted.
    /// </summary>
    public static string FrontLine(IEnumerable<string> names, int max = MaxConnectionName)
    {
        var all = names.Select(n => new string([.. n.Where(c => !char.IsControl(c))]).Trim()).Where(n => n.Length > 0).ToList();
        if (all.Count == 0) return "Nobody is fronting";
        for (int shown = all.Count; shown > 0; shown--)
        {
            var line = "Fronting: " + string.Join(", ", all.Take(shown)) + (shown < all.Count ? $" +{all.Count - shown}" : "");
            if (line.Length <= max) return line;
        }
        var rest = all.Count > 1 ? $" +{all.Count - 1}" : "";
        return Truncate("Fronting: " + all[0], max - rest.Length) + rest;
    }

    /// <summary>
    /// A description for an embed. Discord doesn't show images inside text, so only their names stay.
    /// </summary>
    public static string Bio(string? bio, int max) =>
        Truncate(MarkdownImages().Replace(bio ?? "", "$1").Trim(), max);

    /// <summary>
    /// Keeps Discord from reading a name as formatting or a link.
    /// </summary>
    public static string Escape(string text) => Regex.Replace(text, @"([\\*_~`|>\[\]()#<@:\-])", @"\$1");

    /// <summary>
    /// The ID of a message from its link, or from the ID itself.
    /// </summary>
    public static bool TryParseMessage(string? input, out ulong id)
    {
        var match = MessageLink().Match(input?.Trim() ?? "");
        id = 0;
        return match.Success && ulong.TryParse(match.Groups[1].Value, out id);
    }

    /// <summary>
    /// RRGGBB of an AARRGGBB color.
    /// </summary>
    public static int? Rgb(string? argb) =>
        argb is { Length: 8 } && uint.TryParse(argb, System.Globalization.NumberStyles.HexNumber, null, out var value) ? (int)(value & 0xFFFFFF) : null;

    /// <summary>
    /// The address of an image if Discord can show it.
    /// </summary>
    public static string? ImageUrl(string? url) =>
        url is { Length: <= 2048 } && Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme == Uri.UriSchemeHttps ? uri.AbsoluteUri : null;
}
