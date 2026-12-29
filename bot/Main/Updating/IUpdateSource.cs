namespace switchboard.Updating;

/// <summary>
/// Where newer versions of the bot come from.
/// </summary>
public interface IUpdateSource
{
    /// <summary>
    /// Something that changes whenever there is another version. Null if the one there is no newer than this one.
    /// </summary>
    Task<string?> Find(string ownVersion);

    /// <summary>
    /// Downloads what <see cref="Find"/> found into an empty folder. Must check that it is what the source meant to send.
    /// </summary>
    Task Download(string folder);
}

static class Archive
{
    private const long MaxUnpacked = 512 << 20;

    public static async Task<byte[]> Read(HttpResponseMessage reply, long max)
    {
        reply.EnsureSuccessStatusCode();
        await using var from = await reply.Content.ReadAsStreamAsync();
        using var all = new MemoryStream();
        var buffer = new byte[81920];
        for (int read; (read = await from.ReadAsync(buffer)) > 0;)
        {
            if (all.Length + read > max) throw new InvalidDataException("The download is too large.");
            all.Write(buffer, 0, read);
        }
        return all.ToArray();
    }

    /// <summary>
    /// Writes the files from one folder of a .tar.gz archive, and answers whether there were any.
    /// </summary>
    public static bool Unpack(byte[] archive, string from, string to)
    {
        bool found = false;
        long left = MaxUnpacked;
        using var tar = new System.Formats.Tar.TarReader(new System.IO.Compression.GZipStream(new MemoryStream(archive), System.IO.Compression.CompressionMode.Decompress));
        while (tar.GetNextEntry() is { } entry)
        {
            var name = entry.Name.StartsWith("./") ? entry.Name[2..] : entry.Name.TrimStart('/');
            if (entry.EntryType is not (System.Formats.Tar.TarEntryType.RegularFile or System.Formats.Tar.TarEntryType.V7RegularFile) || !name.StartsWith(from)) continue;
            name = name[from.Length..];
            // Must not lead out of the folder.
            if (name.Contains('\\') || name.Split('/').Any(part => part is "" or "." or ".." || part.Contains(':'))) throw new InvalidDataException("The update has a file with a strange name.");
            if ((left -= entry.Length) < 0) throw new InvalidDataException("The update is too large.");
            var path = Path.Combine(to, name);
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            using var file = File.Create(path);
            entry.DataStream?.CopyTo(file);
            found = true;
        }
        return found;
    }
}
