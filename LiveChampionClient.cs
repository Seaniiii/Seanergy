using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Security;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web.Script.Serialization;

public sealed class LivePlayer
{
    public string Champion { get; private set; }
    public string RiotId { get; private set; }

    public LivePlayer(string champion, string riotId)
    {
        Champion = champion;
        RiotId = riotId;
    }
}

public sealed class LivePlayerStats
{
    private readonly IDictionary<string, object> player;
    private readonly IDictionary<string, object> champion;

    internal LivePlayerStats(IDictionary<string, object> player, IDictionary<string, object> champion)
    {
        this.player = player;
        this.champion = champion;
    }

    public double? GetValue(string name)
    {
        var fields = name == "level" || name == "currentGold" ? player : champion;
        object value;
        if (!fields.TryGetValue(name, out value) ||
            !(value is int || value is long || value is decimal || value is double))
            return null;
        double number = Convert.ToDouble(value, CultureInfo.InvariantCulture);
        return Double.IsNaN(number) || Double.IsInfinity(number) ? (double?)null : number;
    }
}

public sealed class ChampionTeamSlot
{
    public long CellId { get; private set; }
    public int ChampionId { get; private set; }
    public bool IsSelf { get; private set; }
    public long TradeId { get; private set; }

    internal ChampionTeamSlot(long cellId, int championId, bool isSelf, long tradeId)
    {
        CellId = cellId;
        ChampionId = championId;
        IsSelf = isSelf;
        TradeId = tradeId;
    }
}

public sealed class ChampionSelectCountdown
{
    private readonly long remainingMilliseconds;
    private readonly long capturedAt;
    public bool StartsGame { get; private set; }

    internal ChampionSelectCountdown(bool startsGame, long remainingMilliseconds, long capturedAt)
    {
        StartsGame = startsGame;
        this.remainingMilliseconds = remainingMilliseconds;
        this.capturedAt = capturedAt;
    }

    public long RemainingSeconds
    {
        get
        {
            double elapsed = (Stopwatch.GetTimestamp() - capturedAt) * 1000d / Stopwatch.Frequency;
            return (long)Math.Floor(Math.Max(0, remainingMilliseconds - elapsed) / 1000);
        }
    }
}

public sealed class ChampionSelectionSnapshot
{
    public int ProcessId { get; private set; }
    public long GameId { get; private set; }
    public int CurrentChampionId { get; private set; }
    public int[] Candidates { get; private set; }
    public int[] Bench { get; private set; }
    public ChampionTeamSlot[] Team { get; private set; }
    public bool HasAramPicker { get; private set; }
    public ChampionSelectCountdown Countdown { get; private set; }
    internal IDictionary<string, object> PickAction { get; private set; }

    internal ChampionSelectionSnapshot(int processId, long gameId, int current, int[] candidates,
        int[] bench, ChampionTeamSlot[] team, bool hasAramPicker, ChampionSelectCountdown countdown,
        IDictionary<string, object> pickAction)
    {
        ProcessId = processId;
        GameId = gameId;
        CurrentChampionId = current;
        Candidates = candidates;
        Bench = bench;
        Team = team;
        HasAramPicker = hasAramPicker;
        Countdown = countdown;
        PickAction = pickAction;
    }
}

public sealed class LeagueLobbyActivity
{
    public int ReadyProcessId { get; private set; }
    public ChampionSelectionSnapshot Selection { get; private set; }

    internal LeagueLobbyActivity(int readyProcessId, ChampionSelectionSnapshot selection)
    {
        ReadyProcessId = readyProcessId;
        Selection = selection;
    }
}

public sealed class LiveChampionClient : IDisposable
{
    private const string LoopbackUrl = "https://127.0.0.1:2999/liveclientdata/";
    private const string ChampionKeyPrefix = "game_character_displayname_";
    private const string ReadyCheckPath = "lol-matchmaking/v1/ready-check";
    private const string ChampSelectPath = "lol-champ-select/v1/session";
    private const string SubsetPath = "lol-lobby-team-builder/champ-select/v1/subset-champion-list";
    private readonly X509Certificate2 riotRoot;
    private readonly HttpClient client;

