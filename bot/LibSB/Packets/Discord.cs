using LibSwitchboard.Proxying;
using Newtonsoft.Json;

namespace LibSwitchboard.Packets;

// What /discord sends and receives. See "Discord" in switchboardd/API.md.

/// <summary>
/// The envelope that every reply comes in.
/// </summary>
public record Envelope<T>(
    [property: JsonProperty("success")] bool Success,
    [property: JsonProperty("reason")] string? Reason,
    [property: JsonProperty("data")] T? Data);

/// <summary>
/// An alter as the bot shows it.
/// </summary>
public record AlterCard
{
    [JsonProperty("id")] public string Id { get; init; } = "";
    [JsonProperty("name")] public string Name { get; init; } = "";
    [JsonProperty("proxy_name")] public string? ProxyName { get; init; }
    [JsonProperty("proxies")] public IReadOnlyList<string>? Proxies { get; init; }
    [JsonProperty("pronouns")] public string? Pronouns { get; init; }
    /// <summary>AARRGGBB</summary>
    [JsonProperty("color")] public string? Color { get; init; }
    [JsonProperty("avatar")] public string? Avatar { get; init; }
    [JsonProperty("banner")] public string? Banner { get; init; }
    [JsonProperty("bio")] public string? Bio { get; init; }
    /// <summary>When they came to the front, in unix time.</summary>
    [JsonProperty("start")] public long? Start { get; init; }

    [JsonIgnore] public string DisplayName => string.IsNullOrWhiteSpace(ProxyName) ? Name : ProxyName;
}

public record LinkCode(
    [property: JsonProperty("code")] string Code,
    [property: JsonProperty("expires")] long Expires);

public record LinkedAccount(
    [property: JsonProperty("user")] string User,
    [property: JsonProperty("username")] string Username);

public record LinkedUser(
    [property: JsonProperty("user")] string User,
    [property: JsonProperty("username")] string Username,
    [property: JsonProperty("proxy_mode")] string ProxyMode,
    [property: JsonProperty("fronting")] IReadOnlyList<AlterCard>? Fronting,
    // The ID of the alter who was proxied last. Null if nobody was, or the server is too old to say.
    [property: JsonProperty("last")] string? Last = null,
    // What goes after every name. Empty if there is none, or it is turned off.
    [property: JsonProperty("tag")] string? Tag = null,
    [property: JsonProperty("show_pronouns")] bool ShowPronouns = false)
{
    /// <summary>The name for a webhook, such as "Tara (She/they) tag".</summary>
    public string WebhookName(AlterCard alter) => DiscordText.WebhookName(alter.DisplayName, PronounsOf(alter), Tag);

    /// <summary>The same for a card, which can be longer.</summary>
    public string CardName(AlterCard alter) => DiscordText.FullName(alter.DisplayName, PronounsOf(alter), Tag, 256);

    private string? PronounsOf(AlterCard alter) => ShowPronouns ? alter.Pronouns : null;
}

/// <summary>What is added to names. The tag is kept while it is turned off.</summary>
public record NameSettings(
    [property: JsonProperty("tag")] string? Tag,
    [property: JsonProperty("tag_on")] bool TagOn,
    [property: JsonProperty("show_pronouns")] bool ShowPronouns);

public record FrontChanges(
    [property: JsonProperty("now")] long Now,
    [property: JsonProperty("changed")] IReadOnlyList<string>? Changed);

public record ProxiedMessage(
    [property: JsonProperty("discord_id")] string DiscordId,
    [property: JsonProperty("channel_id")] string ChannelId,
    [property: JsonProperty("alter")] AlterCard Alter);

public static class ProxyModes
{
    public const string Off = "off";
    public const string Tags = "tags";
    public const string Front = "front";
    /// <summary>As whoever was proxied last, whether or not they are fronting.</summary>
    public const string Sticky = "sticky";
}
