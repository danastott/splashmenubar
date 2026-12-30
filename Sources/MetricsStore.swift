import Foundation
import Combine
import SwiftUI

/// The single owner of splash's output-line timestamp: the prefix splash
/// prints on every line — "HH:MM:SS " through 1.9.2, "YYYY-MM-DD HH:MM:SS "
/// from 1.9.3 (the same prefix `SplashParser.parse` strips before its
/// prefix matches). The server log buffer stores lines raw — the Logs
/// dialog splits the prefix at render (Time column, export) — and the
/// places that show lines without the prefix (`crashLines`,
/// `lastOutputLine`) strip through here, so the regex lives in exactly
/// one place.
enum LogTimestamp {
    /// The leading timestamp splash prefixes output lines with: a
    /// `YYYY-MM-DD ` date (splash 1.9.3+) in front of the clock, or the
    /// clock alone (splash 1.9.2 and older).
    static let pattern = #"^(?:\d{4}-\d{2}-\d{2} )?\d{2}:\d{2}:\d{2} "#

    /// Split a leading timestamp off a raw line: the clock's "HH:MM:SS"
    /// — the date, when there is one, is dropped, so the Time column and
    /// the export keep showing the clock — or nil when the line carries
    /// none — and the line without its prefix.
    static func split(_ raw: String) -> (time: String?, text: String) {
        guard let range = raw.range(of: pattern, options: .regularExpression) else {
            return (nil, raw)
        }
        // The clock is the last space-separated piece of the match: the
        // optional date sits in front of it, and the trailing space that
        // ends the match is the last separator.
        let clock = String(raw[raw.startIndex..<range.upperBound]).dropLast()
        let time = clock.split(separator: " ").last.map(String.init)
        return (time, String(raw[range.upperBound...]))
    }
}

/// One captured server output line. `id` increases globally, so the Logs
/// dialog's `ForEach` identity stays stable while the buffer drops its
/// oldest lines at the cap (the same treatment `AppLog.Line` gets);
/// `text` is the raw line as splash printed it, timestamp prefix intact.
struct ServerLogLine: Identifiable {
    let id: Int
    let text: String
}

/// How many requests this Mac's memory runs at once at typical prompt
/// contexts (splash 1.9.0+), derived from /status's `memory_plan.budget`.
/// Held only while memory runs fewer requests than the concurrency limit
/// at some typical context — when memory holds every lane at every
/// context there is nothing to say.
struct ConcurrencyHold: Equatable {
    /// The configured concurrency limit: `--max-concurrent-requests`.
    var lanes: Int
    /// The requests that fit in memory at each typical context, in the
    /// server's order.
    var typical: [Typical]

    /// One typical context size and the requests it fits.
    struct Typical: Equatable {
        /// The prompt context size, in tokens.
        var context: Int
        /// The requests the memory runs at once at that context.
        var requests: Int
    }
}

/// Aggregates parsed splash log lines and polled `/status` endpoint data
/// into publishable metrics state. All mutation happens on the main thread.
final class MetricsStore: ObservableObject {
    /// The startup title's "starting" text: one constant so the equality
    /// check below stays correct in every locale.
    static let startingTitle = String(localized: "Starting splash…")

    // Process state (from SplashProcess).
    @Published var state: SplashState = .stopped {
        didSet {
            // Our child just started: begin tracking its startup.
            if state == .running, oldValue != .running, readyModel == nil {
                startupBegan = Date()
                startupTitle = Self.startingTitle
                startupDetail = nil
                startupFraction = nil
            }
        }
    }

    // Startup progress (from splash's output until it reports Ready).
    @Published var startupTitle: String?
    @Published var startupDetail: String?
    @Published var startupFraction: Double?
    @Published var startupBegan: Date?
    /// Latest plain output line (not a progress redraw), e.g. a warning or
    /// the error splash exited with.
    @Published var lastOutputLine: String?
    private var sawByteProgress = false
    /// Set once this startup actually fetched model files from the network;
    /// the app reads (and clears) it when the server reports Ready, so the
    /// "model ready" notification fires for a download, not a plain load.
    var modelDownloadedThisStartup = false
    /// Consecutive-poll count for the raw pressure state, used to confirm a
    /// new value before the displayed `memoryPressure` switches to it.
    private var pressureStreakValue: String?
    private var pressureStreak = 0

    /// Our child is running but not serving yet (preparing, downloading,
    /// loading weights).
    var isStartingUp: Bool {
        (state == .running || state == .starting) && readyModel == nil && !endpointReady
    }
    /// The status dot is yellow (not green) while splash starts: the rule
    /// both the flyout header and the menu bar use.
    var isStartingStatus: Bool {
        state == .starting || isStartingUp
    }

    // Log-derived (per request).
    @Published var requests: [RequestMetrics] = []
    /// The last 400 server output lines, raw (timestamp prefix intact),
    /// each carrying the stable id the Logs dialog's rows use.
    @Published var logLines: [ServerLogLine] = []
    /// Emits each request as it finishes, from the server's Done log line.
    /// App-launched servers only — an adopted external server has no log
    /// for the app to parse.
    let requestFinished = PassthroughSubject<RequestMetrics, Never>()
    @Published var weightsLoadSeconds: Double?

