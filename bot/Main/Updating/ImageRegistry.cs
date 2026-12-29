using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using Newtonsoft.Json.Linq;

namespace switchboard.Updating;

/// <summary>
/// For the bot in a container: reads the program out of the bot's newest Docker image, without Docker.
/// </summary>
/// <param name="tag">Which image, see <see cref="TagOf"/>.</param>
public class ImageRegistry(HttpClient http, string tag) : IUpdateSource
{
    private const string Registry = "https://git.zontreck.com", Image = "packages/switchboard", Latest = "latest", Dev = "dev";

    /// <summary>
    /// The tag that a container was made from: "dev" for develop, and "latest" for master.
    /// </summary>
    /// <param name="imageTag">What the image says, see the Dockerfile. Null in those from before there were two.</param>
    public static string TagOf(string? imageTag) => imageTag?.Trim() == Dev ? Dev : Latest;

    /// <summary>
    /// Where to keep what was downloaded. Each tag has a folder of its own, or else a container that is changed from "dev" to "latest" would go on with the newer build of develop that it finds there.
    /// </summary>
    public static string FolderFor(string updates, string? imageTag) => string.IsNullOrWhiteSpace(imageTag) ? updates : Path.Combine(updates, TagOf(imageTag));

    /// <summary>Where the program is in the image, see the Dockerfile.</summary>
    private const string Folder = "app/bin/";
    private const long MaxDownload = 64 << 20;

    /// <summary>The program is in one of the last layers. The ones before are the system.</summary>
    private const int LayersToTry = 4;

    private const string Accept = "application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.v2+json, application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json";

    private JObject? _manifest;

    public async Task<string?> Find(string ownVersion)
    {
        var token = await GetToken();
        var (id, manifest) = await GetManifest(tag, token);
        if (manifest["manifests"] is JArray systems)
        {
            var first = systems.FirstOrDefault(m => (string?)m["platform"]?["os"] == "linux") ?? throw new InvalidDataException("The image has nothing for Linux.");
            (_, manifest) = await GetManifest(Digest(first), token);
        }
        _manifest = manifest;
        return id;
    }

    public async Task Download(string folder)
    {
        var token = await GetToken();
        foreach (var layer in (_manifest?["layers"] as JArray ?? []).Reverse().Take(LayersToTry))
        {
            if ((long?)layer["size"] is not (> 0 and <= MaxDownload)) continue;
            var digest = Digest(layer);
            var data = await Get($"blobs/{digest}", token, MaxDownload);
            if (Sha256(data) != digest) throw new InvalidDataException("The download arrived damaged.");
            if (Archive.Unpack(data, Folder, folder)) return;
        }
        throw new InvalidDataException("The image doesn't contain the bot.");
    }

    private static string Digest(JToken of) =>
        (string?)of["digest"] is { Length: 71 } digest && digest.StartsWith("sha256:") && digest[7..].All(char.IsAsciiHexDigitLower)
            ? digest : throw new InvalidDataException("The image's description isn't valid.");

    private static string Sha256(byte[] data) => "sha256:" + Convert.ToHexStringLower(SHA256.HashData(data));

    /// <summary>Everyone gets one, also without an account.</summary>
    private async Task<string> GetToken()
    {
        var answer = await http.GetStringAsync($"{Registry}/v2/token?service=container_registry&scope=repository:{Image}:pull");
        return (string?)JObject.Parse(answer)["token"] ?? throw new InvalidDataException("The registry gave no token.");
    }

    private async Task<(string Id, JObject Manifest)> GetManifest(string reference, string token)
    {
        var data = await Get($"manifests/{reference}", token, 4 << 20);
        var id = Sha256(data);
        if (reference.StartsWith("sha256:") && id != reference) throw new InvalidDataException("The image's description arrived damaged.");
        return (id, JObject.Parse(Encoding.UTF8.GetString(data)));
    }

    private async Task<byte[]> Get(string path, string token, long max)
    {
        using var request = new HttpRequestMessage(HttpMethod.Get, $"{Registry}/v2/{Image}/{path}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", token);
        request.Headers.Accept.ParseAdd(Accept);
        using var reply = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead);
        return await Archive.Read(reply, max);
    }
}
