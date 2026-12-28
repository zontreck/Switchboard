using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using Newtonsoft.Json.Linq;

namespace switchboard.Updating;

/// <summary>
/// For the bot outside of containers: its releases in Atlantis, where it is the product "switchboardbot". That has to be one of the CDN_OPEN_PRODUCTS there, as the bot doesn't sign in.
///
/// They are what people install: an archive for Linux, and installers for Windows and Macs. Nothing is installed here, the program is only taken out of them.
/// </summary>
/// <param name="platform">What Atlantis calls this kind of computer.</param>
public class AtlantisReleases(HttpClient http, string platform) : IUpdateSource
{
    private const string Atlantis = "https://atlantis.zontreck.com", Product = "switchboardbot";
    private const long MaxDownload = 256 << 20;

    /// <summary>Who has to have signed the Mac app: Astara Studios.</summary>
    private const string Team = "74RFEKP7R5";

    private string? _hash;

    /// <summary>Null where there are no releases for.</summary>
    public static string? Platform => RuntimeInformation.OSArchitecture switch
    {
        Architecture.X64 when OperatingSystem.IsWindows() => "windows-x64",
        // It can run that one too.
        Architecture.Arm64 when OperatingSystem.IsWindows() => "windows-x64",
        Architecture.X64 when OperatingSystem.IsLinux() => "linux-x64",
        Architecture.X64 when OperatingSystem.IsMacOS() => "macos-x64",
        Architecture.Arm64 when OperatingSystem.IsMacOS() => "macos-arm64",
        _ => null,
    };

    /// <summary>Where the program is among the files of a release.</summary>
    public static string Program =>
        OperatingSystem.IsWindows() ? "switchboardbot.exe" :
        OperatingSystem.IsMacOS() ? "Switchboard Bot.app/Contents/MacOS/switchboardbot" : "switchboardbot";

    public async Task<string?> Find(string ownVersion)
    {
        using var reply = await http.GetAsync($"{Atlantis}/cdn/latest/{Product}");
        // Nothing was released yet.
        if (reply.StatusCode == System.Net.HttpStatusCode.NotFound) return null;
        reply.EnsureSuccessStatusCode();
        var build = (JObject.Parse(await reply.Content.ReadAsStringAsync())["builds"] as JArray)?.FirstOrDefault(b => (string?)b["platform"] == platform);
        if (!Version.TryParse((string?)build?["version"], out var newest) || !Version.TryParse(ownVersion.Split('+')[0], out var own) || newest <= own) return null;
        _hash = (string?)build["sha256"];
        return $"{newest} {_hash}";
    }

    public async Task Download(string folder)
    {
        using var reply = await http.GetAsync($"{Atlantis}/cdn/latest/{Product}/{platform}", HttpCompletionOption.ResponseHeadersRead);
        var data = await Archive.Read(reply, MaxDownload);
        if (Convert.ToHexStringLower(SHA256.HashData(data)) != _hash) throw new InvalidDataException("The download arrived damaged.");

        if (platform.StartsWith("linux"))
        {
            Archive.Unpack(data, "", folder);
            return;
        }
        var installer = folder + (platform.StartsWith("windows") ? ".exe" : ".pkg");
        await File.WriteAllBytesAsync(installer, data);
        try
        {
            if (platform.StartsWith("windows"))
            {
                // Only copies the files, see installers/windows/bot.iss.
                await Run(installer, "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/CURRENTUSER", "/NOICONS", "/PORTABLE=1", $"/DIR={folder}");
            }
            else
            {
                var unpacked = folder + "-pkg";
                if (Directory.Exists(unpacked)) Directory.Delete(unpacked, true);
                await Run("/usr/sbin/pkgutil", "--expand-full", installer, unpacked);
                var app = Directory.EnumerateDirectories(unpacked, "*.app", SearchOption.AllDirectories).FirstOrDefault() ?? throw new InvalidDataException("The installer doesn't contain the bot.");
                await Run("/usr/bin/codesign", "--verify", "--strict", $"-R=anchor apple generic and certificate leaf[subject.OU] = \"{Team}\"", app);
                Directory.Move(app, Path.Combine(folder, Path.GetFileName(app)));
                Directory.Delete(unpacked, true);
            }
        }
        finally
        {
            File.Delete(installer);
        }
    }

    private static async Task Run(string program, params string[] args)
    {
        var start = new ProcessStartInfo(program, args) { RedirectStandardOutput = true, RedirectStandardError = true, UseShellExecute = false };
        Launcher.RemoveSecrets(start);
        using var process = Process.Start(start)!;
        using var limit = new CancellationTokenSource(TimeSpan.FromMinutes(5));
        var output = process.StandardOutput.ReadToEndAsync(limit.Token);
        var problem = process.StandardError.ReadToEndAsync(limit.Token);
        try
        {
            await process.WaitForExitAsync(limit.Token);
            await output;
            if (process.ExitCode != 0) throw new InvalidDataException($"{Path.GetFileName(program)} ended with {process.ExitCode}: {(await problem).Trim()}");
        }
        catch (OperationCanceledException)
        {
            process.Kill(true);
            throw new TimeoutException($"{Path.GetFileName(program)} took too long.");
        }
    }
}