    // Endpoint-derived (live, from /status).
    @Published var endpointReady = false
    @Published var endpointAlive = false
    /// Set while this app's own server runs but the Splash app's UI can't
    /// see it (the GUI only tracks the server it spawned itself): the
    /// flyout explains the discrepancy.
    @Published var serverHiddenFromSplashUI = false
    /// Set once the flyover has shown `serverHiddenFromSplashUI` for
    /// 10 s in total: the notice is considered read and retires until
    /// the next occurrence resets it.
    @Published var serverHiddenFromSplashUISeen = false
    /// True when the server on the port is up: our child, or an external
    /// splash process the app did not start.
    var effectiveRunning: Bool {
        if state == .running || state == .starting { return true }
        return endpointAlive
    }
    /// True when the server is up but not our child process.
    var isExternalServer: Bool {
        effectiveRunning && state != .running && state != .starting
    }
    @Published var thermalState: String?
    /// Hottest SoC die sensor, °C (read by the app, not reported by splash).
    @Published var chipTemperatureC: Double?
    /// Whole-machine CPU, GPU and memory use (read by the app, not splash).
    @Published var system = SystemUsage()
    /// The flyout is pinned open (UI state, not from splash).
    @Published var panelPinned = false
    /// Show the first-launch "pick a model in Settings, then Start" tip
    /// (UI state; cleared on Start, on Save in Settings, or when dismissed).
    @Published var showSetupTip = false
    /// Port of the splash server the app is watching: the configured port,
    /// or that of a splash found running elsewhere (nil = the configured one).
    @Published var serverPort: Int?
    /// Version of the splash server currently serving, read from the
    /// install its process was launched out of (shown in the menu bar
    /// tooltip); nil while no server answers /status.
    @Published var serverVersion: String?
    /// Version of the installed `splash` — the PATH CLI's or the
    /// Splash.app (DMG) bundle's (nil when splash isn't installed).
    @Published var installedVersion: String?
    /// Where the installed splash comes from (the PATH CLI, the Splash.app
    /// DMG bundle, or both — the CLI wins): the update card's wording and
    /// the update flow follow it.
    @Published var splashInstall: SplashInstaller.SplashInstallSource?
    /// Newest splash release the app has seen from GitHub (nil while
    /// unknown or the check failed).
    @Published var latestVersion: String?
    /// The newest splash release's DMG asset, for the DMG update path
    /// (nil while unknown or the release carries none).
    @Published var latestDmgAsset: DmgAsset?
    /// A release newer than the installed one: the flyout offers an update.
    var updateAvailable: Bool {
        guard let installed = installedVersion, let latest = latestVersion else { return false }
        return SplashVersion.isNewer(latest, over: installed)
    }
    /// The running app's own version (from the bundle).
    @Published var appInstalledVersion: String?
    /// Newest app release the app has seen from GitHub (nil while unknown
    /// or the check failed).
    @Published var appLatestVersion: String?
    /// Whether the running app is a Homebrew cask install (nil = not yet
    /// known): the app update card's wording and the update flow follow
    /// it.
    @Published var appInstallIsBrew: Bool?
    /// The newest app release's DMG asset, for the in-place DMG update
    /// (nil while unknown or the release carries none).
    @Published var appLatestDmg: DmgAsset?
    /// An app release newer than the running one: the flyout offers an
    /// update.
    var appUpdateAvailable: Bool {
        guard let installed = appInstalledVersion, let latest = appLatestVersion else { return false }
        return SplashVersion.isNewer(latest, over: installed)
    }
    /// The server process whose version was last looked up (pids never
    /// repeat), so one running server costs one lookup.
    private var versionCheckedPID: Int?
    /// User-picked gauge colors by gauge id ("tok", "prefill", "cached",
    /// "gpu", "cpu", "mem", "graph", "ttft", "itl"), as "#RRGGBB" hex —
    /// the live copy the flyout renders from; the app persists it on
    /// every change.
    @Published var gaugeColors: [String: String] = [:]
    /// The flyout's collapsible sections: the user's show/hide choice for
    /// the gauge, graph, last request, load, today and server blocks (UI
    /// state, not from splash; the app persists it to the config on every
    /// change).
    @Published var gaugesExpanded = true
    @Published var graphExpanded = true
    @Published var lastRequestExpanded = true
    @Published var loadExpanded = true
    @Published var todayExpanded = true
    @Published var serverExpanded = true
    @Published var quickSettingsExpanded = true
    /// Consecutive failed /status polls: the ready/alive flip waits for two,
    /// so one slow poll can't blip the menu bar's dot to yellow.
    private var pollFailureStreak = 0
    /// True while a service that is NOT splash answers on the configured
    /// port: our child dies with "address in use" and the port is simply
    /// taken.
    @Published var portOccupiedByOther = false
    @Published var maxContextTokens: Int?
    @Published var modelFromStatus: String?
    @Published var liveTokensPerSecond: Double?
    @Published var lifetimeTokensPerSecond: Double?
    @Published var prefillTokensPerSecond: Double?
    /// Speed of the prefill batch running now (nil when nothing prefills).
    @Published var livePrefillTokensPerSecond: Double?
    /// The previous applied poll's cumulative decode counters
    /// (`decode_output_tokens` / `decode_wall_ms`): the baseline the live
    /// decode rate is derived from, now that splash 1.9.2 dropped
    /// `current_decode_batch`. nil when a poll lacked the counters or the
    /// server went away.
    private var decodeCounterBaseline: (tokens: Int, wallMs: Double)?
    /// The same baseline for the prefill counters (`prefill_input_tokens` /
    /// `prefill_wall_ms`).
    private var prefillCounterBaseline: (tokens: Int, wallMs: Double)?
    /// The server's KV hit rate since startup (splash 1.7.4+ in tokens,
    /// older builds per request); the CACHED ring's only source.
    @Published var cacheHitRate: Double?
    @Published var ttftP50: Double?
    @Published var ttftP95: Double?
    /// Inter-token latency in ms, across all generated tokens.
    @Published var itlP50: Double?
    @Published var itlP95: Double?
    /// Speculative decoding, since startup: share of the draft model's
    /// proposed tokens the main model accepted, and the raw counts.
    @Published var draftAcceptance: Double?
    @Published var draftedTokens: Int?
    @Published var acceptedDraftTokens: Int?
    /// Prompt tokens served from the KV cache instead of re-prefilled.
    @Published var kvHitTokens: Int?
    /// KV cache held in server memory, in bytes.
    @Published var kvAllocatedBytes: Int?
    @Published var completedCount: Int?
    @Published var failedCount: Int?
    @Published var cancelledCount: Int?
    @Published var decodingCount: Int?
    @Published var prefillingCount: Int?
    @Published var queuedCount: Int?
    /// Queued requests blocked on memory/attention budget.
    @Published var waitingResources: Int?
    /// How long the oldest queued request has waited (ms).
    @Published var oldestWaitMs: Double?
    @Published var totalOutputTokens: Int?
    @Published var memoryUsedBytes: Int?
    @Published var memoryPeakBytes: Int?
    @Published var serverStartedAt: Date?
    @Published var weightsReleased = false
    @Published var weightsRestoring = false
    /// The flyout's "Free memory now" outcome, shown inline in its row for
    /// a few seconds and then cleared (AppDelegate sets and clears it):
    /// "released", "busy" or "couldn't release", nil for no line.
    @Published var releaseOutcome: String?
    /// The benchmark image was just copied: the Share button shows a check.
    @Published var benchmarkCopied = false
    /// True while that request is in flight: its button is disabled.
    @Published var releaseMemoryInFlight = false
    /// The server on the port answered 401: it requires an API key the
    /// app doesn't have, or has wrong. A poll's probe sets it, a
    /// successful poll clears it; the flyout's card points at Settings.
    @Published var apiKeyMismatch = false
    /// True while the last /status showed at least one request in
    /// flight: the benchmark refuses to run beside one.
    @Published var hasActiveRequests = false
    /// The last benchmark run's figures — the share card's comparable
    /// numbers; nil until a run has succeeded. Kept across restarts:
    /// the card carries the run's date.
    @Published var benchmarkResult: BenchmarkResult?
    /// True while a benchmark run is in flight: its button shows
    /// progress and the Share menu waits for it.
    @Published var benchmarkRunning = false
    /// Why the last benchmark run failed: shown inline in the flyout
    /// for a few seconds (AppDelegate sets and clears it).
    @Published var benchmarkError: String?
    /// What the last benchmark run measured: shown inline in the flyout
    /// for a few seconds after the run finishes — the run's only
    /// in-flyout feedback; the figures also stay on the share card.
    @Published var benchmarkNotice: String?
    @Published var weightsRestores = 0
    @Published var weightsRestoreFailures = 0
    /// Idle seconds after which the server releases its weights and the
    /// prefix cache from memory.
    @Published var weightsIdleReleaseSeconds: Double?
    /// Input types the server accepts (text, image, pdf, …).
    @Published var inputModalities: [String] = []
    /// ANE/GPU split of the model's FFN layers: state (ane/split/gpu) and
    /// the ANE's share of the work.
    @Published var aneState: String?
    @Published var aneShare: Double?
    /// Energy (GPU share) management, as the server's status reports it
    /// (splash 1.8.1+): the share the engine keeps the GPU at work, and
    /// how long it has paused since engine start to pay what its commands
    /// owed. Nil on older servers, and on a poll that omits the block.
    @Published var gpuSharePercent: Int?
    @Published var gpuSharePausedMs: Double?
    /// The strict-thinking mode in effect, as the server reports it
    /// (splash 1.8.1+): off, auto or on. Nil like `gpuSharePercent`.
    @Published var strictThinkingMode: String?
    /// How many requests this Mac's memory runs at once at typical
    /// contexts (splash 1.9.0+): nil unless the server reports a budget
    /// holding fewer requests than the concurrency limit at some typical
    /// context (see `concurrencyHold(from:)`).
    @Published var concurrencyHold: ConcurrencyHold?
    /// Disk (SSD) cache: used/limit bytes, and whether writes are paused.
    @Published var diskUsedBytes: Int?
    @Published var diskLimitBytes: Int?
    @Published var diskWritesGated: Bool?
    /// Why the SSD cache is off; nil while it is on (splash 1.7.1+).
    @Published var diskOffReason: String?
    /// SSD reads since startup: spilled prompt context (splash 1.7.1+).
    @Published var diskSpilledKvReadBytes: Int?
    /// SSD reads since startup: streamed model weights (splash 1.7.1+).
    @Published var diskWeightsReadBytes: Int?
    /// SSD cache writes over the last hour / last day (splash 1.7.0+).
    @Published var diskWrittenLastHourBytes: Int?
    @Published var diskWrittenLastDayBytes: Int?
    /// Decode gap in ms (splash 1.7.0+): engine-caused pauses between
    /// output tokens, p50 and p95.
    @Published var decodeGapP50: Double?
    @Published var decodeGapP95: Double?
    /// Server self-report: age of its own status snapshot (ms) and the
    /// longest event-loop tick since startup (ms).
    @Published var statusAgeMs: Double?
    @Published var maxTickMs: Double?
    @Published var tpsHistory: [Double] = []
    // Graph-tab history: one buffer per flyout graph tab (prefill tok/s,
    // TTFT p50 ms, ITL p50 ms, cache hit rate %, GPU %, CPU %, RAM %),
    // same span cap as the decode graph.
    @Published var prefillTpsHistory: [Double] = []
    @Published var ttftHistory: [Double] = []
    @Published var itlHistory: [Double] = []
    @Published var cacheHitHistory: [Double] = []
    @Published var gpuHistory: [Double] = []
    @Published var cpuHistory: [Double] = []
    @Published var ramHistory: [Double] = []
    @Published var lastPollAt: Date?
    /// The last successful /status poll had a request in flight (prefilling,
    /// decoding, or queued): the adaptive poll loop polls at the UI refresh
    /// rate while this is true and at the idle rate while it is not.
    /// A poll failure keeps the last known value — a server that went quiet
    /// with a request in flight is worth watching at the fast rate.
    @Published var isBusy = false
    /// macOS's Low Power Mode is on (it caps the CPU/GPU; decode slows).
    @Published var lowPowerMode = false
    /// A request has been in flight for over a minute without progress —
    /// likely a hang: the flyout shows a warning card.
    @Published var requestStuck = false
    /// Progress (prompt tokens processed + tokens generated) seen on the
    /// last poll that reported an in-flight request.
    private var stuckLastProgress: Int?
    private var stuckLastProgressAt: Date?
    /// How long an in-flight request may go without progress before the
    /// app calls it stuck; shorter in tests.
    var stuckThreshold: TimeInterval = 60

