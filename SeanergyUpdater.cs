using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Net;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

internal sealed class SeanergyUpdater : IDisposable
{
    private const string Repository = "Seaniiii/Seanergy";
    internal const string AssetName = "Seanergy-Windows.zip";
    private const int MaxArchiveBytes = 64 * 1024 * 1024;
    private const int MaxExtractedBytes = 128 * 1024 * 1024;
    private static readonly Uri LatestRelease = new Uri(
        "https://api.github.com/repos/" + Repository + "/releases/latest");

    private readonly string root;
    private readonly HttpClient client;

    internal SeanergyUpdater(string root)
        : this(root, new HttpClientHandler { AllowAutoRedirect = false })
    {
        // The legacy Framework compiler can default to TLS versions that GitHub no longer accepts.
        ServicePointManager.SecurityProtocol = SecurityProtocolType.Tls12;
    }

    internal SeanergyUpdater(string root, HttpMessageHandler handler)
    {
        this.root = root;
        client = new HttpClient(handler);
        client.DefaultRequestHeaders.UserAgent.ParseAdd("Seanergy-Updater/1.0");
    }

    internal sealed class Release
    {
        internal Version Version;
        internal long Size;
        internal string Digest;
    }

    internal Version CurrentVersion
    {
        get { return ReadVersion("current-version.txt"); }
    }

    private Version ReadVersion(string marker)
    {
        var path = Path.Combine(root, marker);
        return File.Exists(path) ? ParseVersion(File.ReadAllText(path).Trim()) : null;
    }

    private static Version ParseVersion(string text)
    {
        Version version;
        return Regex.IsMatch(text ?? "", @"\A(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\z")
            && Version.TryParse(text, out version) ? version : null;
    }

    internal string PayloadFolder(Version version)
    {
        return Path.Combine(root, "versions", version.ToString());
    }

