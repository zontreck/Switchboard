using System.Formats.Tar;
using System.IO.Compression;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using switchboard;
using switchboard.Updating;

namespace Tests;

/// <summary>
/// A registry that only exists in memory.
/// </summary>
sealed class FakeRegistry : HttpMessageHandler
{
    private readonly Dictionary<string, byte[]> _answers = [];
    public int Downloads { get; private set; }
    public bool Damaged { get; set; }

    public static byte[] Layer(params (string Name, byte[] Content)[] files)
    {
        var data = new MemoryStream();
        using (var tar = new TarWriter(new GZipStream(data, CompressionMode.Compress)))
            foreach (var (name, content) in files) tar.WriteEntry(new PaxTarEntry(TarEntryType.RegularFile, name) { DataStream = new MemoryStream(content) });
        return data.ToArray();
    }

    public FakeRegistry(params byte[][] layers) : this("latest", layers) { }

    public FakeRegistry(string tag, params byte[][] layers)
    {
        string Add(string kind, byte[] data)
        {
            var digest = "sha256:" + Convert.ToHexStringLower(SHA256.HashData(data));
            _answers[$"{kind}/{digest}"] = data;
            return digest;
        }
        byte[] Json(object data) => Encoding.UTF8.GetBytes(Newtonsoft.Json.JsonConvert.SerializeObject(data));
        var described = layers.Select(l => new { size = l.Length, digest = Add("blobs", l) }).ToArray();
        var manifest = Add("manifests", Json(new { layers = described }));
        _answers[$"manifests/{tag}"] = Json(new { manifests = new[] { new { digest = manifest, platform = new { os = "linux" } } } });
    }

    protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        var path = request.RequestUri!.AbsolutePath;
        if (path == "/v2/token") return Task.FromResult(new HttpResponseMessage() { Content = new StringContent("""{"token": "everyone"}""") });
        if (request.Headers.Authorization?.Parameter != "everyone") return Task.FromResult(new HttpResponseMessage(HttpStatusCode.Unauthorized));
        if (!_answers.TryGetValue(path["/v2/packages/switchboard/".Length..], out var data)) return Task.FromResult(new HttpResponseMessage(HttpStatusCode.NotFound));
        if (path.Contains("/blobs/")) Downloads++;
        return Task.FromResult(new HttpResponseMessage() { Content = new ByteArrayContent(Damaged ? [.. data, 0] : data) });
    }
}

[Collection("bot")]
public sealed class UpdateTests : IDisposable
{
    private readonly string _folder = Path.Combine(Path.GetTempPath(), "switchboard-updates-" + Guid.NewGuid());
    private readonly InstalledUpdates _updates;

    public UpdateTests() => _updates = new(_folder, "switchboard.dll");
    public void Dispose()
    {
        if (Directory.Exists(_folder)) Directory.Delete(_folder, true);
    }

    private static byte[] Program => FakeRegistry.Layer(("app/bin/switchboard.dll", [1]), ("app/bin/runtimes/x", [3]), ("etc/passwd", [2]));

    private async Task Add(long build)
    {
        var source = new ImageRegistry(new HttpClient(new FakeRegistry(Program)), "latest");
        await source.Find("");
        await _updates.Prepare(source);
        _updates.Install(build);
    }

    private Updater Make(FakeRegistry registry, string version, List<string> log, string found = "0.4.1+7", string tag = "latest") =>
        new(new ImageRegistry(new HttpClient(registry), tag), _updates, version, _ => Task.FromResult(found),
            announce: () => { log.Add("announce"); return Task.CompletedTask; },
            restart: () => { log.Add("restart"); return Task.CompletedTask; })
        { FirstCheck = TimeSpan.Zero, BetweenChecks = TimeSpan.Zero, BeforeRestart = TimeSpan.Zero };

    [Theory]
    [InlineData("0.4.1+2000000612", 2000000612L)]
    [InlineData("0.4.1", null)]
    [InlineData("0.4.1+x", null)]
    [InlineData(null, null)]
    public void Reads_build_numbers(string? version, long? build) => Assert.Equal(build, InstalledUpdates.BuildNumber(version));

    [Fact]
    public void Waits_30_seconds_unless_told_otherwise() => Assert.Equal(TimeSpan.FromSeconds(30),
        new Updater(null!, _updates, "", null!, null!, null!).BeforeRestart);

    [Fact]
    public async Task Installs_a_newer_version()
    {
        var log = new List<string>();
        var registry = new FakeRegistry(FakeRegistry.Layer(("etc/os", [1])), Program, FakeRegistry.Layer(("app/data/x", [1])));
        await Make(registry, "0.1.0+5", log).Run();
        Assert.Equal(["announce", "restart"], log);
        Assert.Equal(7, _updates.NewestAfter(5));
        var folder = Path.GetDirectoryName(_updates.PathOf(7))!;
        Assert.Equal(["runtimes/x", "switchboard.dll"], Directory.GetFiles(folder, "*", SearchOption.AllDirectories).Select(f => Path.GetRelativePath(folder, f).Replace('\\', '/')).Order());
    }

