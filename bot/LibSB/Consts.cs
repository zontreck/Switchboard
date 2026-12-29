using System.Reflection;

public static class GlobalConsts
{
    public const string UUID_ZERO = "00000000-0000-0000-0000-000000000000";
    public const string OfficialServer = "https://api.systemswitchboard.com";
    public const string OfficialTestServer = "https://apitest.systemswitchboard.com";

    /// <summary>Where the avatars and images of all official servers are.</summary>
    public const string OfficialCdn = "https://cdn.systemswitchboard.com";

    /// <summary>That of the app. LibSwitchboard.csproj reads it from pubspec.yaml.</summary>
    public static readonly string Version = typeof(GlobalConsts).Assembly.GetCustomAttribute<AssemblyInformationalVersionAttribute>()?.InformationalVersion ?? "0.0.0";


    public static readonly List<ulong> DeveloperIDs = [294249679699443712];
}