    public LiveChampionClient(string rootPemPath)
    {
        string pem = File.ReadAllText(rootPemPath);
        riotRoot = new X509Certificate2(Convert.FromBase64String(pem
            .Replace("-----BEGIN CERTIFICATE-----", "")
            .Replace("-----END CERTIFICATE-----", "")));
        client = CreateLocalClient(new Uri(LoopbackUrl));
    }

    private HttpClient CreateLocalClient(Uri endpoint)
    {
        var handler = new HttpClientHandler { AllowAutoRedirect = false, UseProxy = false };
        handler.ServerCertificateCustomValidationCallback = (request, certificate, chain, errors) =>
            ValidateRiotConnection(request, certificate, chain, errors, endpoint.Port);
        return new HttpClient(handler)
        {
            BaseAddress = endpoint,
            Timeout = TimeSpan.FromSeconds(3),
            MaxResponseContentBufferSize = 256 * 1024
        };
    }

    private bool ValidateRiotConnection(HttpRequestMessage request, X509Certificate2 certificate,
        X509Chain suppliedChain, SslPolicyErrors errors, int port)
    {
        if (request.RequestUri.Scheme != "https" || request.RequestUri.Host != "127.0.0.1" ||
            request.RequestUri.Port != port || certificate == null ||
            (errors & ~SslPolicyErrors.RemoteCertificateChainErrors) != SslPolicyErrors.None)
            return false;

        using (var chain = new X509Chain())
        {
            chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
            chain.ChainPolicy.VerificationFlags = X509VerificationFlags.AllowUnknownCertificateAuthority;
            chain.ChainPolicy.UrlRetrievalTimeout = TimeSpan.FromSeconds(1);
            chain.ChainPolicy.ApplicationPolicy.Add(new Oid("1.3.6.1.5.5.7.3.1"));
            chain.ChainPolicy.ExtraStore.Add(riotRoot);
            if (suppliedChain != null)
                foreach (X509ChainElement element in suppliedChain.ChainElements)
                    chain.ChainPolicy.ExtraStore.Add(element.Certificate);

            if (!chain.Build(certificate) || chain.ChainElements.Count == 0) return false;
            var root = chain.ChainElements[chain.ChainElements.Count - 1].Certificate;
            return root.RawData.SequenceEqual(riotRoot.RawData);
        }
    }

    public async Task<LivePlayer> ReadAsync(CancellationToken cancellation)
    {
        string activeName = await FetchAsync(client, "activeplayername", cancellation).ConfigureAwait(false);
        string players = await FetchAsync(client, "playerlist", cancellation).ConfigureAwait(false);
        return ResolvePlayer(activeName, players);
    }

    public async Task<LivePlayerStats> ReadStatsAsync(CancellationToken cancellation)
    {
        string json = await FetchAsync(client, "activeplayer", cancellation).ConfigureAwait(false);
        return ParseActivePlayerStats(json);
    }

    public static LivePlayerStats ParseActivePlayerStats(string json)
    {
        var player = new JavaScriptSerializer().DeserializeObject(json) as IDictionary<string, object>;
        object stats;
        if (player == null || !player.TryGetValue("championStats", out stats)) return null;
        var champion = stats as IDictionary<string, object>;
        return champion == null || champion.Count == 0 ? null : new LivePlayerStats(player, champion);
    }

    public Task<string> ReadLobbyAsync(CancellationToken cancellation)
    {
        return Task.Run(() => ReadLobbyCoreAsync(cancellation), cancellation);
    }

    private async Task<string> ReadLobbyCoreAsync(CancellationToken cancellation)
    {
        int processId;
        using (var lobby = OpenLobbyClient(cancellation, out processId))
        {
            if (lobby == null) return null;
            var profile = await FetchAsync(lobby, "lol-summoner/v1/current-summoner", cancellation).ConfigureAwait(false);
            return ReadLobbyRiotId(profile);
        }
    }