    [Theory]
    [InlineData("dev", "dev")]
    [InlineData("latest", "latest")]
    [InlineData(null, "latest")]
    [InlineData("something", "latest")]
    public async Task Follows_the_tag_of_its_image(string? image, string tag)
    {
        Assert.Equal(tag, ImageRegistry.TagOf(image));
        Assert.NotNull(await Make(new FakeRegistry(tag, Program), "0.1.0+5", [], tag: ImageRegistry.TagOf(image)).FindUpdate());
        var other = tag == "dev" ? "latest" : "dev";
        await Assert.ThrowsAsync<HttpRequestException>(() => Make(new FakeRegistry(other, Program), "0.1.0+5", [], tag: ImageRegistry.TagOf(image)).FindUpdate());
    }

    [Fact]
    public async Task Does_not_go_on_with_a_build_of_another_tag()
    {
        InstalledUpdates For(string? image) => new(ImageRegistry.FolderFor(_folder, image), "switchboard.dll");
        await Add(11); // From before there were two tags.
        var source = new ImageRegistry(new HttpClient(new FakeRegistry(Program)), "latest");
        await source.Find("");
        await For("dev").Prepare(source);
        For("dev").Install(12);
        Assert.Null(For("latest").NewestAfter(9));
        Assert.Equal(12, For("dev").NewestAfter(9));
        Assert.Equal(11, For(null).NewestAfter(9));
    }

    [Fact]
    public async Task Leaves_the_same_or_an_older_version_alone()
    {
        var registry = new FakeRegistry(Program);
        var updater = Make(registry, "0.4.1+7", []);
        Assert.Null(await updater.FindUpdate());
        Assert.Null(await updater.FindUpdate());
        Assert.Equal(1, registry.Downloads); // Not again while the image is the same.
        Assert.Null(await Make(registry, "0.4.1", []).FindUpdate());
    }

    [Fact]
    public async Task Refuses_what_does_not_start_or_is_damaged()
    {
        await Assert.ThrowsAsync<InvalidDataException>(() => Make(new FakeRegistry(Program), "0.1.0+5", [], "usage: 0.4.1+7").FindUpdate());
        await Assert.ThrowsAsync<InvalidDataException>(() => Make(new FakeRegistry(Program) { Damaged = true }, "0.1.0+5", []).FindUpdate());
        Assert.Null(_updates.NewestAfter(5));
    }

    [Theory]
    [InlineData("app/bin/../../etc/x")]
    [InlineData("app/bin//x")]
    [InlineData("app/bin/a\\b")]
    public void Refuses_files_outside_the_folder(string name) => Assert.Throws<InvalidDataException>(() => Archive.Unpack(FakeRegistry.Layer((name, [1])), "app/bin/", _folder));

    [Fact]
    public async Task Goes_back_from_a_version_that_never_gets_online()
    {
        await Add(10);
        await Add(11);
        for (int i = 0; i < 3; i++)
        {
            Assert.Equal(11, _updates.NewestAfter(9));
            _updates.CountAttempt(11);
        }
        Assert.Equal(10, _updates.NewestAfter(9));
        Assert.Null(_updates.NewestAfter(10));
    }

    [Fact]
    public async Task Keeps_a_version_that_got_online()
    {
        await Add(10);
        await Add(11);
        _updates.CountAttempt(11);
        _updates.MarkWorking(11);
        for (int i = 0; i < 5; i++) _updates.CountAttempt(11);
        Assert.Equal(11, _updates.NewestAfter(9));
        Assert.False(File.Exists(_updates.PathOf(10)));
    }

    [Theory]
    [InlineData("0.4.1+7", "0.4.2", true)]
    [InlineData("0.4.1+7", "0.10.0", true)]
    [InlineData("0.4.1+7", "0.4.1", false)]
    [InlineData("0.4.2+7", "0.4.1", false)]
    public async Task Takes_only_newer_releases_from_atlantis(string own, string released, bool newer)
    {
        var archive = FakeRegistry.Layer(("./switchboardbot", [1]));
        var http = new FakeHttp() { Answer = sent => sent.Path == "/cdn/latest/switchboardbot" ? (200, $$"""{"builds": [{"platform": "windows-x64", "version": "9.0.0", "sha256": "x"}, {"platform": "linux-x64", "version": "{{released}}", "sha256": "bad"}]}""") : (200, "not it") };
        var source = new AtlantisReleases(new HttpClient(http), "linux-x64");
        Assert.Equal(newer, await source.Find(own) != null);
        if (newer) await Assert.ThrowsAsync<InvalidDataException>(() => source.Download(_folder));
        Assert.All(http.Requests, r => Assert.Equal("atlantis.zontreck.com", r.Host));
        Assert.True(Archive.Unpack(archive, "", _folder));
        Assert.True(File.Exists(Path.Combine(_folder, "switchboardbot")));
    }

    [Fact]
    public async Task Waits_for_a_first_release() => Assert.Null(await new AtlantisReleases(new HttpClient(new FakeHttp()), "linux-x64").Find("0.4.1+7"));

    [Fact]
    public void Reads_a_settings_file()
    {
        var settings = SettingsFile.Parse(["# comment", "#BOT_TOKEN=no", " PUBLIC_URL = https://a.example.com/?a=b ", "nothing", "=x"]);
        Assert.Equal("https://a.example.com/?a=b", Assert.Single(settings).Value);
    }

    [Fact]
    public void Can_be_turned_off()
    {
        var settings = MemoryState.Instance;
        try
        {
            settings.LoadFromEnvironment(name => name == "AUTO_UPDATE" ? "False" : null);
            Assert.False(settings.AutoUpdate);
        }
        finally
        {
            settings.LoadFromEnvironment(_ => null);
        }
        Assert.True(settings.AutoUpdate);
    }
}
