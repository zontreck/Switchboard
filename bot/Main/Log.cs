namespace switchboard;

static class Log
{
    /// <summary>
    /// Only the kind of problem and its message: requests can contain tokens, and stack traces don't help whoever runs the bot.
    /// </summary>
    public static void Problem(string what, Exception e) => Console.WriteLine($"{what}: {e.GetType().Name}: {e.Message}");
}