    public Task<LeagueLobbyActivity> ReadLobbyActivityAsync(CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            int processId;
            using (var lobby = OpenLobbyClient(cancellation, out processId))
            {
                if (lobby == null) return new LeagueLobbyActivity(0, null);
                string phase = await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false);
                if (phase == "ChampSelect")
                    return new LeagueLobbyActivity(0, await ReadChampionSelectionAsync(lobby, processId, cancellation).ConfigureAwait(false));
                bool ready = phase == "ReadyCheck" && await IsReadyCheckPendingAsync(lobby, cancellation).ConfigureAwait(false);
                return new LeagueLobbyActivity(ready ? processId : 0, null);
            }
        }, cancellation);
    }

    public Task<bool> RespondToReadyCheckAsync(int expectedProcessId, bool accept, CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            int processId;
            using (var lobby = OpenLobbyClient(cancellation, out processId))
            {
                if (lobby == null || processId != expectedProcessId ||
                    await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false) != "ReadyCheck" ||
                    !await IsReadyCheckPendingAsync(lobby, cancellation).ConfigureAwait(false))
                    return false;

                string path = ReadyCheckPath + (accept ? "/accept" : "/decline");
                using (var body = new StringContent("{}", Encoding.UTF8, "application/json"))
                using (var response = await lobby.PostAsync(path, body, cancellation).ConfigureAwait(false))
                {
                    response.EnsureSuccessStatusCode();
                    return true;
                }
            }
        }, cancellation);
    }

    public Task<bool> ChooseChampionAsync(int expectedProcessId, long gameId, int championId, bool fromBench, CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            if (expectedProcessId <= 0 || gameId <= 0 || championId <= 0) return false;
            int processId;
            using (var lobby = OpenLobbyClient(cancellation, out processId))
            {
                if (lobby == null || processId != expectedProcessId ||
                    await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false) != "ChampSelect")
                    return false;

                var selection = await ReadChampionSelectionAsync(lobby, processId, cancellation).ConfigureAwait(false);
                if (selection == null || selection.GameId != gameId) return false;

                var method = HttpMethod.Post;
                string path;
                string body = "{}";
                if (fromBench)
                {
                    if (!selection.Bench.Contains(championId) || selection.CurrentChampionId <= 0 ||
                        selection.Candidates.Length > 0) return false;
                    path = ChampSelectPath + "/bench/swap/" + championId.ToString(CultureInfo.InvariantCulture);
                }
                else
                {
                    if (!selection.Candidates.Contains(championId) || selection.PickAction == null) return false;
                    var action = new Dictionary<string, object>(selection.PickAction);
                    action["championId"] = championId;
                    action["completed"] = true;
                    method = new HttpMethod("PATCH");
                    path = ChampSelectPath + "/actions/" + Number(action, "id").ToString(CultureInfo.InvariantCulture);
                    body = new JavaScriptSerializer().Serialize(action);
                }

                using (var request = new HttpRequestMessage(method, path))
                {
                    request.Content = new StringContent(body, Encoding.UTF8, "application/json");
                    using (var response = await lobby.SendAsync(request, cancellation).ConfigureAwait(false))
                    {
                        response.EnsureSuccessStatusCode();
                        return true;
                    }
                }
            }
        }, cancellation);
    }

    public Task<bool> RequestChampionTradeAsync(ChampionSelectionSnapshot expected, ChampionTeamSlot target,
        CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            if (expected == null || expected.GameId <= 0 || expected.CurrentChampionId <= 0 ||
                target == null || target.IsSelf || target.ChampionId <= 0 || target.TradeId < 0) return false;
            int processId;
            using (var lobby = OpenLobbyClient(cancellation, out processId))
            {
                if (lobby == null || processId != expected.ProcessId ||
                    await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false) != "ChampSelect")
                    return false;

                var selection = await ReadChampionSelectionAsync(lobby, processId, cancellation).ConfigureAwait(false);
                if (selection == null || selection.GameId != expected.GameId ||
                    selection.CurrentChampionId != expected.CurrentChampionId) return false;
                var slot = selection.Team.FirstOrDefault(player => player.CellId == target.CellId);
                if (slot == null || slot.IsSelf || slot.ChampionId != target.ChampionId || slot.TradeId != target.TradeId)
                    return false;

                string path = ChampSelectPath + "/champion-swaps/" + slot.TradeId.ToString(CultureInfo.InvariantCulture) + "/request";
                using (var response = await lobby.PostAsync(path, null, cancellation).ConfigureAwait(false))
                {
                    response.EnsureSuccessStatusCode();
                    return true;
                }
            }
        }, cancellation);
    }

    private static async Task<string> ReadGameflowPhaseAsync(HttpClient lobby, CancellationToken cancellation)
    {
        string json = await FetchAsync(lobby, "lol-gameflow/v1/gameflow-phase", cancellation).ConfigureAwait(false);
        return new JavaScriptSerializer().DeserializeObject(json) as string;
    }

    private static async Task<ChampionSelectionSnapshot> ReadChampionSelectionAsync(HttpClient lobby, int processId,
        CancellationToken cancellation)
    {
        var serializer = new JavaScriptSerializer();
        var sessionJson = await FetchOptionalAsync(lobby, ChampSelectPath, cancellation).ConfigureAwait(false);
        long capturedAt = Stopwatch.GetTimestamp();
        long receivedAtUtcMs = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        var session = sessionJson == null ? null : serializer.DeserializeObject(sessionJson) as IDictionary<string, object>;
        if (session == null || !session.ContainsKey("localPlayerCellId")) return null;
        long cell = Number(session, "localPlayerCellId");
        if (cell < 0) return null;
        var team = Items(session, "myTeam").OfType<IDictionary<string, object>>()
            .Where(player => Number(player, "cellId") >= 0).ToArray();
        var me = team.FirstOrDefault(player => Number(player, "cellId") == cell);
        if (me == null) return null;

        var pick = Items(session, "actions").OfType<object[]>().SelectMany(group => group)
            .OfType<IDictionary<string, object>>().FirstOrDefault(action =>
                action.ContainsKey("actorCellId") && Number(action, "actorCellId") == cell &&
                Number(action, "id") >= 0 && action.ContainsKey("id") && Field(action, "type") == "pick" &&
                IsTrue(action, "isInProgress") && !IsTrue(action, "completed"));

        var candidates = new int[0];
        if (pick != null)
        {
            string subsetJson = await FetchOptionalAsync(lobby, SubsetPath, cancellation).ConfigureAwait(false);
            var subset = subsetJson == null ? null : serializer.DeserializeObject(subsetJson) as object[];
            if (subset != null) candidates = ChampionIds(subset.Select(AsNumber));
        }

        var bench = new int[0];
        bool benchEnabled = IsTrue(session, "benchEnabled");
        if (benchEnabled)
        {
            bench = ChampionIds(Items(session, "benchChampions").OfType<IDictionary<string, object>>()
                .Select(champion => Number(champion, "championId")));
            if (bench.Length == 0) bench = ChampionIds(Items(session, "benchChampionIds").Select(AsNumber));
        }
        var trades = Items(session, "trades").OfType<IDictionary<string, object>>().ToArray();
        int currentChampionId = (int)Number(me, "championId");
        bool canTrade = currentChampionId > 0 && candidates.Length == 0 &&
            !trades.Any(trade => Field(trade, "state") == "SENT" || Field(trade, "state") == "RECEIVED");
        var slots = team.Select(player =>
        {
            long playerCell = Number(player, "cellId");
            long champion = Number(player, "championId");
            int championId = champion > 0 && champion <= Int32.MaxValue ? (int)champion : 0;
            var trade = canTrade && playerCell != cell && championId > 0 ? trades.FirstOrDefault(entry =>
                Number(entry, "cellId") == playerCell && Number(entry, "id") >= 0 && Field(entry, "state") == "AVAILABLE") : null;
            return new ChampionTeamSlot(playerCell, championId, playerCell == cell, trade == null ? -1 : Number(trade, "id"));
        }).OrderBy(slot => slot.CellId).ToArray();
        return new ChampionSelectionSnapshot(processId, Number(session, "gameId"), currentChampionId,
            candidates, bench, slots, benchEnabled || candidates.Length > 0,
            ReadChampSelectCountdown(session, capturedAt, receivedAtUtcMs), pick);
    }

    private static ChampionSelectCountdown ReadChampSelectCountdown(IDictionary<string, object> session,
        long capturedAt, long receivedAtUtcMs)
    {
        object value;
        var timer = session.TryGetValue("timer", out value) ? value as IDictionary<string, object> : null;
        if (timer == null || IsTrue(timer, "isInfinite")) return null;
        string phase = Field(timer, "phase");
        if (phase != "BAN_PICK" && phase != "PLANNING" && phase != "FINALIZATION") return null;
        if (!timer.TryGetValue("adjustedTimeLeftInPhase", out value) && !timer.TryGetValue("timeLeftInPhase", out value))
            return null;

        long milliseconds;
        if (!Int64.TryParse(Convert.ToString(value, CultureInfo.InvariantCulture), NumberStyles.Integer,
            CultureInfo.InvariantCulture, out milliseconds))
            return null;

        // The client timestamps the timer when it computes the remaining time.
        long sampledAtUtcMs = Number(timer, "internalNowInEpochMs");
        if (sampledAtUtcMs > 0) milliseconds -= receivedAtUtcMs - sampledAtUtcMs;
        return new ChampionSelectCountdown(phase == "FINALIZATION", milliseconds, capturedAt);
    }

    private static int[] ChampionIds(IEnumerable<long> ids)
    {
        return ids.Where(id => id > 0 && id <= Int32.MaxValue).Select(id => (int)id).Distinct().ToArray();
    }

    private static object[] Items(IDictionary<string, object> data, string name)
    {
        object value;
        return data.TryGetValue(name, out value) ? value as object[] ?? new object[0] : new object[0];
    }

    private static long Number(IDictionary<string, object> data, string name)
    {
        object value;
        return data.TryGetValue(name, out value) ? AsNumber(value) : -1;
    }

    private static long AsNumber(object value)
    {
        long number;
        return Int64.TryParse(Convert.ToString(value, CultureInfo.InvariantCulture), NumberStyles.Integer,
            CultureInfo.InvariantCulture, out number) ? number : -1;
    }

    private static bool IsTrue(IDictionary<string, object> data, string name)
    {
        object value;
        return data.TryGetValue(name, out value) && value is bool && (bool)value;
    }

    private static async Task<bool> IsReadyCheckPendingAsync(HttpClient lobby, CancellationToken cancellation)
    {
        var serializer = new JavaScriptSerializer();
        string json = await FetchOptionalAsync(lobby, ReadyCheckPath, cancellation).ConfigureAwait(false);
        var check = json == null ? null : serializer.DeserializeObject(json) as IDictionary<string, object>;
        return check != null && Field(check, "state") == "InProgress" && Field(check, "playerResponse") == "None";
    }

    private static async Task<string> FetchOptionalAsync(HttpClient lobby, string path, CancellationToken cancellation)
    {
        using (var response = await lobby.GetAsync(path, cancellation).ConfigureAwait(false))
        {
            if (response.StatusCode == HttpStatusCode.NotFound)
                return null;
            response.EnsureSuccessStatusCode();
            return await response.Content.ReadAsStringAsync().ConfigureAwait(false);
        }
    }

    private HttpClient OpenLobbyClient(CancellationToken cancellation, out int processId)
    {
        processId = 0;
        var processes = Process.GetProcessesByName("LeagueClient");
        try
        {
            if (processes.Length == 0) return null;
            var activePids = new HashSet<string>(processes.Select(process => process.Id.ToString(CultureInfo.InvariantCulture)));
            foreach (string install in GetLeagueInstallFolders())
            {
                cancellation.ThrowIfCancellationRequested();
                string[] fields;
                try
                {
                    var lockfile = Path.Combine(install, "lockfile");
                    using (var stream = File.Open(lockfile, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
                    using (var reader = new StreamReader(stream))
                        fields = reader.ReadToEnd().Trim().Split(':');
                }
                catch (IOException) { continue; }
                catch (UnauthorizedAccessException) { continue; }

                int port;
                if (fields.Length != 5 || fields[0] != "LeagueClient" || !activePids.Contains(fields[1]) ||
                    !Int32.TryParse(fields[2], NumberStyles.None, CultureInfo.InvariantCulture, out port) ||
                    port < 1 || port > 65535 || String.IsNullOrEmpty(fields[3]) || fields[4] != "https")
                    continue;

                var url = new Uri("https://127.0.0.1:" + port.ToString(CultureInfo.InvariantCulture) + "/");
                var lobby = CreateLocalClient(url);
                string credentials = Convert.ToBase64String(Encoding.UTF8.GetBytes("riot:" + fields[3]));
                lobby.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Basic", credentials);
                processId = Int32.Parse(fields[1], CultureInfo.InvariantCulture);
                return lobby;
            }
            return null;
        }
        finally
        {
            foreach (var process in processes) process.Dispose();
        }
    }

    private static IEnumerable<string> GetLeagueInstallFolders()
    {
        var config = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
            "Riot Games", "RiotClientInstalls.json");
        if (!File.Exists(config)) yield break;

        var installs = new JavaScriptSerializer().DeserializeObject(File.ReadAllText(config)) as IDictionary<string, object>;
        object associatedClients;
        if (installs == null || !installs.TryGetValue("associated_client", out associatedClients)) yield break;
        var associations = associatedClients as IDictionary<string, object>;
        if (associations == null) yield break;

        foreach (string path in associations.Keys)
        {
            if (Path.IsPathRooted(path) && File.Exists(Path.Combine(path, "LeagueClient.exe")))
                yield return path;
        }
    }

    private static async Task<string> FetchAsync(HttpClient connection, string resource, CancellationToken cancellation)
    {
        using (var response = await connection.GetAsync(resource, cancellation).ConfigureAwait(false))
        {
            response.EnsureSuccessStatusCode();
            return await response.Content.ReadAsStringAsync().ConfigureAwait(false);
        }
    }

    public static string ResolveChampion(string activeNameJson, string playersJson)
    {
        var player = ResolvePlayer(activeNameJson, playersJson);
        return player == null ? null : player.Champion;
    }

    public static string ReadLobbyRiotId(string profileJson)
    {
        var profile = new JavaScriptSerializer().DeserializeObject(profileJson) as IDictionary<string, object>;
        return profile == null ? null : FormatRiotId(Field(profile, "gameName"), Field(profile, "tagLine"));
    }

    public static LivePlayer ResolvePlayer(string activeNameJson, string playersJson)
    {
        var serializer = new JavaScriptSerializer();
        var activeName = serializer.DeserializeObject(activeNameJson) as string;
        var players = serializer.DeserializeObject(playersJson) as object[];
        if (String.IsNullOrWhiteSpace(activeName) || players == null) return null;

        IDictionary<string, object> match = null;
        string riotId = null;
        foreach (object player in players)
        {
            var fields = player as IDictionary<string, object>;
            if (fields == null) continue;
            string playerRiotId = Field(fields, "riotId");
            if (String.IsNullOrWhiteSpace(playerRiotId))
                playerRiotId = FormatRiotId(Field(fields, "riotIdGameName"), Field(fields, "riotIdTagLine"));
            if (!String.Equals(activeName, playerRiotId, StringComparison.OrdinalIgnoreCase) &&
                !String.Equals(activeName, Field(fields, "summonerName"), StringComparison.OrdinalIgnoreCase))
                continue;
            if (match != null) return null;
            match = fields;
            riotId = playerRiotId;
        }
        if (match == null) return null;

        if (String.IsNullOrWhiteSpace(riotId) && activeName.IndexOf('#') > 0)
            riotId = activeName;

        string champion = Field(match, "championName");
        string rawName = Field(match, "rawChampionName");
        if (rawName != null && rawName.StartsWith(ChampionKeyPrefix, StringComparison.OrdinalIgnoreCase) &&
            rawName.Length > ChampionKeyPrefix.Length)
            champion = rawName.Substring(ChampionKeyPrefix.Length);
        return new LivePlayer(champion, riotId);
    }

    private static string FormatRiotId(string name, string tag)
    {
        return String.IsNullOrWhiteSpace(name) || String.IsNullOrWhiteSpace(tag) ? null : name + "#" + tag;
    }

    private static string Field(IDictionary<string, object> fields, string name)
    {
        object value;
        return fields.TryGetValue(name, out value) ? value as string : null;
    }

    public void Dispose()
    {
        client.Dispose();
        riotRoot.Dispose();
    }
}
