using System.Collections.Concurrent;
using Newtonsoft.Json;

namespace switchboard;
/**
* This holds all the bot's settings.
*/
public class DataStore
{
    private static PersistentMemory? _memory = null;
    private static readonly object _lck = new();
    public static PersistentMemory Memory
    {
        get
        {
            lock (_lck)
            {
                if (_memory == null)
                {
                    _memory = PersistentMemory.loadFromFile();
                }
                return _memory;
            }
        }
    }
    public static string GetDataPath()
    {
        MemoryState ms = MemoryState.Instance;
        if (ms.DataPath != null) return ms.DataPath;
        if (ms.DockerEnv)
        {
            return "/app/data";
        }
        else
        {
            // An installed bot can be started from anywhere, so it only uses the current directory if there is one already.
            string here = Path.Combine(Directory.GetCurrentDirectory(), "Data");
            string own = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData, Environment.SpecialFolderOption.DoNotVerify);
            return Directory.Exists(here) || own.Length == 0 ? here : Path.Combine(own, "Switchboard Bot");
        }
    }

    public static void EnsureDataExists()
    {
        if (!Directory.Exists(GetDataPath()))
        {
            Directory.CreateDirectory(GetDataPath());
        }
    }

    /// <summary>
    /// The API server for someone: their own choice, then the one of the discord server they are in, then the default.
    /// </summary>
    public static string ServerFor(ulong user, ulong? guild)
    {
        if (Memory.UserServerPreference.TryGetValue(user, out var own)) return own;
        if (guild is { } id && Memory.GuildServerPreference.TryGetValue(id, out var theirs)) return theirs;
        return Memory.GlobalURL;
    }

    /// <summary>
    /// Replaces a file as a whole, so that a crash can't leave half of one. Only the bot's own user can read it.
    /// </summary>
    public static void WriteFile(string name, string content)
    {
        EnsureDataExists();
        string path = Path.Combine(GetDataPath(), name);
        string temporary = path + ".tmp";
        File.Delete(temporary);
        var options = new FileStreamOptions() { Mode = FileMode.CreateNew, Access = FileAccess.Write };
        if (!OperatingSystem.IsWindows()) options.UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite;
        using (var writer = new StreamWriter(temporary, options)) writer.Write(content);
        File.Move(temporary, path, true);
    }

}

public class PersistentMemory
{
    private readonly object _saveLock = new();

    public String GlobalURL = GlobalConsts.OfficialServer;
    public ConcurrentDictionary<ulong, string> UserServerPreference = [];
    public ConcurrentDictionary<ulong, string> GuildServerPreference = [];


    public void saveToFile()
    {
        // Save persistent memory to file at path: GetDataPath()/persist.json
        lock (_saveLock)
        {
            string js = Newtonsoft.Json.JsonConvert.SerializeObject(this, Newtonsoft.Json.Formatting.Indented);
            DataStore.WriteFile("persist.json", js);
        }
    }

    public static PersistentMemory loadFromFile()
    {
        string path = Path.Combine(DataStore.GetDataPath(), "persist.json");
        if (!File.Exists(path))
        {
            return new();
        }
        string encoded = File.ReadAllText(path);
        return JsonConvert.DeserializeObject<PersistentMemory>(encoded) ?? new();
    }
}