    // Engine health (from /status; the app's child can be alive while the
    // serve-native engine under it is not).
    /// The Mac's memory pressure as seen by the server: normal/warning/critical.
    @Published var memoryPressure: String?
    /// True while the engine is restarting after a crash.
    @Published var engineRecovering = false
    /// Engine restarts since the server started.
    @Published var engineRestarts = 0
    /// False only when the server says Metal is unhealthy.
    @Published var metalHealthy: Bool?
    /// Metal + capacity failures since the server started.
    @Published var engineFailures = 0

    // Prefill progress (from active_requests + prefill rate).
    @Published var prefillFraction: Double?
    @Published var prefillRemainingTokens: Int?
    @Published var prefillETASeconds: Double?

    // Decode progress of the request generating now (from active_requests).
    @Published var decodeGeneratedTokens: Int?
    @Published var decodeMaxTokens: Int?
    @Published var decodeAgeSeconds: Double?

    // Log-derived startup info (fallbacks until the endpoint answers).
    @Published var readyModel: String?
    @Published var readyContext: String?
    @Published var readyURL: String?

    private var nextID = 0
    /// Server-log line ids: globally increasing, assigned at ingest so
    /// the Logs dialog's row identity survives the buffer's cap dropping
    /// the oldest lines off the front (like `AppLog.Line.id`).
    private var nextLogLineID = 0

