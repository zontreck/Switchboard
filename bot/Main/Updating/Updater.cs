namespace switchboard.Updating;

/// <summary>
/// Looks for a newer version of the bot, and restarts it with that.
/// </summary>
/// <param name="version">That of this bot.</param>
/// <param name="askVersion">Starts a program only to ask for its version.</param>
/// <param name="announce">Tells people that an update is being installed.</param>
/// <param name="restart">Ends this version, and starts the new one.</param>
class Updater(IUpdateSource source, InstalledUpdates updates, string version, Func<string, Task<string>> askVersion, Func<Task> announce, Func<Task> restart)
{
    public TimeSpan FirstCheck { get; init; } = TimeSpan.FromMinutes(1);
    public TimeSpan BetweenChecks { get; init; } = TimeSpan.FromMinutes(10);
    /// <summary>How long people can see that there is an update before the bot restarts.</summary>
    public TimeSpan BeforeRestart { get; init; } = TimeSpan.FromSeconds(30);

    private string? _seen;

    public async Task Run()
    {
        string? lastProblem = null;
        await Task.Delay(FirstCheck);
        while (true)
        {
            try
            {
                if (await FindUpdate() is { } update)
                {
                    await Install(update);
                    return;
                }
                lastProblem = null;
            }
            catch (Exception e)
            {
                // Once is enough while the registry is away.
                if (e.Message != lastProblem) Log.Problem("Could not update", e);
                lastProblem = e.Message;
            }
            await Task.Delay(BetweenChecks);
        }
    }

    /// <summary>
    /// Downloads the newest version, and makes sure that it starts. Null if there is none.
    /// </summary>
    internal async Task<(string Program, string Version, long Build)?> FindUpdate()
    {
        if (InstalledUpdates.BuildNumber(version) is not { } own) return null;
        var id = await source.Find(version);
        if (id == null || id == _seen) return null;

        var program = await updates.Prepare(source);
        var found = await askVersion(program);
        // From here on, trying again wouldn't change anything.
        _seen = id;
        if (InstalledUpdates.BuildNumber(found) is not { } build) throw new InvalidDataException("There is an update, but it doesn't start here. If this is a container, pull its image.");
        // Never an older one, whatever the source says.
        return build <= own || updates.IsBroken(build) ? null : (program, found, build);
    }

    private async Task Install((string Program, string Version, long Build) update)
    {
        Console.WriteLine($"Installing version {update.Version}, and restarting in {BeforeRestart.TotalSeconds:0} seconds");
        try
        {
            await announce();
        }
        catch (Exception e)
        {
            Log.Problem("Could not show that there is an update", e);
        }
        updates.Install(update.Build);
        await Task.Delay(BeforeRestart);
        await restart();
    }
}
