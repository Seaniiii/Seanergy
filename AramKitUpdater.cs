using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

public sealed class AramKitDownload
{
    public string CatalogJson { get; internal set; }
    public string ChampionJson { get; internal set; }
}

public sealed class AramKitUpdater : IDisposable
{
    private const int MaxJsonSize = 8 * 1024 * 1024;
    private readonly HttpClient client = new HttpClient(new HttpClientHandler
    {
        AllowAutoRedirect = false,
        AutomaticDecompression = DecompressionMethods.GZip | DecompressionMethods.Deflate
    })
    {
        BaseAddress = new Uri("https://data.aramkit.com/"),
        Timeout = TimeSpan.FromSeconds(8),
        MaxResponseContentBufferSize = MaxJsonSize
    };

    private sealed class Release
    {
        public string Patch;
        public string Path;
        public string Resources;
        public long Build;
        public long AllMatches;
    }

    private Release release;
    private DateTime nextManifestCheck;

    public async Task<AramKitDownload> CheckAsync(string championId, string catalogRevision,
        string championRevision, CancellationToken cancellation)
    {
        if (!String.IsNullOrEmpty(championId) && !Regex.IsMatch(championId, @"\A[1-9]\d{0,4}\z"))
            throw new ArgumentException("Invalid champion ID.");

        var serializer = new JavaScriptSerializer { MaxJsonLength = MaxJsonSize };
        if (release == null || DateTime.UtcNow >= nextManifestCheck)
        {
            var manifest = await FetchAsync("data/versions.json", serializer, cancellation).ConfigureAwait(false);
            release = ReadRelease(manifest);
            nextManifestCheck = DateTime.UtcNow.AddHours(6);
        }

        var result = new AramKitDownload();
        string stats = release.Path + "/stats/all/";
        if (catalogRevision != release.Path)
        {
            var rankings = await FetchAsync(stats + "augment-rankings.json", serializer, cancellation).ConfigureAwait(false);
            var names = await FetchAsync(release.Resources + "/ko-KR/resources/augments.json", serializer, cancellation).ConfigureAwait(false);
            var snapshot = Snapshot();
            snapshot["rows"] = ReadRows(rankings);
            snapshot["names"] = ReadNames(names);
            try
            {
                var champions = await FetchAsync(stats + "champion-rankings.json", serializer, cancellation).ConfigureAwait(false);
                snapshot["championRanks"] = ReadChampionRanks(champions);
            }
            catch (HttpRequestException) { }
            catch (TaskCanceledException) { cancellation.ThrowIfCancellationRequested(); }
            catch (InvalidDataException) { }
            result.CatalogJson = serializer.Serialize(snapshot);
        }
        if (!String.IsNullOrEmpty(championId) && championRevision != release.Path)
        {
            var detail = await FetchAsync(stats + "champion-details/" + championId + ".json", serializer, cancellation).ConfigureAwait(false);
            if (Text(Object(detail["champion"]), "id") != championId)
                throw new InvalidDataException("Unexpected champion in ARAMKit data.");
            var snapshot = Snapshot();
            snapshot["championId"] = championId;
            snapshot["rows"] = ReadRows(Object(detail["augments"]));
            result.ChampionJson = serializer.Serialize(snapshot);
        }
        return result;
    }

    private Dictionary<string, object> Snapshot()
    {
        var snapshot = new Dictionary<string, object>
        {
            { "source", "ARAMKit" }, { "patch", release.Patch }, { "revision", release.Path }, { "build", release.Build }
        };
        if (release.AllMatches > 0) snapshot["allMatches"] = release.AllMatches;
        return snapshot;
    }

    private async Task<Dictionary<string, object>> FetchAsync(string path, JavaScriptSerializer serializer,
        CancellationToken cancellation)
    {
        using (var response = await client.GetAsync(path, cancellation).ConfigureAwait(false))
        {
            response.EnsureSuccessStatusCode();
            return Object(serializer.DeserializeObject(await response.Content.ReadAsStringAsync().ConfigureAwait(false)));
        }
    }

    private static Release ReadRelease(Dictionary<string, object> manifest)
    {
        var latest = Text(manifest, "latest");
        var versions = (object[])manifest["versions"];
        var current = versions.Select(Object).FirstOrDefault(item => Text(item, "version") == latest);
        if (current == null || !Regex.IsMatch(latest, @"\A\d{1,3}\.\d{1,3}\z"))
            throw new InvalidDataException("No current ARAMKit release.");
        var path = Text(current, "dataPath");
        var resources = Text(current, "resourcePath");
        var build = Convert.ToInt64(current["buildTimeUnixMs"], CultureInfo.InvariantCulture);
        var patch = Regex.Escape(latest);
        if (!Regex.IsMatch(path, @"\Adata/" + patch + @"-\d{8}-[a-f0-9]{6,64}\z") ||
            !Regex.IsMatch(resources, @"\Aresources/" + patch + @"-[a-f0-9]{6,64}\z") || build <= 0)
            throw new InvalidDataException("Invalid ARAMKit release.");

        long allMatches;
        Int64.TryParse(Text(current, "allMatches"), NumberStyles.None, CultureInfo.InvariantCulture, out allMatches);
        return new Release { Patch = latest, Path = path, Resources = resources, Build = build, AllMatches = allMatches };
    }

