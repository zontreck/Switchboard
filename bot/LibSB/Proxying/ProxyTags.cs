using System.Text.RegularExpressions;
using LibSwitchboard.Packets;

namespace LibSwitchboard.Proxying;

/// <summary>
/// Who a message is from, and what is left of it without the tags.
/// </summary>
public record ProxyMatch(AlterCard Alter, string Text, bool ByTag);

public static partial class ProxyTags
{
    private const string Placeholder = "text";

    [GeneratedRegex(@"\btext\b", RegexOptions.CultureInvariant)]
    private static partial Regex PlaceholderWord();

    /// <summary>
    /// Splits a tag into what comes before and after the message. "A:text" is ("A:", ""), and so is "A:".
    /// </summary>
    public static (string Prefix, string Suffix) Split(string tag)
    {
        // The word by itself is meant rather than the end of "context:", but "Atext" is allowed too.
        var word = PlaceholderWord().Match(tag);
        int at = word.Success ? word.Index : tag.LastIndexOf(Placeholder, StringComparison.Ordinal);
        return at < 0 ? (tag, "") : (tag[..at], tag[(at + Placeholder.Length)..]);
    }

    /// <summary>
    /// The alter whose tags are around this message. The longest tags win, and then the first alter.
    /// </summary>
    public static ProxyMatch? Match(string content, IEnumerable<AlterCard> alters)
    {
        ProxyMatch? best = null;
        int bestLength = 0;
        foreach (var alter in alters)
        {
            foreach (var tag in alter.Proxies ?? [])
            {
                if (string.IsNullOrWhiteSpace(tag)) continue;
                var (prefix, suffix) = Split(tag);
                int length = prefix.Length + suffix.Length;
                // A tag of only the placeholder would match everything.
                if (string.IsNullOrWhiteSpace(prefix + suffix) || length <= bestLength) continue;

                string text;
                if (content.Length >= length && content.StartsWith(prefix, StringComparison.Ordinal) && content.EndsWith(suffix, StringComparison.Ordinal))
                    text = content[prefix.Length..^suffix.Length].Trim();
                else if (content == (prefix + suffix).Trim()) // Only an image: Discord removed the spaces.
                    text = "";
                else continue;

                best = new(alter, text, true);
                bestLength = length;
            }
        }
        return best;
    }

    /// <summary>
    /// Decides who a message is from, or null to leave it alone. Proxy tags come first in every mode, also those of alters who aren't fronting.
    /// </summary>
    /// <param name="last">The ID of the alter who was proxied last, for the sticky mode. While there is none, that goes by who is fronting.</param>
    public static ProxyMatch? Pick(string mode, string content, bool hasAttachments, IReadOnlyCollection<AlterCard> alters, IReadOnlyList<AlterCard>? fronting, string? last = null)
    {
        if (mode is not (ProxyModes.Tags or ProxyModes.Front or ProxyModes.Sticky) || IsEscaped(content)) return null;
        var match = Match(content, alters);
        if (match == null && mode == ProxyModes.Sticky && last != null && alters.FirstOrDefault(a => a.Id == last) is { } stuck)
            match = new(stuck, content, false);
        if (match == null && mode is (ProxyModes.Front or ProxyModes.Sticky) && fronting is { Count: > 0 })
            match = new(fronting[0], content, false);
        return match is null || (match.Text.Length == 0 && !hasAttachments) ? null : match;
    }

    /// <summary>
    /// A backslash at the start keeps a message from being proxied.
    /// </summary>
    public static bool IsEscaped(string content) => content.StartsWith('\\');
}