    // MARK: - Gauges

    /// tok/s gauge: live decode batch, else lifetime decode, else last request.
    var gaugeTokensPerSecond: Double? {
        liveTokensPerSecond ?? lifetimeTokensPerSecond ?? last?.tokensPerSecond
    }

    /// cache gauge: endpoint hit rate, else last request's cached/input.
    /// prefill gauge: the prefill running now, else the lifetime average.
    var gaugePrefillTokensPerSecond: Double? {
        livePrefillTokensPerSecond ?? prefillTokensPerSecond
    }

    /// The CACHED ring shows one semantic only: the server's KV hit rate
    /// since startup (the per-request figure is the "Input / cached" row in
    /// LAST REQUEST, and it doesn't exist for an adopted external server —
    /// /status is the only source that works in both modes).
    var gaugeCacheFraction: Double? {
        cacheHitRate
    }

    /// SSD reads since startup (spilled KV + streamed weights); nil while
    /// nothing has been read from the SSD.
    var ssdReadBytes: Int? {
        let total = (diskSpilledKvReadBytes ?? 0) + (diskWeightsReadBytes ?? 0)
        return total > 0 ? total : nil
    }

    /// The flyout's color for a gauge: the user's pick, else the default.
    func gaugeColor(id: String, default: Color) -> Color {
        gaugeColors[id].flatMap { Color(hex: $0) } ?? `default`
    }

    /// A gauge's current color (user's pick, else its default) — what the
    /// color panel opens pre-selected with.
    func currentGaugeColor(id: String) -> Color {
        let def: Color
        switch id {
        case "prefill":         def = .purple
        case "cached":          def = .orange
        case "cpu":             def = .cyan
        case "ttft":            def = .pink
        case "itl":             def = .yellow
        case "tok", "graph":    def = .blue
        default:                def = .green   // gpu, mem
        }
        return gaugeColor(id: id, default: def)
    }

    var last: RequestMetrics? {
        requests.last { !$0.isStarted }
    }

    /// The last few plain output lines, for the crash card: a Python
    /// traceback is multi-line and the final line alone rarely says why.
    /// The timestamp prefix is stripped here — the card itself carries
    /// the timing — while the Logs dialog splits it at render instead.
    var crashLines: [String] {
        logLines.suffix(5).map { LogTimestamp.split($0.text).text }
    }
    /// Today's aggregated request stats.
    var todayStats: DailyStats {
        StatsStore.shared.today
    }
    /// Requests completed today (lifetime counter minus the day's baseline).
    /// Nil until the first /status poll records a baseline.
    var todayCompleted: Int? {
        todayStats.completedToday(current: completedCount)
    }
    /// Output tokens generated today (lifetime counter minus the baseline).
    var todayOutputTokens: Int? {
        todayStats.outputToday(current: totalOutputTokens)
    }

    // MARK: - Log ingest

    func handle(line: String) {
        let event = SplashParser.parse(line)
        // Progress redraws arrive ~10×/s; keep them out of the log.
        switch event {
        case .progress, .ignored: break
        default:
            // Store the line raw — timestamp prefix intact: the Logs
            // dialog splits it at render (Time column, export), and the
            // ingest-time id keeps its ForEach identity stable while the
            // cap drops the oldest lines. A line carrying nothing but a
            // timestamp never enters the buffer, as before.
            if !LogTimestamp.split(line).text.isEmpty {
                nextLogLineID += 1
                logLines.append(ServerLogLine(id: nextLogLineID, text: line))
                if logLines.count > 400 {
                    logLines.removeFirst(logLines.count - 400)
                }
            }
        }

        switch event {
        case .ignored:
            break
        case .request(var r):
            nextID += 1
            r.id = nextID
            if !r.isStarted, let reqID = r.requestID,
               let idx = requests.lastIndex(where: { $0.requestID == reqID }),
               requests[idx].isStarted, requests[idx].retried {
                r.retried = true
            }
            requests.append(r)
            if requests.count > 2000 {
                requests.removeFirst(requests.count - 2000)
            }
            // Per-request TTFT / tok/s into today's daily sums. App-launched
            // servers only (adopted external servers have no log to parse);
            // their request counts and tokens come from the /status delta.
            if !r.isStarted {
                StatsStore.shared.accumulateRequest(
                    ttft: r.ttftSeconds,
                    tps: r.tokensPerSecond
                )
                requestFinished.send(r)
            }
        case .retriedRequest(let reqID):
            if let idx = requests.lastIndex(where: { $0.requestID == reqID }),
               requests[idx].isStarted {
                requests[idx].retried = true
            }
        case .thermal(_, let to):
            thermalState = to
        case .selected(let file, let repo):
            startupTitle = String(localized: "Preparing \(repo)")
            startupDetail = file
            startupFraction = nil
        case .fetching(let repo, let files, let totalBytes):
            sawByteProgress = false
            modelDownloadedThisStartup = true
            startupTitle = String(localized: "Downloading \(repo)")
            var parts: [String] = []
            // "files.one"/"files.other" keys; Plural picks the CLDR category.
            if let files { parts.append(Plural.format("files", files)) }
            if let totalBytes { parts.append(SplashParser.decimalBytes(totalBytes)) }
            startupDetail = parts.isEmpty ? nil : parts.joined(separator: " · ")
            startupFraction = 0
        case .progress(let bar):
            // Byte bars carry size and speed; the file-count bar is only a
            // fallback until (or unless) one appears.
            if bar.isBytes {
                sawByteProgress = true
                modelDownloadedThisStartup = true
            } else if sawByteProgress {
                break
            }
            if startupTitle == nil || startupTitle == Self.startingTitle {
                startupTitle = String(localized: "Downloading model")
            }
            startupFraction = bar.fraction
            var parts = ["\(bar.done) / \(bar.total)"]
            if let r = bar.rate { parts.append(r) }
            if let e = bar.eta { parts.append(String(localized: "\(e) left")) }
            startupDetail = parts.joined(separator: " · ")
        case .loading(let model):
            startupTitle = String(localized: "Loading model weights")
            startupDetail = model
            startupFraction = nil
        case .ready(let model, let context, let url):
            startupTitle = nil
            startupDetail = nil
            startupFraction = nil
            readyModel = model
            readyContext = context
            readyURL = url
            if serverStartedAt == nil { serverStartedAt = Date() }
        case .weightsLoaded(let s):
            weightsLoadSeconds = s
            startupTitle = String(localized: "Starting the server")
            startupDetail = String(localized: "Weights loaded in \(Fmt.seconds(s))")
            startupFraction = nil
        case .raw(let text):
            // Drop splash's timestamp prefix; the card shows elapsed time.
            let shown = LogTimestamp.split(text).text
            if !shown.isEmpty { lastOutputLine = shown }
        }
    }

