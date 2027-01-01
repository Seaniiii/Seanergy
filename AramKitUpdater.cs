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
    private const int MaxItemIconSize = 65536;
    private static readonly Uri DataDragon = new Uri("https://ddragon.leagueoflegends.com/");
    private static readonly byte[] PngSignature = { 137, 80, 78, 71, 13, 10, 26, 10 };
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
    private string itemResourcePath;
    private Dictionary<string, object> itemResources;
    private readonly Dictionary<string, string> itemVersions = new Dictionary<string, string>();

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
            object skills;
            if (detail.TryGetValue("skills", out skills) && (skills == null || skills is object[]))
                snapshot["skillOrders"] = ReadMostPlayedSkillOrders(skills as object[]);
            try
            {
                if (itemResourcePath != release.Resources)
                {
                    itemResources = await FetchAsync(release.Resources + "/ko-KR/resources/items.json", serializer, cancellation)
                        .ConfigureAwait(false);
                    itemResourcePath = release.Resources;
                }
                snapshot["itemBuilds"] = ReadItemBuilds(detail, itemResources);
                snapshot["itemBuildSchema"] = 1;
            }
            catch (HttpRequestException) { }
            catch (TaskCanceledException) { cancellation.ThrowIfCancellationRequested(); }
            catch (InvalidDataException) { }
            catch (ArgumentException) { }
            catch (InvalidOperationException) { }
            result.ChampionJson = serializer.Serialize(snapshot);
        }
        return result;
    }

    private static object[] ReadMostPlayedSkillOrders(object[] skills)
    {
        var samples = new Dictionary<string, int>();
        foreach (var row in (skills ?? new object[0]).OfType<Dictionary<string, object>>())
        {
            string order = Text(row, "order");
            int sample;
            if (!Int32.TryParse(Text(row, "sampleCount"), NumberStyles.None, CultureInfo.InvariantCulture, out sample) ||
                sample <= 0 || !Regex.IsMatch(order, @"\A[QWER](?:>[QWER]){2,3}\z")) continue;

            var keys = order.Split('>');
            if (keys.Distinct().Count() != keys.Length) continue;

            int previous;
            if (!samples.TryGetValue(order, out previous) || sample > previous) samples[order] = sample;
        }
        return samples.OrderByDescending(row => row.Value).ThenBy(row => row.Key, StringComparer.Ordinal)
            .Take(2).Select(row => new Dictionary<string, object> { { "order", row.Key }, { "sampleCount", row.Value } })
            .Cast<object>().ToArray();
    }

    internal static object[] ReadItemBuilds(Dictionary<string, object> detail, Dictionary<string, object> names)
    {
        var filtered = Child(Child(detail, "builds"), "filtered");
        object archetypes;
        if (filtered == null || !filtered.TryGetValue("archetypes", out archetypes) ||
            !(archetypes is object[]) || names == null || names.Count == 0)
            throw new InvalidDataException("Missing ARAMKit item build data.");

        bool missingItemNames = false;
        var groups = new List<List<Dictionary<string, object>>>();
        foreach (var archetype in Rows(filtered, "archetypes"))
        {
            var routes = new List<Dictionary<string, object>>();
            foreach (var profile in Rows(archetype, "profiles"))
            {
                foreach (var route in Rows(profile, "routes"))
                {
                    int sampleCount;
                    if (!Int32.TryParse(Text(route, "sampleCount"), NumberStyles.None, CultureInfo.InvariantCulture, out sampleCount) ||
                        sampleCount <= 0) continue;

                    var ids = Rows(route, "purchaseOrder").Select(item => Text(item, "id")).ToArray();
                    if (ids.Length != 3 || ids.Distinct().Count() != 3 || ids.Any(id => !IsItemId(id))) continue;
                    var items = ids.Select(id => Child(names, id)).ToArray();
                    if (items.Any(item => item == null || Text(item, "name").Length == 0))
                    {
                        missingItemNames = true;
                        continue;
                    }

                    double winRate;
                    bool hasWinRate = Double.TryParse(Text(route, "winRate"), NumberStyles.Float, CultureInfo.InvariantCulture, out winRate)
                        && winRate >= 0 && winRate <= 1;
                    var later = ReadLaterItems(route, names, ids);
                    routes.Add(new Dictionary<string, object>
                    {
                        { "archetype", Text(archetype, "key") },
                        { "sampleCount", sampleCount },
                        { "winRate", hasWinRate ? (double?)winRate : null },
                        { "items", items.Select(item => Text(item, "name")).ToArray() },
                        { "itemIds", ids },
                        { "laterItems", later.Select(item => item.Value).ToArray() },
                        { "laterItemIds", later.Select(item => item.Key).ToArray() }
                    });
                }
            }
            if (routes.Count > 0) groups.Add(routes.OrderByDescending(route => (int)route["sampleCount"]).ToList());
        }

        if (groups.Count == 0 && missingItemNames)
            throw new InvalidDataException("Missing item names for ARAMKit build routes.");

        // Show common purchase orders from distinct build styles before variants of the same style.
        return groups.Select(group => group[0]).OrderByDescending(route => (int)route["sampleCount"])
            .Concat(groups.SelectMany(group => group.Skip(1)).OrderByDescending(route => (int)route["sampleCount"]))
            .GroupBy(route => String.Join("|", (string[])route["itemIds"])).Select(group => group.First())
            .Take(3).Cast<object>().ToArray();
    }

    private static KeyValuePair<string, string>[] ReadLaterItems(Dictionary<string, object> route,
        Dictionary<string, object> names, string[] coreIds)
    {
        return Rows(route, "laterItems")
            .Select(row =>
            {
                var item = Child(row, "item");
                var id = item == null ? String.Empty : Text(item, "id");
                var metadata = Child(names, id);
                int sampleCount;
                Int32.TryParse(Text(row, "sampleCount"), NumberStyles.None, CultureInfo.InvariantCulture, out sampleCount);
                return new { Id = id, Name = metadata == null ? String.Empty : Text(metadata, "name"), SampleCount = sampleCount };
            })
            .Where(item => item.SampleCount > 0 && IsItemId(item.Id) && item.Name.Length > 0 && !coreIds.Contains(item.Id))
            .OrderByDescending(item => item.SampleCount)
            .GroupBy(item => item.Id).Select(group => group.First())
            .Take(3)
            .Select(item => new KeyValuePair<string, string>(item.Id, item.Name))
            .ToArray();
    }

    private static bool IsItemId(string id)
    {
        return Regex.IsMatch(id, @"\A[1-9][0-9]{0,6}\z");
    }

    public Task<Dictionary<string, byte[]>> ReadItemIconsAsync(string patch, string[] ids, string cacheFolder,
        CancellationToken cancellation)
    {
        // Disk reads and writes can block, even when HTTP completes from cache.
        return Task.Run(async () =>
        {
            var icons = new Dictionary<string, byte[]>();
            if (!Regex.IsMatch(patch, @"\A[0-9]{1,3}\.[0-9]{1,3}\z")) return icons;

            using (var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellation))
            {
                budget.CancelAfter(TimeSpan.FromSeconds(12));
                string version = await ResolveDataDragonVersionAsync(patch, cacheFolder, budget.Token).ConfigureAwait(false);
                if (version == null) return icons;
                var requested = ids.Where(IsItemId).Distinct().Take(18).ToArray();
                string folder = String.IsNullOrEmpty(cacheFolder) ? null : Path.Combine(cacheFolder, version);
                foreach (string id in requested)
                {
                    if (folder == null) break;
                    var image = ReadCachedIcon(Path.Combine(folder, id + ".png"));
                    if (image != null) icons[id] = image;
                }
                foreach (string id in requested)
                {
                    if (icons.ContainsKey(id)) continue;
                    if (budget.IsCancellationRequested) break;
                    try
                    {
                        var image = await DownloadIconAsync(version, "item/" + id + ".png", budget.Token).ConfigureAwait(false);
                        if (image == null) continue;
                        icons[id] = image;
                        if (folder != null) CacheIcon(folder, id + ".png", image);
                    }
                    catch (HttpRequestException) { }
                    catch (TaskCanceledException) { }
                }
            }
            cancellation.ThrowIfCancellationRequested();
            return icons;
        }, cancellation);
    }

    public Task<Dictionary<string, byte[]>> ReadSkillIconsAsync(string patch, string champion, string[] keys,
        string cacheFolder, CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            var icons = new Dictionary<string, byte[]>();
            // Aphelios levels stats with Q/W/E. His spell images represent the weapon abilities.
            if (!Regex.IsMatch(patch, @"\A[0-9]{1,3}\.[0-9]{1,3}\z") ||
                !Regex.IsMatch(champion, @"\A[A-Za-z][A-Za-z0-9]{0,39}\z") ||
                champion.Equals("Aphelios", StringComparison.OrdinalIgnoreCase)) return icons;

            using (var budget = CancellationTokenSource.CreateLinkedTokenSource(cancellation))
            {
                budget.CancelAfter(TimeSpan.FromSeconds(12));
                string version = await ResolveDataDragonVersionAsync(patch, cacheFolder, budget.Token).ConfigureAwait(false);
                if (version == null) return icons;

                var requested = keys.Where(key => key.Length == 1 && "QWER".Contains(key)).Distinct().ToArray();
                string folder = String.IsNullOrEmpty(cacheFolder) ? null : Path.Combine(cacheFolder, version, champion);
                if (folder != null)
                {
                    foreach (string key in requested)
                    {
                        var image = ReadCachedIcon(Path.Combine(folder, key + ".png"));
                        if (image != null) icons[key] = image;
                    }
                }
                if (icons.Count == requested.Length || budget.IsCancellationRequested) return icons;

                Dictionary<string, object>[] spells;
                try
                {
                    var uri = new Uri(DataDragon, "cdn/" + version + "/data/ko_KR/champion/" + champion + ".json");
                    var bundle = await FetchAsync(uri.AbsoluteUri, new JavaScriptSerializer(), budget.Token).ConfigureAwait(false);
                    spells = Rows(Child(Child(bundle, "data"), champion), "spells").ToArray();
                }
                catch (HttpRequestException) { return icons; }
                catch (TaskCanceledException) { cancellation.ThrowIfCancellationRequested(); return icons; }
                catch (InvalidDataException) { return icons; }
                catch (ArgumentException) { return icons; }
                catch (InvalidOperationException) { return icons; }

                if (spells.Length != 4) return icons;
                foreach (string key in requested)
                {
                    if (icons.ContainsKey(key)) continue;
                    if (budget.IsCancellationRequested) break;
                    var asset = Child(spells["QWER".IndexOf(key, StringComparison.Ordinal)], "image");
                    string filename = asset == null ? String.Empty : Text(asset, "full");
                    if (!Regex.IsMatch(filename, @"\A[A-Za-z0-9_]{1,100}\.png\z")) continue;
                    try
                    {
                        var image = await DownloadIconAsync(version, "spell/" + filename, budget.Token).ConfigureAwait(false);
                        if (image == null) continue;
                        icons[key] = image;
                        if (folder != null) CacheIcon(folder, key + ".png", image);
                    }
                    catch (HttpRequestException) { }
                    catch (TaskCanceledException) { }
                }
            }
            cancellation.ThrowIfCancellationRequested();
            return icons;
        }, cancellation);
    }

    private async Task<byte[]> DownloadIconAsync(string version, string asset, CancellationToken cancellation)
    {
        var uri = new Uri(DataDragon, "cdn/" + version + "/img/" + asset);
        using (var response = await client.GetAsync(uri, cancellation).ConfigureAwait(false))
        {
            if (!response.IsSuccessStatusCode) return null;
            var image = await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
            return IsValidIcon(image) ? image : null;
        }
    }

    private async Task<string> ResolveDataDragonVersionAsync(string patch, string cacheFolder, CancellationToken cancellation)
    {
        string version;
        if (itemVersions.TryGetValue(patch, out version)) return version;
        var pattern = @"\A" + Regex.Escape(patch) + @"\.[0-9]{1,5}\z";
        try
        {
            using (var response = await client.GetAsync(new Uri(DataDragon, "api/versions.json"), cancellation).ConfigureAwait(false))
            {
                response.EnsureSuccessStatusCode();
                var versions = new JavaScriptSerializer().DeserializeObject(
                    await response.Content.ReadAsStringAsync().ConfigureAwait(false)) as object[];
                version = (versions ?? new object[0]).OfType<string>()
                    .FirstOrDefault(value => Regex.IsMatch(value, pattern));
                if (version != null) itemVersions[patch] = version;
                return version;
            }
        }
        catch (HttpRequestException) { }
        catch (TaskCanceledException) { }
        catch (ArgumentException) { }
        catch (InvalidOperationException) { }

        if (String.IsNullOrEmpty(cacheFolder)) return null;
        try
        {
            return Directory.EnumerateDirectories(cacheFolder).Select(Path.GetFileName)
                .Where(value => Regex.IsMatch(value, pattern))
                .OrderByDescending(value => new Version(value)).FirstOrDefault();
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    private static bool IsValidIcon(byte[] image)
    {
        return image.Length >= 33 && image.Length <= MaxItemIconSize &&
            PngSignature.SequenceEqual(image.Take(8)) &&
            image[16] == 0 && image[17] == 0 && image[18] == 0 && image[19] > 0 && image[19] <= 128 &&
            image[20] == 0 && image[21] == 0 && image[22] == 0 && image[23] > 0 && image[23] <= 128;
    }

    private static byte[] ReadCachedIcon(string path)
    {
        try
        {
            if (new FileInfo(path).Length > MaxItemIconSize) return null;
            var image = File.ReadAllBytes(path);
            return IsValidIcon(image) ? image : null;
        }
        catch (IOException) { return null; }
        catch (UnauthorizedAccessException) { return null; }
    }

    private static void CacheIcon(string folder, string name, byte[] image)
    {
        string path = Path.Combine(folder, name);
        string temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            Directory.CreateDirectory(folder);
            File.WriteAllBytes(temporary, image);
            if (File.Exists(path)) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
        finally
        {
            try { File.Delete(temporary); }
            catch (IOException) { }
            catch (UnauthorizedAccessException) { }
        }
    }

    private static Dictionary<string, object> Child(Dictionary<string, object> parent, string key)
    {
        object value;
        return parent != null && parent.TryGetValue(key, out value) ? value as Dictionary<string, object> : null;
    }

    private static IEnumerable<Dictionary<string, object>> Rows(Dictionary<string, object> parent, string key)
    {
        object value;
        var rows = parent != null && parent.TryGetValue(key, out value) ? value as object[] : null;
        return (rows ?? new object[0]).OfType<Dictionary<string, object>>();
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
