using System.Diagnostics;

namespace switchboard;

/// <summary>
/// The settings of an installed bot, for who doesn't set environment variables: bot.env in the data directory, with a line like BOT_TOKEN=... for each. The environment wins.
/// </summary>
static class SettingsFile
{
    private const string Name = "bot.env";
    private const string Template = """
        # The settings of the Switchboard Discord bot. Remove the # in front of a setting to use it.
        # This file is secret: whoever has the tokens can do everything that the bot can.
        # What they are for: https://git.zontreck.com/Astara/Switchboard, in bot/README.md

        # The token of the Discord bot. Nothing works without it.
        #BOT_TOKEN=

        # The administrator token of the Switchboard server, for linking and proxying.
        #SWITCHBOARD_TOKEN=

        # For linked connections.
        #DISCORD_CLIENT_SECRET=
        #PUBLIC_URL=https://bot.example.com
        #HTTP_PORT=8080

        # Remove the # to keep this version.
        #AUTO_UPDATE=false

        """;

    public static string Location => Path.Combine(DataStore.GetDataPath(), Name);

    public static Func<string, string?> Read()
    {
        var file = File.Exists(Location) ? Parse(File.ReadAllLines(Location)) : [];
        return name => Environment.GetEnvironmentVariable(name) ?? file.GetValueOrDefault(name);
    }

    internal static Dictionary<string, string> Parse(IEnumerable<string> lines)
    {
        var settings = new Dictionary<string, string>();
        foreach (var line in lines.Select(l => l.Trim()))
            if (!line.StartsWith('#') && line.IndexOf('=') is > 0 and var at) settings[line[..at].Trim()] = line[(at + 1)..].Trim();
        return settings;
    }

    /// <summary>
    /// Says where to put the settings, and makes a file to fill in.
    /// </summary>
    public static void Explain()
    {
        if (!File.Exists(Location)) DataStore.WriteFile(Name, Template);
        Console.WriteLine($"Or put it into this file, and start the bot again: {Location}");
        // Otherwise the window that Windows opened for the bot is gone before anybody can read this.
        if (!OperatingSystem.IsWindows() || Console.IsInputRedirected) return;
        Console.WriteLine("Press Enter to close this.");
        Console.ReadLine();
    }

    /// <summary>
    /// When somebody opens the bot like any other Mac app, it has no window. Opens it in Terminal then, and answers whether it did.
    /// </summary>
    public static bool OpenTerminal()
    {
        // By macOS, which says so with the identifier in Info.plist (tools/bot-macos.sh), or by Atlantis.
        bool openedAsApp = OperatingSystem.IsMacOS() && Console.IsOutputRedirected && Environment.GetEnvironmentVariable("TERM") == null
            && (Environment.GetEnvironmentVariable("__CFBundleIdentifier") == "com.zontreck.switchboardbot" || Environment.GetEnvironmentVariable("ATLANTIS_PRODUCT") != null)
            && Environment.ProcessPath?.Contains(".app/Contents/MacOS/") == true;
        if (!openedAsApp) return false;
        using var opened = Process.Start("/usr/bin/open", ["-a", "Terminal", Environment.ProcessPath!]);
        opened.WaitForExit();
        return opened.ExitCode == 0;
    }
}
