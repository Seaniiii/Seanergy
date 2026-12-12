using System;
using System.Collections.Concurrent;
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
using System.Text.RegularExpressions;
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

    internal string ActiveName
    {
        get
        {
            return LiveChampionClient.PlayerRiotId(player) ?? LiveChampionClient.Field(player, "summonerName");
        }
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

public sealed class LiveMatchPlayer
{
    public string Team { get; private set; }
    public string Champion { get; private set; }
    public string DisplayName { get; private set; }
    public bool IsSelf { get; private set; }

    internal LiveMatchPlayer(string team, string champion, string displayName, bool isSelf)
    {
        Team = team;
        Champion = champion;
        DisplayName = displayName;
        IsSelf = isSelf;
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
    public int Spell1Id { get; private set; }
    public int Spell2Id { get; private set; }
    public bool CanChooseSpells { get { return Spell1Id > 0 && Spell2Id > 0 && Spell1Id != Spell2Id; } }
    internal IDictionary<string, object> PickAction { get; private set; }

    internal ChampionSelectionSnapshot(int processId, long gameId, int current, int[] candidates,
        int[] bench, ChampionTeamSlot[] team, bool hasAramPicker, ChampionSelectCountdown countdown,
        IDictionary<string, object> pickAction, int spell1Id = 0, int spell2Id = 0)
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
        Spell1Id = spell1Id;
        Spell2Id = spell2Id;
    }
}

public sealed class SummonerSpellOption
{
    public int Id { get; private set; }
    public string Name { get; private set; }
    public byte[] IconPng { get; internal set; }
    internal string IconPath { get; private set; }

    internal SummonerSpellOption(int id, string name, string iconPath)
    {
        Id = id;
        Name = name;
        IconPath = iconPath;
    }

    public override string ToString() { return Name; }
}

public sealed class MatchmakingLobby
{
    internal int ProcessId { get; private set; }
    internal string PartyId { get; private set; }
    internal long QueueId { get; private set; }
    internal bool CanStartActivity { get; private set; }
    public int MemberCount { get; private set; }
    public string AutoStartKey { get; private set; }

    internal MatchmakingLobby(int processId, string partyId, long queueId, bool canStartActivity, int memberCount)
    {
        ProcessId = processId;
        PartyId = partyId;
        QueueId = queueId;
        CanStartActivity = canStartActivity;
        MemberCount = memberCount;
        var key = String.Format(CultureInfo.InvariantCulture, "{0}:{1}:{2}", processId, queueId, partyId);
        using (var sha = SHA256.Create())
            AutoStartKey = BitConverter.ToString(sha.ComputeHash(Encoding.UTF8.GetBytes(key))).Replace("-", "");
    }

    public bool IsSameLobby(MatchmakingLobby other)
    {
        return other != null && ProcessId == other.ProcessId && PartyId == other.PartyId && QueueId == other.QueueId;
    }
}

public sealed class LeagueLobbyActivity
{
    public int ReadyProcessId { get; private set; }
    public ChampionSelectionSnapshot Selection { get; private set; }
    public MatchmakingLobby Lobby { get; private set; }
    public MatchmakingLobby StartableLobby { get { return Lobby != null && Lobby.CanStartActivity ? Lobby : null; } }
    public MatchmakingLobby StoppableLobby { get; private set; }
    public bool IsSearching { get; private set; }
    public bool IsClientRunning { get; private set; }
    public bool IsPostGame { get; private set; }
    public bool IsChampionSelect { get; private set; }

    internal LeagueLobbyActivity(int readyProcessId, ChampionSelectionSnapshot selection,
        MatchmakingLobby lobby = null, MatchmakingLobby stoppableLobby = null,
        bool isSearching = false, bool isClientRunning = true, bool isPostGame = false, bool isChampionSelect = false)
    {
        ReadyProcessId = readyProcessId;
        Selection = selection;
        Lobby = lobby;
        StoppableLobby = stoppableLobby;
        IsSearching = isSearching;
        IsClientRunning = isClientRunning;
        IsPostGame = isPostGame;
        IsChampionSelect = isChampionSelect;
    }
}

public sealed class LiveChampionClient : IDisposable
{
    private const string LoopbackUrl = "https://127.0.0.1:2999/liveclientdata/";
    private const string ChampionKeyPrefix = "game_character_displayname_";
    private const string LobbyPath = "lol-lobby/v2/lobby";
    private const string MatchmakingSearchPath = LobbyPath + "/matchmaking/search";
    private const string ReadyCheckPath = "lol-matchmaking/v1/ready-check";
    private const string ChampSelectPath = "lol-champ-select/v1/session";
    private const string GameflowSessionPath = "lol-gameflow/v1/session";
    private const string SpellCatalogPath = "lol-game-data/assets/v1/summoner-spells.json";
    private const string SubsetPath = "lol-lobby-team-builder/champ-select/v1/subset-champion-list";
    private static readonly Regex SpellIconPath = new Regex(
        @"\A/lol-game-data/assets/(?:[a-z0-9_-]+/)*[a-z0-9_.-]+\.png\z",
        RegexOptions.IgnoreCase | RegexOptions.CultureInvariant);
    private static readonly byte[] PngSignature = { 137, 80, 78, 71, 13, 10, 26, 10 };
    private readonly ConcurrentDictionary<string, byte[]> spellIcons = new ConcurrentDictionary<string, byte[]>();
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

    public async Task<LiveMatchPlayer[]> ReadTeamsAsync(LivePlayerStats activePlayer, CancellationToken cancellation)
    {
        string json = await FetchAsync(client, "playerlist", cancellation).ConfigureAwait(false);
        return ResolveMatchPlayers(json, activePlayer.ActiveName);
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
                if (lobby == null) return new LeagueLobbyActivity(0, null, isClientRunning: IsLeagueClientRunning());
                string phase = await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false);
                if (phase == "ChampSelect")
                    return new LeagueLobbyActivity(0, await ReadChampionSelectionAsync(lobby, processId, cancellation).ConfigureAwait(false),
                        isChampionSelect: true);
                if (phase == "Lobby")
                    return new LeagueLobbyActivity(0, null, await ReadMatchmakingLobbyAsync(lobby, processId, false, cancellation).ConfigureAwait(false));
                if (phase == "Matchmaking")
                    return new LeagueLobbyActivity(0, null,
                        stoppableLobby: await ReadMatchmakingLobbyAsync(lobby, processId, false, cancellation).ConfigureAwait(false),
                        isSearching: true);
                bool ready = phase == "ReadyCheck" && await IsReadyCheckPendingAsync(lobby, cancellation).ConfigureAwait(false);
                return new LeagueLobbyActivity(ready ? processId : 0, null, isPostGame:
                    phase == "WaitingForStats" || phase == "PreEndOfGame" || phase == "EndOfGame");
            }
        }, cancellation);
    }

    public static bool IsLeagueClientRunning()
    {
        var processes = Process.GetProcessesByName("LeagueClient");
        try { return processes.Length > 0; }
        finally { foreach (var process in processes) process.Dispose(); }
    }

    public static bool StartLeague()
    {
        if (IsLeagueClientRunning()) return false;
        string launcher = FindLeagueLauncher(ReadLeagueInstallAssociations());
        if (launcher == null) return false;
        var start = new ProcessStartInfo(launcher, "--launch-product=league_of_legends --launch-patchline=live")
        {
            WorkingDirectory = Path.GetDirectoryName(launcher),
            UseShellExecute = false
        };
        using (var process = Process.Start(start)) return process != null;
    }

    public Task<bool> StartMatchmakingAsync(MatchmakingLobby expected, CancellationToken cancellation)
    {
        return ChangeMatchmakingSearchAsync(expected, true, 0, cancellation);
    }

    public Task<bool> StartPartyMatchmakingAsync(MatchmakingLobby expected, int targetMemberCount, CancellationToken cancellation)
    {
        if (targetMemberCount < 1 || targetMemberCount > 3) return Task.FromResult(false);
        return ChangeMatchmakingSearchAsync(expected, true, targetMemberCount, cancellation);
    }

    public Task<bool> StopMatchmakingAsync(MatchmakingLobby expected, CancellationToken cancellation)
    {
        return ChangeMatchmakingSearchAsync(expected, false, 0, cancellation);
    }

    private Task<bool> ChangeMatchmakingSearchAsync(MatchmakingLobby expected, bool start, int targetMemberCount,
        CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            if (expected == null) return false;
            int processId;
            using (var lobby = OpenLobbyClient(cancellation, out processId))
            {
                if (lobby == null || processId != expected.ProcessId ||
                    await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false) != (start ? "Lobby" : "Matchmaking"))
                    return false;

                var current = await ReadMatchmakingLobbyAsync(lobby, processId, start, cancellation).ConfigureAwait(false);
                if (!expected.IsSameLobby(current) || (targetMemberCount > 0 && current.MemberCount != targetMemberCount))
                    return false;

                using (var request = new HttpRequestMessage(start ? HttpMethod.Post : HttpMethod.Delete, MatchmakingSearchPath))
                using (var response = await lobby.SendAsync(request, cancellation).ConfigureAwait(false))
                {
                    response.EnsureSuccessStatusCode();
                    return true;
                }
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

    public Task<SummonerSpellOption[]> ReadSummonerSpellsAsync(ChampionSelectionSnapshot expected,
        CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            int processId;
            using (var lobby = OpenLobbyClient(cancellation, out processId))
            {
                if (lobby == null || processId != expected.ProcessId) return new SummonerSpellOption[0];
                string mode = await ReadSummonerSpellModeAsync(lobby, expected.GameId, cancellation).ConfigureAwait(false);
                if (String.IsNullOrWhiteSpace(mode)) return new SummonerSpellOption[0];
                string json = await FetchOptionalAsync(lobby, SpellCatalogPath, cancellation).ConfigureAwait(false);
                var spells = ParseSummonerSpells(json, mode);
                await Task.WhenAll(spells.Select(spell => LoadSummonerSpellIconAsync(lobby, processId, spell, cancellation)))
                    .ConfigureAwait(false);
                return spells;
            }
        }, cancellation);
    }

    internal static async Task<string> ReadSummonerSpellModeAsync(HttpClient lobby, long expectedGameId,
        CancellationToken cancellation)
    {
        if (expectedGameId <= 0 || await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false) != "ChampSelect")
            return null;

        var serializer = new JavaScriptSerializer();
        string selectionJson = await FetchOptionalAsync(lobby, ChampSelectPath, cancellation).ConfigureAwait(false);
        var selection = selectionJson == null ? null : serializer.DeserializeObject(selectionJson) as IDictionary<string, object>;
        if (selection == null || Number(selection, "gameId") != expectedGameId) return null;

        // The gameflow session can lag behind champion select. Use it for queue metadata only.
        string flowJson = await FetchOptionalAsync(lobby, GameflowSessionPath, cancellation).ConfigureAwait(false);
        var flow = flowJson == null ? null : serializer.DeserializeObject(flowJson) as IDictionary<string, object>;
        var queue = ObjectField(ObjectField(flow, "gameData"), "queue");
        string mode = queue == null ? null : Field(queue, "gameMode");
        if (!String.IsNullOrWhiteSpace(mode)) return mode;

        string lobbyJson = await FetchOptionalAsync(lobby, LobbyPath, cancellation).ConfigureAwait(false);
        var activity = lobbyJson == null ? null : serializer.DeserializeObject(lobbyJson) as IDictionary<string, object>;
        var configuration = ObjectField(activity, "gameConfig");
        return configuration == null ? null : Field(configuration, "gameMode");
    }

    internal static SummonerSpellOption[] ParseSummonerSpells(string json, string mode)
    {
        if (json == null || String.IsNullOrWhiteSpace(mode)) return new SummonerSpellOption[0];
        var spells = new JavaScriptSerializer().DeserializeObject(json) as object[];
        if (spells == null) return new SummonerSpellOption[0];
        return spells.OfType<IDictionary<string, object>>()
            .Where(spell => Items(spell, "gameModes").OfType<string>().Contains(mode, StringComparer.OrdinalIgnoreCase))
            .Where(spell => Number(spell, "id") > 0 && !String.IsNullOrWhiteSpace(Field(spell, "name")))
            .Select(spell => new SummonerSpellOption((int)Number(spell, "id"), Field(spell, "name"), Field(spell, "iconPath")))
            .OrderBy(spell => spell.Name, StringComparer.Create(CultureInfo.GetCultureInfo("ko-KR"), false))
            .ToArray();
    }

    private async Task LoadSummonerSpellIconAsync(HttpClient lobby, int processId, SummonerSpellOption spell,
        CancellationToken cancellation)
    {
        if (String.IsNullOrWhiteSpace(spell.IconPath) || !SpellIconPath.IsMatch(spell.IconPath)) return;
        string key = processId.ToString(CultureInfo.InvariantCulture) + ":" + spell.IconPath;
        byte[] png;
        if (spellIcons.TryGetValue(key, out png))
        {
            spell.IconPng = png;
            return;
        }

        try
        {
            using (var response = await lobby.GetAsync(spell.IconPath, cancellation).ConfigureAwait(false))
            {
                if (!response.IsSuccessStatusCode) return;
                png = await response.Content.ReadAsByteArrayAsync().ConfigureAwait(false);
                if (!png.Take(PngSignature.Length).SequenceEqual(PngSignature)) return;
                spell.IconPng = spellIcons.GetOrAdd(key, png);
            }
        }
        catch (HttpRequestException) { }
        catch (TaskCanceledException) { cancellation.ThrowIfCancellationRequested(); }
    }

    public Task<bool> ChooseSummonerSpellAsync(ChampionSelectionSnapshot expected, int slot, int spellId,
        CancellationToken cancellation)
    {
        return Task.Run(async () =>
        {
            if (expected == null || !expected.CanChooseSpells || expected.GameId <= 0 || (slot != 1 && slot != 2) || spellId <= 0)
                return false;
            int processId;
            using (var lobby = OpenLobbyClient(cancellation, out processId))
            {
                if (lobby == null || processId != expected.ProcessId ||
                    await ReadGameflowPhaseAsync(lobby, cancellation).ConfigureAwait(false) != "ChampSelect")
                    return false;

                var current = await ReadChampionSelectionAsync(lobby, processId, cancellation).ConfigureAwait(false);
                if (current == null || current.GameId != expected.GameId || !current.CanChooseSpells) return false;
                string body = BuildSummonerSpellChange(current, slot, spellId);
                if (body == null) return true;

                using (var request = new HttpRequestMessage(new HttpMethod("PATCH"), ChampSelectPath + "/my-selection"))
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

    internal static string BuildSummonerSpellChange(ChampionSelectionSnapshot current, int slot, int spellId)
    {
        int first = current.Spell1Id;
        int second = current.Spell2Id;
        if (slot == 1)
        {
            if (spellId == first) return null;
            if (spellId == second) second = first;
            first = spellId;
        }
        else
        {
            if (spellId == second) return null;
            if (spellId == first) first = second;
            second = spellId;
        }
        return new JavaScriptSerializer().Serialize(new { spell1Id = first, spell2Id = second });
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

    private static async Task<MatchmakingLobby> ReadMatchmakingLobbyAsync(HttpClient lobby, int processId, bool requireStartable,
        CancellationToken cancellation)
    {
        string json = await FetchOptionalAsync(lobby, LobbyPath, cancellation).ConfigureAwait(false);
        return ParseMatchmakingLobby(json, processId, requireStartable);
    }

    internal static MatchmakingLobby ParseMatchmakingLobby(string json, int processId, bool requireStartable)
    {
        if (json == null) return null;
        var fields = new JavaScriptSerializer().DeserializeObject(json) as IDictionary<string, object>;
        if (fields == null) return null;
        bool canStartActivity = IsTrue(fields, "canStartActivity");
        if (requireStartable && !canStartActivity) return null;

        object value;
        var member = fields.TryGetValue("localMember", out value) ? value as IDictionary<string, object> : null;
        var game = fields.TryGetValue("gameConfig", out value) ? value as IDictionary<string, object> : null;
        if (member == null || !IsTrue(member, "isLeader") || game == null || IsTrue(game, "isCustom"))
            return null;

        string partyId = Field(fields, "partyId");
        long queueId = Number(game, "queueId");
        if (String.IsNullOrWhiteSpace(partyId) || queueId <= 0) return null;

        var members = Items(fields, "members");
        int memberCount = members.All(entry => entry is IDictionary<string, object>) ? members.Length : 0;
        return new MatchmakingLobby(processId, partyId, queueId, canStartActivity, memberCount);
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
        var timer = ObjectField(session, "timer");
        bool canChooseSpells = timer != null && IsPickingPhase(Field(timer, "phase"));
        return new ChampionSelectionSnapshot(processId, Number(session, "gameId"), currentChampionId,
            candidates, bench, slots, benchEnabled || candidates.Length > 0,
            ReadChampSelectCountdown(session, capturedAt, receivedAtUtcMs), pick,
            canChooseSpells ? (int)Number(me, "spell1Id") : 0, canChooseSpells ? (int)Number(me, "spell2Id") : 0);
    }

    private static bool IsPickingPhase(string phase)
    {
        return phase == "BAN_PICK" || phase == "PLANNING" || phase == "FINALIZATION";
    }

    private static ChampionSelectCountdown ReadChampSelectCountdown(IDictionary<string, object> session,
        long capturedAt, long receivedAtUtcMs)
    {
        object value;
        var timer = session.TryGetValue("timer", out value) ? value as IDictionary<string, object> : null;
        if (timer == null || IsTrue(timer, "isInfinite")) return null;
        string phase = Field(timer, "phase");
        if (!IsPickingPhase(phase)) return null;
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
        var associations = ReadLeagueInstallAssociations();
        if (associations == null) yield break;
        foreach (string path in associations.Keys)
        {
            if (IsLeagueInstallFolder(path)) yield return path;
        }
    }

    private static bool IsLeagueInstallFolder(string path)
    {
        return Path.IsPathRooted(path) && File.Exists(Path.Combine(path, "LeagueClient.exe"));
    }

    private static IDictionary<string, object> ReadLeagueInstallAssociations()
    {
        var config = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
            "Riot Games", "RiotClientInstalls.json");
        if (!File.Exists(config)) return null;

        var installs = new JavaScriptSerializer().DeserializeObject(File.ReadAllText(config)) as IDictionary<string, object>;
        return ObjectField(installs, "associated_client");
    }

    internal static string FindLeagueLauncher(IDictionary<string, object> associations)
    {
        if (associations == null) return null;
        foreach (var association in associations)
        {
            var path = association.Value as string;
            if (IsLeagueInstallFolder(association.Key) && Path.IsPathRooted(path) &&
                String.Equals(Path.GetFileName(path), "RiotClientServices.exe", StringComparison.OrdinalIgnoreCase) &&
                File.Exists(path)) return path;
        }
        return null;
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
            if (fields == null || !IsActivePlayer(fields, activeName)) continue;
            if (match != null) return null;
            match = fields;
            riotId = PlayerRiotId(fields);
        }
        if (match == null) return null;

        if (String.IsNullOrWhiteSpace(riotId) && activeName.IndexOf('#') > 0)
            riotId = activeName;

        return new LivePlayer(ChampionKey(match), riotId);
    }

    public static LiveMatchPlayer[] ResolveMatchPlayers(string playersJson, string activeName)
    {
        var players = new JavaScriptSerializer().DeserializeObject(playersJson) as object[];
        if (players == null) return new LiveMatchPlayer[0];

        var rows = new List<LiveMatchPlayer>();
        foreach (var fields in players.OfType<IDictionary<string, object>>())
        {
            string team = Field(fields, "team");
            if (team != "ORDER" && team != "CHAOS") continue;
            rows.Add(new LiveMatchPlayer(team, ChampionKey(fields), Field(fields, "championName"),
                IsActivePlayer(fields, activeName)));
        }
        return rows.ToArray();
    }

    private static string ChampionKey(IDictionary<string, object> fields)
    {
        string rawName = Field(fields, "rawChampionName");
        if (rawName != null && rawName.StartsWith(ChampionKeyPrefix, StringComparison.OrdinalIgnoreCase) &&
            rawName.Length > ChampionKeyPrefix.Length)
            return rawName.Substring(ChampionKeyPrefix.Length);
        return Field(fields, "championName");
    }

    private static bool IsActivePlayer(IDictionary<string, object> fields, string activeName)
    {
        return !String.IsNullOrWhiteSpace(activeName) &&
            (String.Equals(activeName, PlayerRiotId(fields), StringComparison.OrdinalIgnoreCase) ||
            String.Equals(activeName, Field(fields, "summonerName"), StringComparison.OrdinalIgnoreCase));
    }

    internal static string PlayerRiotId(IDictionary<string, object> fields)
    {
        string id = Field(fields, "riotId");
        return String.IsNullOrWhiteSpace(id) ? FormatRiotId(Field(fields, "riotIdGameName"),
            Field(fields, "riotIdTagLine")) : id;
    }

    private static string FormatRiotId(string name, string tag)
    {
        return String.IsNullOrWhiteSpace(name) || String.IsNullOrWhiteSpace(tag) ? null : name + "#" + tag;
    }

    internal static string Field(IDictionary<string, object> fields, string name)
    {
        object value;
        return fields.TryGetValue(name, out value) ? value as string : null;
    }

    private static IDictionary<string, object> ObjectField(IDictionary<string, object> fields, string name)
    {
        object value;
        return fields != null && fields.TryGetValue(name, out value) ? value as IDictionary<string, object> : null;
    }

    public void Dispose()
    {
        client.Dispose();
        riotRoot.Dispose();
    }
}
