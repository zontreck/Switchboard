using System.Text.RegularExpressions;

namespace LibSwitchboard.Proxying;

/// <summary>
/// Fits text to what Discord accepts.
/// </summary>
public static partial class DiscordText
{
    public const int MaxUsername = 80;
    public const int MaxContent = 2000;
    public const int MaxConnectionName = 100;

    [GeneratedRegex("discord|clyde|^everyone$|^here$", RegexOptions.IgnoreCase | RegexOptions.CultureInvariant)]
    private static partial Regex ForbiddenNames();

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
    public static string WebhookName(string? name)
    {
        var cleaned = new string([.. (name ?? "").Where(c => !char.IsControl(c))]).Trim();
        if (cleaned.Length == 0) return "Unnamed";
        cleaned = ForbiddenNames().Replace(cleaned, m => m.Value[..1] + "\u200A" + m.Value[1..]);
        return Truncate(cleaned, MaxUsername);
    }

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