    // MARK: - Endpoint ingest

    /// Looks up the running server's version once per server process (its
    /// pid): off the main thread, and a result arriving after a restart is
    /// dropped.
    private func updateServerVersion(pid: Int?) {
        guard let pid, pid != versionCheckedPID else { return }
        versionCheckedPID = pid
        serverVersion = nil
        let serverPid = Int32(truncatingIfNeeded: pid)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let version = SplashProcess.serverVersion(pid: serverPid)
            DispatchQueue.main.async {
                guard let self, self.versionCheckedPID == pid else { return }
                self.serverVersion = version
            }
        }
    }

    /// `sampling` gates the graph history appends: the adaptive poll loop
    /// passes false on its slow idle polls so the graphs keep their sample
    /// cadence (one sample per UI refresh) instead of stretching their span
    /// with a point every 10 s. Gauges and flags update on every poll.
    func apply(status doc: StatusDoc, sampling: Bool = true) {
        endpointAlive = true
        pollFailureStreak = 0
        // A splash answering again means the port is splash's, whatever a
        // stale probe said.
        portOccupiedByOther = false
        endpointReady = doc.ready ?? endpointReady
        isBusy = ((doc.scheduler?.prefilling ?? 0)
            + (doc.scheduler?.decoding ?? 0) + (doc.scheduler?.queued ?? 0)) > 0
        if let t = doc.thermal_state { thermalState = t }
        maxContextTokens = doc.maximum_context_tokens ?? maxContextTokens
        if let m = doc.instance?.model { modelFromStatus = m }
        if let s = doc.instance?.started_at {
            serverStartedAt = Date(timeIntervalSince1970: s)
        }
        updateServerVersion(pid: doc.instance?.pid)

        let m = doc.metrics
        lifetimeTokensPerSecond = m?.decode_tokens_per_second
        prefillTokensPerSecond = m?.prefill_tokens_per_second
        ttftP50 = m?.ttft_ms?.p50.map { $0 / 1000 }
        ttftP95 = m?.ttft_ms?.p95.map { $0 / 1000 }
        itlP50 = m?.itl_ms?.p50
        itlP95 = m?.itl_ms?.p95
        decodeGapP50 = m?.decode_gap_ms?.p50
        decodeGapP95 = m?.decode_gap_ms?.p95
        draftedTokens = m?.drafted_tokens
        acceptedDraftTokens = m?.accepted_draft_tokens
        draftAcceptance = m?.draft_acceptance_rate
            ?? m?.drafted_tokens.flatMap { d in
                d > 0 ? m?.accepted_draft_tokens.map { Double($0) / Double(d) } : nil
            }
        totalOutputTokens = m?.decode_output_tokens
        // splash 1.9.2 dropped the live batch rates from /status; the
        // cumulative counters beside them give the same speeds. Derive both
        // once per poll — on every applied poll, independent of the
        // sampling gate — so the live gauges and the prefill ETA below
        // share one computation, and refresh the baselines with this
        // poll's readings (a doc without the counters drops them).
        let decodeReading = Self.counterReading(m?.decode_output_tokens, m?.decode_wall_ms)
        let prefillReading = Self.counterReading(m?.prefill_input_tokens, m?.prefill_wall_ms)
        let decodeRate = Self.counterRate(previous: decodeCounterBaseline, current: decodeReading)
        let prefillRate = Self.counterRate(previous: prefillCounterBaseline, current: prefillReading)
        decodeCounterBaseline = decodeReading
        prefillCounterBaseline = prefillReading
        // current_decode_batch is the most recent batch and stays "valid"
        // after decoding stops, so it is live only while this poll's
        // scheduler reports a decoding request. splash 1.9.2 removed it:
        // when the doc carries none, the counter-derived rate (finite and
        // positive by construction) stands in under the same gate.
        let batch = m?.current_decode_batch
        let decodingNow = doc.scheduler?.decoding.map { $0 > 0 } ?? true
        if decodingNow, let batch {
            // Finite as well as positive: a ±∞/NaN tps would poison the
            // graph history and the axis math downstream.
            if batch.valid == true, let tps = batch.tokens_per_second,
               tps.isFinite, tps > 0 {
                liveTokensPerSecond = tps
            } else {
                liveTokensPerSecond = nil
            }
        } else if decodingNow, let rate = decodeRate {
            liveTokensPerSecond = rate
        } else {
            liveTokensPerSecond = nil
        }
        // Like the decode batch, the last prefill batch stays "valid" after
        // prefill ends: live only while the scheduler reports prefilling.
        // The counter-derived prefill rate stands in when the doc carries
        // no batch (splash 1.9.2+), under the same gate.
        let prefillBatch = m?.current_prefill_batch
        let prefillingNow = doc.scheduler?.prefilling.map { $0 > 0 } ?? false
        if prefillingNow, let prefillBatch {
            if prefillBatch.valid == true, let tps = prefillBatch.tokens_per_second,
               tps.isFinite, tps > 0 {
                livePrefillTokensPerSecond = tps
            } else {
                livePrefillTokensPerSecond = nil
            }
        } else if prefillingNow, let rate = prefillRate {
            livePrefillTokensPerSecond = rate
        } else {
            livePrefillTokensPerSecond = nil
        }
        // Sample the graph tabs so history tracks the server. Decode and
        // prefill only while the scheduler reports the phase; the latency
        // percentiles, cache hit rate and the system gauges (GPU, CPU,
        // RAM) on every poll.
        // Enough for the graph's longest span at the fastest refresh.
        let cap = SplashConfig.maxGraphSamples
        // All graph histories share the sampling gate: on a slow idle poll
        // a point would stretch the graph's time span, so nothing appends.
        if sampling {
            if let liveTokensPerSecond {
                tpsHistory.append(liveTokensPerSecond)
                if tpsHistory.count > cap {
                    tpsHistory.removeFirst(tpsHistory.count - cap)
                }
            }
            if prefillingNow, let livePrefillTokensPerSecond {
                prefillTpsHistory.append(livePrefillTokensPerSecond)
                if prefillTpsHistory.count > cap {
                    prefillTpsHistory.removeFirst(prefillTpsHistory.count - cap)
                }
            }
        }

        if let cache = doc.cache {
            // splash 1.7.4+ reports the rate in tokens; prefer it, and fall
            // back to the per-request rate on older servers.
            cacheHitRate = cache.token_hit_rate ?? cache.hit_rate
            kvHitTokens = cache.kv_hit_tokens
        }
        // The always-on graph tabs sample only while the app polls at the
        // fast rate: on a slow idle poll a point would stretch the graph's
        // time span (the span is a fixed sample count).
        if sampling {
            if let cacheHitRate {
                cacheHitHistory.append(cacheHitRate * 100)
                if cacheHitHistory.count > cap {
                    cacheHitHistory.removeFirst(cacheHitHistory.count - cap)
                }
            }
            // The latency tabs plot the server's reported p50 in
            // milliseconds, as reported (not the seconds-converted
            // ttftP50): a missing, negative or non-finite percentile
            // appends nothing rather than poisoning the axis.
            if let ttft = m?.ttft_ms?.p50, ttft.isFinite, ttft >= 0 {
                ttftHistory.append(ttft)
                if ttftHistory.count > cap {
                    ttftHistory.removeFirst(ttftHistory.count - cap)
                }
            }
            if let itl = m?.itl_ms?.p50, itl.isFinite, itl >= 0 {
                itlHistory.append(itl)
                if itlHistory.count > cap {
                    itlHistory.removeFirst(itlHistory.count - cap)
                }
            }
            if let gpu = system.gpu {
                // system.gpu is a 0-1 fraction (like cpu/memory) — plot percent.
                gpuHistory.append(gpu * 100)
                if gpuHistory.count > cap {
                    gpuHistory.removeFirst(gpuHistory.count - cap)
                }
            }
            if let cpu = system.cpu {
                cpuHistory.append(cpu * 100)
                if cpuHistory.count > cap {
                    cpuHistory.removeFirst(cpuHistory.count - cap)
                }
            }
            if let ram = system.memory {
                ramHistory.append(ram * 100)
                if ramHistory.count > cap {
                    ramHistory.removeFirst(ramHistory.count - cap)
                }
            }
        }
        if let r = doc.requests {
            completedCount = r.completed
            failedCount = r.failed
            cancelledCount = r.cancelled
        }
        if let s = doc.scheduler {
            decodingCount = s.decoding
            prefillingCount = s.prefilling
            queuedCount = s.queued
            waitingResources = s.waiting_resources
        }
        oldestWaitMs = doc.admission?.oldest_wait_ms
        // schema 6 reports memory under `memory_actual`; older builds use a
        // top-level `memory_current_bytes`.
        memoryUsedBytes = doc.memory_actual?.current_bytes ?? doc.memory_current_bytes
        memoryPeakBytes = doc.memory_actual?.peak_bytes
        kvAllocatedBytes = doc.kv?.allocated_bytes
        if let d = doc.disk {
            diskUsedBytes = d.used_bytes
            diskLimitBytes = d.limit_bytes
            diskWritesGated = d.writes_gated?.value
            diskOffReason = d.off_reason
            diskSpilledKvReadBytes = d.spilled_kv_read_bytes
            diskWeightsReadBytes = d.weights_read_bytes
            diskWrittenLastHourBytes = d.written_last_hour_bytes
            diskWrittenLastDayBytes = d.written_last_day_bytes
        }
        weightsReleased = doc.weights?.released ?? false
        weightsRestoring = doc.weights?.restoring ?? false
        weightsRestores = doc.weights?.restores ?? weightsRestores
        weightsRestoreFailures = doc.weights?.restore_failures ?? weightsRestoreFailures
        weightsIdleReleaseSeconds = doc.weights?.idle_release_seconds
        if let mods = doc.input_modalities, !mods.isEmpty { inputModalities = mods }
        if let a = doc.ane_ffn { aneState = a.state; aneShare = a.share }
        // The splash 1.8.1 blocks are the server's report, not the app's
        // config: a successful poll that omits them clears what a previous
        // one stored (plain assignments, not ?? fallbacks).
        gpuSharePercent = doc.gpu_share?.percent
        gpuSharePausedMs = doc.gpu_share?.paused_ms
        strictThinkingMode = doc.strict_thinking?.mode
        // The memory budget (splash 1.9.0+) gets the same treatment: the
        // derived row is the server's report, so a poll omitting it clears
        // the row.
        concurrencyHold = Self.concurrencyHold(from: doc.memory_plan)
        statusAgeMs = doc.transport?.status_age_ms
        maxTickMs = doc.loop?.max_tick_ms

        // The raw pressure state oscillates around its threshold even when
        // memory is steady, so a new value must be reported on two
        // consecutive polls before the displayed bar color switches —
        // otherwise the MEM bar flickers between colors every second.
        let raw = doc.memory_pressure
        if raw != pressureStreakValue {
            pressureStreakValue = raw
            pressureStreak = 1
        } else {
            pressureStreak += 1
        }
        if pressureStreak >= 2 {
            memoryPressure = raw
        }
        if let t = doc.transport {
            engineRecovering = t.recovering ?? false
            engineRestarts = t.restarts ?? engineRestarts
        }
        if let m = doc.metal { metalHealthy = m.healthy }
        engineFailures = ((m?.metal_failures ?? 0) + (m?.capacity_failures ?? 0))

        // Prefill progress of the request currently in its prompt phase.
        if let req = doc.active_requests?.first(where: { $0.phase == "prefill" }),
           let total = req.prompt_tokens, total > 0 {
            let processed = min(req.prompt_processed ?? 0, total)
            let remaining = total - processed
            prefillFraction = Double(processed) / Double(total)
            prefillRemainingTokens = remaining
            // The batch's rate when the doc carries one, else the
            // counter-derived rate (splash 1.9.2+), else the lifetime
            // average.
            let rate = doc.metrics?.current_prefill_batch
                .flatMap { $0.valid == true ? $0.tokens_per_second : nil }
                ?? prefillRate
                ?? doc.metrics?.prefill_tokens_per_second
            // Finite rate and quotient: a subnormal rate can overflow the
            // division to +Inf even though the rate itself is finite.
            if let rate, rate.isFinite, rate > 0, remaining > 0 {
                let eta = Double(remaining) / rate
                prefillETASeconds = eta.isFinite ? eta : nil
            } else {
                prefillETASeconds = nil
            }
        } else {
            prefillFraction = nil
            prefillRemainingTokens = nil
            prefillETASeconds = nil
        }
        // Progress of the request currently generating its output.
        if let req = doc.active_requests?.first(where: { $0.phase == "decode" }) {
            decodeGeneratedTokens = req.generated_tokens
            decodeMaxTokens = req.max_new_tokens
            decodeAgeSeconds = req.age_ms.map { $0 / 1000 }
        } else {
            decodeGeneratedTokens = nil
            decodeMaxTokens = nil
            decodeAgeSeconds = nil
        }
        // A document that answers at all means the key (when one is
        // needed) is right: the 401 card stands down.
        apiKeyMismatch = false
        // The benchmark needs the server to itself; the button reads
        // this to stay disabled beside a request in flight.
        hasActiveRequests = !(doc.active_requests ?? []).isEmpty
        evaluateStuck(doc: doc, now: Date())
        lastPollAt = Date()
    }

    // MARK: - Stuck request detection

    /// Progress made by the in-flight requests: prompt tokens processed by
    /// the requests in their prompt phase, plus output tokens generated by
    /// the decoding ones (queued requests contribute nothing).
    static func inFlightProgress(from doc: StatusDoc) -> Int {
        let active = doc.active_requests ?? []
        let prefilled = active.filter { $0.phase == "prefill" }
            .compactMap { $0.prompt_processed }
            .reduce(0, +)
        let decoded = active.filter { $0.phase == "decode" }
            .compactMap { $0.generated_tokens }
            .reduce(0, +)
        return prefilled + decoded
    }

    /// The no-progress (stuck) state machine, driven by every successful
    /// /status poll. The in-flight set is stuck once its progress stops
    /// advancing for `stuckThreshold` (60 s); it clears when progress
    /// moves or nothing is in flight. While the weights are being restored
    /// from memory, or the engine is recovering, progress legitimately
    /// stops — the clock is held (never fired) for those polls.
    func evaluateStuck(doc: StatusDoc, now: Date) {
        let active = (doc.scheduler?.decoding ?? 0)
            + (doc.scheduler?.prefilling ?? 0) + (doc.scheduler?.queued ?? 0)
        if active == 0 {
            requestStuck = false
            stuckLastProgress = nil
            stuckLastProgressAt = nil
            return
        }
        let progress = Self.inFlightProgress(from: doc)
        if weightsRestoring || engineRecovering || metalHealthy == false {
            stuckLastProgress = progress
            stuckLastProgressAt = now
            return
        }
        if stuckLastProgress == nil || progress != stuckLastProgress {
            // Progress moved — or the request set turned over (a finished
            // request's counters are replaced by a fresh request's, which
            // read lower). Either way the clock restarts.
            stuckLastProgress = progress
            stuckLastProgressAt = now
            requestStuck = false
            return
        }
        // Same progress as the last poll: the clock keeps running.
        if !requestStuck, let since = stuckLastProgressAt,
           now.timeIntervalSince(since) >= stuckThreshold {
            requestStuck = true
        }
    }

    func markPollFailed() {
        pollFailureStreak += 1
        // A server that stops answering with requests in flight is stuck in
        // the worst way: apply() isn't the only path that can fire the
        // flag. This runs before the 2-strike guard below — one slow poll
        // can't elapse the 60 s threshold, it just keeps the clock ticking.
        if !requestStuck, let since = stuckLastProgressAt,
           Date().timeIntervalSince(since) >= stuckThreshold {
            requestStuck = true
        }
        // One slow /status must not blip the dot to yellow or drop the
        // in-flight numbers: the flip needs two consecutive failures.
        guard pollFailureStreak >= 2 else { return }
        endpointAlive = false
        // Not answering means not ready. Otherwise a "ready" seen from the
        // old server while it shut down would outlive a restart and hide the
        // new server's startup/download progress.
        endpointReady = false
        livePrefillTokensPerSecond = nil
        decodeCounterBaseline = nil
        prefillCounterBaseline = nil
        prefillFraction = nil
        prefillRemainingTokens = nil
        prefillETASeconds = nil
        decodeGeneratedTokens = nil
        decodeMaxTokens = nil
        decodeAgeSeconds = nil
        // No server answering, no server version to show.
        serverVersion = nil
        versionCheckedPID = nil
    }

    func resetForRestart() {
        startupTitle = nil
        startupDetail = nil
        startupFraction = nil
        startupBegan = nil
        lastOutputLine = nil
        sawByteProgress = false
        modelDownloadedThisStartup = false
        requests.removeAll()
        logLines.removeAll()
        weightsLoadSeconds = nil
        readyModel = nil
        readyContext = nil
        readyURL = nil
        endpointReady = false
        endpointAlive = false
        isBusy = false
        pollFailureStreak = 0
        portOccupiedByOther = false
        serverVersion = nil
        versionCheckedPID = nil
        hasActiveRequests = false
        benchmarkError = nil
        benchmarkNotice = nil
        // The server the key card described is gone (a restart brings a
        // new one, or none): the card stands down.
        apiKeyMismatch = false
        prefillFraction = nil
        prefillRemainingTokens = nil
        prefillETASeconds = nil
        thermalState = nil
        maxContextTokens = nil
        modelFromStatus = nil
        liveTokensPerSecond = nil
        lifetimeTokensPerSecond = nil
        prefillTokensPerSecond = nil
        livePrefillTokensPerSecond = nil
        decodeCounterBaseline = nil
        prefillCounterBaseline = nil
        cacheHitRate = nil
        ttftP50 = nil
        ttftP95 = nil
        itlP50 = nil
        itlP95 = nil
        decodeGapP50 = nil
        decodeGapP95 = nil
        draftAcceptance = nil
        draftedTokens = nil
        acceptedDraftTokens = nil
        kvHitTokens = nil
        kvAllocatedBytes = nil
        completedCount = nil
        failedCount = nil
        cancelledCount = nil
        decodingCount = nil
        prefillingCount = nil
        queuedCount = nil
        waitingResources = nil
        oldestWaitMs = nil
        totalOutputTokens = nil
        memoryUsedBytes = nil
        memoryPeakBytes = nil
        serverStartedAt = nil
        weightsReleased = false
        weightsRestoring = false
        weightsRestores = 0
        weightsRestoreFailures = 0
        releaseOutcome = nil
        releaseMemoryInFlight = false
        weightsIdleReleaseSeconds = nil
        inputModalities = []
        aneState = nil
        aneShare = nil
        gpuSharePercent = nil
        gpuSharePausedMs = nil
        strictThinkingMode = nil
        concurrencyHold = nil
        diskUsedBytes = nil
        diskLimitBytes = nil
        diskWritesGated = nil
        diskOffReason = nil
        diskSpilledKvReadBytes = nil
        diskWeightsReadBytes = nil
        diskWrittenLastHourBytes = nil
        diskWrittenLastDayBytes = nil
        statusAgeMs = nil
        maxTickMs = nil
        tpsHistory.removeAll()
        prefillTpsHistory.removeAll()
        ttftHistory.removeAll()
        itlHistory.removeAll()
        cacheHitHistory.removeAll()
        gpuHistory.removeAll()
        cpuHistory.removeAll()
        ramHistory.removeAll()
        lastPollAt = nil
        memoryPressure = nil
        pressureStreakValue = nil
        pressureStreak = 0
        engineRecovering = false
        engineRestarts = 0
        metalHealthy = nil
        engineFailures = 0
        decodeGeneratedTokens = nil
        decodeMaxTokens = nil
        decodeAgeSeconds = nil
        requestStuck = false
        stuckLastProgress = nil
        stuckLastProgressAt = nil
    }

    /// One poll's cumulative counter reading: both halves present, or nil
    /// (an older server, or a metrics block without the counters).
    private static func counterReading(_ tokens: Int?,
                                       _ wallMs: Double?) -> (tokens: Int, wallMs: Double)? {
        guard let tokens, let wallMs else { return nil }
        return (tokens, wallMs)
    }

    /// The live tokens/s between two cumulative-counter readings: the
    /// token delta over the wall-time delta, in seconds. Nil unless both
    /// readings exist, the counters advanced, and the quotient is finite
    /// and positive — a counter that went DOWN means the server restarted:
    /// nil for that poll, and the new reading becomes the baseline.
    static func counterRate(previous: (tokens: Int, wallMs: Double)?,
                            current: (tokens: Int, wallMs: Double)?) -> Double? {
        guard let previous, let current else { return nil }
        let dTokens = current.tokens - previous.tokens
        let dWallMs = current.wallMs - previous.wallMs
        guard dTokens > 0, dWallMs > 0 else { return nil }
        let rate = Double(dTokens) / (dWallMs / 1000)
        return rate.isFinite && rate > 0 ? rate : nil
    }

    /// Derive the "Memory fits" row from /status's `memory_plan.budget`
    /// (splash 1.9.0+). Pure, so the derivation is unit-testable without a
    /// store. Nil when the server reports no budget, no lane limit, or no
    /// usable typical entries — and when memory holds every lane at every
    /// typical context, because then there is nothing to say. Entries
    /// missing either field (or carrying a negative count or a non-positive
    /// context) are dropped; the rest keep the server's order.
    static func concurrencyHold(from plan: StatusDoc.MemoryPlan?) -> ConcurrencyHold? {
        guard let budget = plan?.budget,
              let lanes = budget.maximum_batch_width,
              let reported = budget.typical_requests, !reported.isEmpty else { return nil }
        let typical = reported.compactMap { t -> ConcurrencyHold.Typical? in
            guard let context = t.context_tokens, context > 0,
                  let requests = t.requests, requests >= 0 else { return nil }
            return ConcurrencyHold.Typical(context: context, requests: requests)
        }
        guard !typical.isEmpty,
              typical.contains(where: { $0.requests < lanes }) else { return nil }
        return ConcurrencyHold(lanes: lanes, typical: typical)
    }
}

