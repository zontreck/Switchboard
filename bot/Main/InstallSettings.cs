using System.Text;
using NetCord;
using NetCord.Rest;
using Newtonsoft.Json;
using Newtonsoft.Json.Linq;

namespace switchboard;

/// <summary>
/// What Discord gives the bot when it is added with its own install link or the button on its profile.
/// Those ignore what was chosen in the URL generator of the Developer Portal, and without this the bot joins with no permissions.
/// </summary>
public static class InstallSettings
{
    public const Permissions Needed = Permissions.ViewChannel | Permissions.ManageWebhooks | Permissions.ManageMessages;
    private static readonly string[] Scopes = ["bot", "applications.commands"];

    /// <summary>
    /// Adds what is missing to the default install settings, and leaves the rest as it is. Never throws.
    /// </summary>
    public static async Task Complete(RestClient rest)
    {
        try
        {
            var app = await rest.GetCurrentApplicationAsync();
            if (app.CustomInstallUrl is { Length: > 0 } custom && !Enough(PermissionsOf(custom)))
                Console.WriteLine($"The bot is added with a custom install link. It has to ask for the scopes {string.Join(" and ", Scopes)}, and permissions={(ulong)Needed}: {custom}");

            var all = app.IntegrationTypesConfiguration ?? new Dictionary<ApplicationIntegrationType, ApplicationIntegrationTypeConfiguration>();
            var server = all.GetValueOrDefault(ApplicationIntegrationType.GuildInstall)?.OAuth2InstallParams;
            var scopes = server?.Scopes ?? [];
            var permissions = server?.Permissions ?? 0;
            bool enough = Enough(permissions);
            if (enough && Scopes.All(scopes.Contains)) return;

            // Discord replaces all of them, so the others are sent along.
            var changed = all.ToDictionary(c => ((int)c.Key).ToString(), c => c.Value.OAuth2InstallParams is { } p ? Settings(p.Scopes, p.Permissions) : new());
            changed[((int)ApplicationIntegrationType.GuildInstall).ToString()] = Settings(scopes.Union(Scopes), enough ? permissions : permissions | Needed);
            // Not with ModifyCurrentApplicationAsync: that sends the names of the types, and Discord wants their numbers.
            using var body = new StringContent(JsonConvert.SerializeObject(new { integration_types_config = changed }), Encoding.UTF8, "application/json");
            await using var reply = await rest.SendRequestAsync(HttpMethod.Patch, body, $"/applications/@me");
            Console.WriteLine("Added the permissions that the bot needs to its default install settings at Discord.");
        }
        catch (Exception e)
        {
            Log.Problem($"Could not check what the bot may do in servers it is added to. In the Developer Portal, Installation → Default Install Settings → Guild Install needs the scopes {string.Join(" and ", Scopes)}, and the permissions View Channels, Manage Messages and Manage Webhooks", e);
        }
    }

    private static bool Enough(Permissions permissions) => permissions.HasFlag(Permissions.Administrator) || permissions.HasFlag(Needed);

    private static Permissions PermissionsOf(string url)
    {
        var value = url.Split('?', '&').FirstOrDefault(p => p.StartsWith("permissions="))?["permissions=".Length..];
        return ulong.TryParse(value, out var permissions) ? (Permissions)permissions : 0;
    }

    private static JObject Settings(IEnumerable<string> scopes, Permissions permissions) => new()
    {
        ["oauth2_install_params"] = new JObject { ["scopes"] = new JArray(scopes), ["permissions"] = ((ulong)permissions).ToString() }
    };
}
