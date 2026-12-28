using System.Collections;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace switchboard.Updating;

/// <summary>
/// Starts another version of the bot in place of this one.
///
/// Whoever starts the bot, such as Docker, always starts the same version. If that finds a newer one among the downloaded ones, it hands over to it.
/// </summary>
static class Launcher
{
    /// <summary>Tells a downloaded version which one handed over to it.</summary>
    private const string StartedFrom = "SWITCHBOARD_STARTED_FROM";

    /// <summary>The exit code with which a downloaded version asks to be replaced. Only used on Windows.</summary>
    private const int StartAgain = 75;

    private static string ThisProgram => Path.GetFileNameWithoutExtension(Environment.ProcessPath) is null or "dotnet" ? Path.Combine(AppContext.BaseDirectory, "switchboard.dll") : Environment.ProcessPath!;

    /// <summary>
    /// The dotnet that this runs with. In a container, the downloaded versions need it.
    /// </summary>
    private static string DotNet => Path.GetFullPath(Path.Combine(RuntimeEnvironment.GetRuntimeDirectory(), "..", "..", "..", OperatingSystem.IsWindows() ? "dotnet.exe" : "dotnet"));

    private static string[] Command(string program, string[] args) => program.EndsWith(".dll") ? [DotNet, program, .. args] : [program, .. args];

    private static readonly string[] Secrets = ["BOT_TOKEN", "SWITCHBOARD_TOKEN", "SWITCHBOARD_TOKENS", "DISCORD_CLIENT_SECRET"];

    /// <summary>For programs that have no need for them.</summary>
    public static void RemoveSecrets(ProcessStartInfo start)
    {
        foreach (var secret in Secrets) start.Environment.Remove(secret);
    }

    /// <summary>
    /// Hands over to the newest downloaded version. Only returns if this is the one to run.
    /// </summary>
    public static void HandOver(InstalledUpdates updates, string[] args)
    {
        if (Environment.GetEnvironmentVariable(StartedFrom) != null || InstalledUpdates.BuildNumber(GlobalConsts.Version) is not { } own) return;
        try
        {
            updates.RemoveBefore(own + 1);
            // More than once only on Windows, where this waits for the other version to end.
            while (updates.NewestAfter(own) is { } newest)
            {
                updates.CountAttempt(newest);
                Console.WriteLine($"Starting the downloaded build {newest}");
                Replace(updates.PathOf(newest), args, ThisProgram);
            }
        }
        catch (Exception e)
        {
            Log.Problem("Could not start the downloaded version, so this one goes on", e);
        }
    }

    /// <summary>
    /// Starts again from the version that was started first. It chooses the newest one.
    /// </summary>
    public static void Restart(InstalledUpdates updates, string[] args)
    {
        var first = Environment.GetEnvironmentVariable(StartedFrom);
        if (!OperatingSystem.IsWindows()) Replace(first ?? ThisProgram, args, null);
        else if (first == null) HandOver(updates, args);
        else Environment.Exit(StartAgain);
    }

    /// <summary>
    /// Runs a version just to see whether it can start, and answers with what it says its version is.
    /// </summary>
    public static async Task<string> AskVersion(string program)
    {
        var command = Command(program, ["--version"]);
        var start = new ProcessStartInfo(command[0], command[1..]) { RedirectStandardOutput = true, UseShellExecute = false };
        RemoveSecrets(start);
        using var process = Process.Start(start)!;
        using var limit = new CancellationTokenSource(TimeSpan.FromMinutes(1));
        try
        {
            var output = await process.StandardOutput.ReadToEndAsync(limit.Token);
            await process.WaitForExitAsync(limit.Token);
            return output.Trim();
        }
        catch (OperationCanceledException)
        {
            process.Kill(true);
            throw new TimeoutException("The new version didn't start.");
        }
    }

    private static void Replace(string program, string[] args, string? startedFrom)
    {
        var environment = Environment.GetEnvironmentVariables().Cast<DictionaryEntry>().ToDictionary(e => (string)e.Key, e => (string?)e.Value);
        environment.Remove(StartedFrom);
        if (startedFrom != null) environment[StartedFrom] = startedFrom;

        var command = Command(program, args);

        // Windows can't replace a process. This one stays, so that the window or service it runs in does too.
        if (OperatingSystem.IsWindows())
        {
            var start = new ProcessStartInfo(command[0], command[1..]) { UseShellExecute = false };
            start.Environment[StartedFrom] = startedFrom;
            using var other = Process.Start(start)!;
            other.WaitForExit();
            if (other.ExitCode != StartAgain) Environment.Exit(other.ExitCode);
            return;
        }

        // The same process goes on as another program. So a container doesn't stop, and signals and the log stay connected.
        Console.Out.Flush();
        execve(command[0], Pointers(command), Pointers(environment.Select(e => $"{e.Key}={e.Value}")));
        throw new InvalidOperationException($"It can't be started: {Marshal.GetLastPInvokeErrorMessage()}");
    }

    /// <summary>What C calls a char*[], with a null at the end. Never freed, as nothing of this program is left afterwards.</summary>
    private static nint[] Pointers(IEnumerable<string> texts) => [.. texts.Select(Marshal.StringToCoTaskMemUTF8), 0];

    [DllImport("libc", SetLastError = true)]
    private static extern int execve([MarshalAs(UnmanagedType.LPUTF8Str)] string path, nint[] args, nint[] environment);
}