// MARK: - Formatting

enum Fmt {
    static func int(_ v: Int?) -> String {
        v.map { $0.formatted() } ?? "—"
    }

    static func double(_ v: Double?, _ digits: Int = 1) -> String {
        guard let v else { return "—" }
        return v.formatted(.number.precision(.fractionLength(digits)))
    }

    static func seconds(_ v: Double?) -> String {
        guard let v else { return "—" }
        return v.formatted(.number.precision(.fractionLength(1))) + "s"
    }

    /// Milliseconds, human: "85 ms", "94.7 ms", "1.2 s".
    static func ms(_ v: Double?) -> String {
        guard let v else { return "—" }
        if v < 1000 {
            return v.formatted(.number.precision(.fractionLength(v < 100 ? 1 : 0))) + " ms"
        }
        return (v / 1000).formatted(.number.precision(.fractionLength(1))) + " s"
    }

    /// Compact time left: "8s", "1m 05s", "1h 02m". Non-finite input has
    /// no meaningful remaining time; use the placeholder other formatters
    /// return for missing values rather than trap converting it to Int.
    static func eta(_ v: Double) -> String {
        guard v.isFinite else { return "—" }
        let s = Int(min(max(v.rounded(), 0), Double(Int.max).nextDown))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return String(format: "%dm %02ds", s / 60, s % 60) }
        return String(format: "%dh %02dm", s / 3600, (s % 3600) / 60)
    }

    static func percent(_ v: Double?) -> String {
        guard let v else { return "—" }
        return (v * 100).formatted(.number.precision(.fractionLength(0))) + "%"
    }

    static func bytes(_ v: Int?) -> String {
        guard let v else { return "—" }
        let gib = Double(v) / 1_073_741_824
        return gib.formatted(.number.precision(.fractionLength(1))) + " GiB"
    }

    static func context(_ tokens: Int?) -> String {
        guard let tokens else { return "—" }
        if tokens >= 1_000_000 {
            return (Double(tokens) / 1_000_000).formatted(.number.precision(.fractionLength(2))) + "M"
        }
        if tokens >= 1000 {
            return (Double(tokens) / 1000).formatted(.number.precision(.fractionLength(tokens % 1000 == 0 ? 0 : 1))) + "K"
        }
        return tokens.formatted()
    }

    /// Token counts at the round context sizes splash reports ("4K",
    /// "16K", "32K", "1M"): binary K/M, the way those sizes are spoken.
    /// Odd counts fall back to `context`'s decimal rendering.
    static func tokens(_ count: Int) -> String {
        if count >= 1_048_576, count % 1_048_576 == 0 {
            return "\(count / 1_048_576)M"
        }
        if count >= 1024, count % 1024 == 0 {
            return "\(count / 1024)K"
        }
        return context(count)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        if h > 0 { return "\(h)h \(m)m" }
        if m > 0 { return "\(m)m \(s % 60)s" }
        return "\(s)s"
    }
}