    internal async Task<Release> FindUpdateAsync(Version current)
    {
        using (var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(4)))
        using (var request = new HttpRequestMessage(HttpMethod.Get, LatestRelease))
        {
            request.Headers.Accept.ParseAdd("application/vnd.github+json");
            using (var response = await client.SendAsync(request, HttpCompletionOption.ResponseHeadersRead,
                timeout.Token).ConfigureAwait(false))
            {
                response.EnsureSuccessStatusCode();
                var json = Encoding.UTF8.GetString(await ReadBytesAsync(
                    response.Content, 1024 * 1024, timeout.Token).ConfigureAwait(false));
                var release = new JavaScriptSerializer().Deserialize<ReleaseResponse>(json);
                if (release == null || release.draft || release.prerelease
                    || string.IsNullOrEmpty(release.tag_name) || !release.tag_name.StartsWith("v", StringComparison.Ordinal)) return null;

                var candidate = ParseVersion(release.tag_name.Substring(1));
                if (candidate == null || candidate <= current
                    || candidate.Equals(ReadVersion("rejected-version.txt"))) return null;

                if (release.assets == null) return null;
                foreach (var asset in release.assets)
                {
                    if (asset != null && asset.name == AssetName && asset.state == "uploaded"
                        && asset.size > 0 && asset.size <= MaxArchiveBytes
                        && Regex.IsMatch(asset.digest ?? "", @"\Asha256:[0-9a-fA-F]{64}\z"))
                    {
                        return new Release { Version = candidate, Size = asset.size,
                            Digest = asset.digest.Substring(7).ToLowerInvariant() };
                    }
                }
                return null;
            }
        }
    }

    internal async Task InstallAsync(Release release)
    {
        var destination = PayloadFolder(release.Version);
        var uri = new Uri("https://github.com/" + Repository + "/releases/download/v"
            + release.Version + "/" + AssetName);
        using (var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(75)))
        {
            var bytes = await DownloadAsync(uri, (int)release.Size, timeout.Token).ConfigureAwait(false);
            string digest;
            using (var sha = SHA256.Create())
            {
                digest = BitConverter.ToString(sha.ComputeHash(bytes)).Replace("-", "").ToLowerInvariant();
            }
            if (bytes.Length != release.Size || digest != release.Digest)
                throw new InvalidDataException("Release checksum did not match.");

            if (!Directory.Exists(destination))
            {
                Directory.CreateDirectory(Path.GetDirectoryName(destination));
                var staging = destination + ".pending-" + Guid.NewGuid().ToString("N");
                Directory.CreateDirectory(staging);
                try
                {
                    ExtractPayload(bytes, release.Version, staging, timeout.Token);
                    File.WriteAllText(Path.Combine(staging, ".release-digest"), digest);
                    Directory.Move(staging, destination);
                }
                finally
                {
                    if (Directory.Exists(staging)) Directory.Delete(staging, true);
                }
            }

            if (File.ReadAllText(Path.Combine(destination, ".release-digest")) != digest
                || !File.Exists(Path.Combine(destination, "AugmentLens.ps1")))
                throw new InvalidDataException("The version folder did not match the verified release.");

            SetVersion("current-version.txt", release.Version);
        }
    }

    internal void RollBack(Version previous, Version rejected)
    {
        SetVersion("current-version.txt", previous);
        SetVersion("rejected-version.txt", rejected);
    }

    private void SetVersion(string fileName, Version version)
    {
        var path = Path.Combine(root, fileName);
        var temporary = path + "." + Guid.NewGuid().ToString("N");
        try
        {
            File.WriteAllText(temporary, version + Environment.NewLine);
            if (File.Exists(path)) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }

    private async Task<byte[]> DownloadAsync(Uri uri, int size, CancellationToken cancellation)
    {
        for (int hop = 0; hop < 5; hop++)
        {
            if (uri.Scheme != Uri.UriSchemeHttps || !uri.IsDefaultPort || uri.UserInfo.Length != 0
                || (uri.Host != "github.com" && uri.Host != "release-assets.githubusercontent.com"
                    && uri.Host != "objects.githubusercontent.com"))
                throw new InvalidDataException("Unexpected release download host.");

            using (var response = await client.GetAsync(uri, HttpCompletionOption.ResponseHeadersRead,
                cancellation).ConfigureAwait(false))
            {
                var code = (int)response.StatusCode;
                if (code == 301 || code == 302 || code == 303 || code == 307 || code == 308)
                {
                    if (response.Headers.Location == null)
                        throw new InvalidDataException("Missing release download location.");
                    uri = new Uri(uri, response.Headers.Location);
                    continue;
                }
                response.EnsureSuccessStatusCode();
                return await ReadBytesAsync(response.Content, size, cancellation).ConfigureAwait(false);
            }
        }
        throw new InvalidDataException("Too many release download redirects.");
    }

    private static async Task<byte[]> ReadBytesAsync(HttpContent content, int limit, CancellationToken cancellation)
    {
        if (content.Headers.ContentLength > limit)
            throw new InvalidDataException("Release response exceeded its expected size.");

        // On .NET Framework, closing the response interrupts an outstanding stream read.
        using (cancellation.Register(content.Dispose))
        using (var source = await content.ReadAsStreamAsync().ConfigureAwait(false))
        using (var result = new MemoryStream())
        {
            var buffer = new byte[64 * 1024];
            int count;
            while ((count = await source.ReadAsync(buffer, 0, buffer.Length, cancellation).ConfigureAwait(false)) > 0)
            {
                if (result.Length + count > limit)
                    throw new InvalidDataException("Release response exceeded its expected size.");
                result.Write(buffer, 0, count);
            }
            return result.ToArray();
        }
    }

    private static void ExtractPayload(byte[] bytes, Version version, string staging, CancellationToken cancellation)
    {
        var prefix = "Seanergy/versions/" + version + "/";
        long expanded = 0;
        int files = 0;
        using (var stream = new MemoryStream(bytes))
        using (var zip = new ZipArchive(stream, ZipArchiveMode.Read))
        {
            foreach (var entry in zip.Entries)
            {
                cancellation.ThrowIfCancellationRequested();
                var name = entry.FullName.Replace('\\', '/');
                if (!name.StartsWith(prefix, StringComparison.Ordinal) || name.EndsWith("/")) continue;

                var relative = name.Substring(prefix.Length);
                foreach (var segment in relative.Split('/'))
                {
                    if (!Regex.IsMatch(segment, @"\A[A-Za-z0-9_-][A-Za-z0-9_.-]*\z") || segment.EndsWith(".")
                        || Regex.IsMatch(segment, @"\A(CON|PRN|AUX|NUL|COM[0-9]|LPT[0-9])(\.|\z)",
                            RegexOptions.IgnoreCase))
                        throw new InvalidDataException("Invalid release entry path.");
                }
                if (++files > 2000 || entry.Length > MaxExtractedBytes - expanded)
                    throw new InvalidDataException("Extracted release exceeded its size limit.");

                var destination = Path.Combine(staging, relative.Replace('/', Path.DirectorySeparatorChar));
                Directory.CreateDirectory(Path.GetDirectoryName(destination));
                using (var source = entry.Open())
                using (var target = File.Open(destination, FileMode.CreateNew))
                {
                    var buffer = new byte[64 * 1024];
                    int count;
                    while ((count = source.Read(buffer, 0, buffer.Length)) > 0)
                    {
                        cancellation.ThrowIfCancellationRequested();
                        expanded += count;
                        if (expanded > MaxExtractedBytes)
                            throw new InvalidDataException("Extracted release exceeded its size limit.");
                        target.Write(buffer, 0, count);
                    }
                }
            }
        }
        foreach (var file in new[] { "AugmentLens.ps1", "augments.json",
            "AramKitUpdates.ps1", "ChampionStats.ps1", "SeanergyControls.cs", "riotgames.pem" })
        {
            if (!File.Exists(Path.Combine(staging, file)))
                throw new InvalidDataException("Release payload is missing " + file + ".");
        }
    }

    public void Dispose()
    {
        client.Dispose();
    }

    public sealed class ReleaseResponse
    {
        public string tag_name { get; set; }
        public bool draft { get; set; }
        public bool prerelease { get; set; }
        public AssetResponse[] assets { get; set; }
    }

    public sealed class AssetResponse
    {
        public string name { get; set; }
        public string state { get; set; }
        public long size { get; set; }
        public string digest { get; set; }
    }
}