    private static List<Dictionary<string, object>> ReadRows(Dictionary<string, object> source)
    {
        var rows = new List<Dictionary<string, object>>();
        var ids = new HashSet<string>();
        foreach (var item in (object[])source["all"])
        {
            var row = Object(item);
            var id = Text(row, "id");
            var sample = Convert.ToInt32(row["sampleCount"], CultureInfo.InvariantCulture);
            var win = Convert.ToDouble(row["winRate"], CultureInfo.InvariantCulture);
            var pick = Convert.ToDouble(row["pickRate"], CultureInfo.InvariantCulture);
            if (!Regex.IsMatch(id, @"\A[1-9]\d{0,9}\z") || !ids.Add(id) ||
                sample <= 0 || !(win >= 0 && win <= 1) || !(pick >= 0 && pick <= 1))
                throw new InvalidDataException("Invalid ARAMKit augment statistics.");
            rows.Add(new Dictionary<string, object>
            {
                { "id", id }, { "sampleCount", sample }, { "winRate", win }, { "pickRate", pick }
            });
        }
        if (rows.Count == 0 || rows.Count > 1500) throw new InvalidDataException("Missing ARAMKit augment statistics.");
        return rows;
    }

    private static List<Dictionary<string, object>> ReadChampionRanks(Dictionary<string, object> source)
    {
        object items;
        var rawRows = source.TryGetValue("rows", out items) ? items as object[] : null;
        if (rawRows == null || rawRows.Length == 0 || rawRows.Length > 600)
            throw new InvalidDataException("Invalid ARAMKit champion standings.");
        var rows = new List<Dictionary<string, object>>(rawRows.Length);
        var ids = new HashSet<string>();
        foreach (var item in rawRows)
        {
            var row = Object(item);
            var id = Text(row, "id");
            int rank;
            int games;
            double winRate;
            if (!Regex.IsMatch(id, @"\A[1-9]\d{0,4}\z") || !ids.Add(id) ||
                !Int32.TryParse(Text(row, "rank"), NumberStyles.None, CultureInfo.InvariantCulture, out rank) ||
                rank < 1 || rank > rawRows.Length ||
                !Int32.TryParse(Text(row, "sampleCount"), NumberStyles.None, CultureInfo.InvariantCulture, out games) ||
                games < 1 ||
                !Double.TryParse(Text(row, "winRate"), NumberStyles.Float, CultureInfo.InvariantCulture, out winRate) ||
                !(winRate >= 0 && winRate <= 1))
                throw new InvalidDataException("Invalid ARAMKit champion statistics.");
            rows.Add(new Dictionary<string, object>
            {
                { "id", id }, { "rank", rank }, { "sampleCount", games }, { "winRate", winRate }
            });
        }
        return rows;
    }

    private static Dictionary<string, object> ReadNames(Dictionary<string, object> source)
    {
        var names = new Dictionary<string, object>();
        foreach (var item in source)
        {
            if (!Regex.IsMatch(item.Key, @"\A[1-9]\d{0,9}\z")) continue;
            var row = Object(item.Value);
            var name = Text(row, "name");
            var rarity = Text(row, "rarity");
            if (name.Length == 0 || (rarity != "prismatic" && rarity != "gold" && rarity != "silver")) continue;
            var entry = new Dictionary<string, object>
            {
                { "name", name }, { "rarity", rarity }, { "slug", Text(row, "slug") }
            };
            var icon = Text(row, "icon");
            if (Regex.IsMatch(icon, @"\Aassets/augment/[1-9]\d*-[a-f0-9]+\.webp\z")) entry["icon"] = icon;
            names[item.Key] = entry;
        }
        if (names.Count < 30 || names.Count > 1500) throw new InvalidDataException("Missing ARAMKit localized augments.");
        return names;
    }

    private static Dictionary<string, object> Object(object value)
    {
        var item = value as Dictionary<string, object>;
        if (item == null) throw new InvalidDataException("Invalid ARAMKit JSON object.");
        return item;
    }

    private static string Text(Dictionary<string, object> fields, string key)
    {
        object value;
        return fields.TryGetValue(key, out value) ? Convert.ToString(value, CultureInfo.InvariantCulture) : String.Empty;
    }

    public void Dispose() { client.Dispose(); }
}
