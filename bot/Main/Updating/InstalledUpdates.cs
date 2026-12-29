namespace switchboard.Updating;

/// <summary>
/// The versions of the bot that it downloaded, each in a folder named like its build number. They are in the data directory, so that they are still there when a container is made anew.
/// </summary>
/// <param name="folder">Where they are.</param>
/// <param name="program">Which of the files of a version to start.</param>
public class InstalledUpdates(string folder, string program)
{
    private const string Works = "works", Attempts = "attempts";

    /// <summary>So often a version may start without getting online.</summary>
    private const int MaxAttempts = 3;

    /// <summary>
    /// The number after the +, which rises with every commit. Null for versions that don't have one, as they can't be compared.
    /// </summary>
    public static long? BuildNumber(string? version) =>
        version?.Split('+') is [var name, var build] && Version.TryParse(name, out _) && long.TryParse(build, out var number) && number > 0 ? number : null;

    public string PathOf(long build) => Path.Combine(folder, build.ToString(), program);

    /// <summary>
    /// The newest version after this one, unless it turned out not to work.
    /// </summary>
    public long? NewestAfter(long build) => Builds().Where(b => b > build && File.Exists(PathOf(b)) && !IsBroken(b)).Select(b => (long?)b).Max();

    /// <summary>It was started several times, and never got online.</summary>
    public bool IsBroken(long build) => !File.Exists(Note(build, Works)) && ReadAttempts(build) >= MaxAttempts;

    public void CountAttempt(long build)
    {
        if (!File.Exists(Note(build, Works))) File.WriteAllText(Note(build, Attempts), (ReadAttempts(build) + 1).ToString());
    }

    /// <summary>
    /// This version got online, so the ones before aren't needed any more.
    /// </summary>
    public void MarkWorking(long build)
    {
        if (Directory.Exists(Path.Combine(folder, build.ToString()))) File.WriteAllText(Note(build, Works), "");
        RemoveBefore(build);
    }

    public void RemoveBefore(long build)
    {
        foreach (var old in Builds().Where(b => b < build).ToList()) Directory.Delete(Path.Combine(folder, old.ToString()), true);
    }

    /// <summary>
    /// Downloads a version to a temporary folder, and answers with its program. <see cref="Install"/> makes it count.
    /// </summary>
    public async Task<string> Prepare(IUpdateSource source)
    {
        // Only the bot's own user may change what it runs.
        if (OperatingSystem.IsWindows()) Directory.CreateDirectory(folder);
        else Directory.CreateDirectory(folder, UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute);
        if (Directory.Exists(Prepared)) Directory.Delete(Prepared, true);
        Directory.CreateDirectory(Prepared);
        await source.Download(Prepared);
        var path = Path.Combine(Prepared, program);
        if (!File.Exists(path)) throw new InvalidDataException("The update doesn't contain the bot.");
        if (!OperatingSystem.IsWindows()) File.SetUnixFileMode(path, File.GetUnixFileMode(path) | UnixFileMode.UserExecute);
        return path;
    }

    private string Prepared => Path.Combine(folder, "new");

    public void Install(long build)
    {
        var target = Path.Combine(folder, build.ToString());
        if (Directory.Exists(target)) Directory.Delete(target, true);
        Directory.Move(Prepared, target);
    }

    private IEnumerable<long> Builds() => !Directory.Exists(folder) ? [] :
        Directory.EnumerateDirectories(folder).Select(d => long.TryParse(Path.GetFileName(d), out var build) ? build : 0).Where(b => b > 0);

    private string Note(long build, string name) => Path.Combine(folder, build.ToString(), name);

    private int ReadAttempts(long build) => File.Exists(Note(build, Attempts)) && int.TryParse(File.ReadAllText(Note(build, Attempts)), out var n) ? n : 0;
}
