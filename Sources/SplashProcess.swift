import Foundation
import AppKit
import SwiftUI

/// The flyout's appearance, from Settings: follow the system, force light,
/// or force dark.
enum UITheme: String, Codable, CaseIterable {
    case system, light, dark

    /// The SwiftUI scheme to force, or nil to follow the system.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var label: String {
        switch self {
        case .system: return String(localized: "System (default)")
        case .light: return String(localized: "Light")
        case .dark: return String(localized: "Dark")
        }
    }
}

/// What the menu bar's status item shows besides the Splash mark
/// (Settings › App › "Menu bar shows").
enum MenuBarDisplayMode: String, Codable, CaseIterable {
    /// The live token rate while generating; a dot while serving or
    /// starting. The default, and what every earlier version shows.
    case speed
    /// The served model's short name, e.g. "Qwen3.8-27B".
    case model
    /// The last finished request's output tokens, e.g. "2,341 tok".
    case lastTokens
    /// The Splash mark alone — no text.
    case iconOnly

    var label: String {
        switch self {
        case .speed: return String(localized: "Speed (default)")
        case .model: return String(localized: "Model name")
        case .lastTokens: return String(localized: "Last request tokens")
        case .iconOnly: return String(localized: "Icon only")
        }
    }
}

/// How a dead splash process died: an exit code or a signal (a signal's
/// number, e.g. 9 for SIGKILL, is what `terminationStatus` holds then).
struct CrashInfo: Equatable {
    let code: Int32
    let bySignal: Bool
    /// Set when the process never started at all (spawn failed); `code` is
    /// meaningless then.
    var note: String? = nil

    var description: String {
        if let note { return note }
        return bySignal
            ? String(localized: "killed by signal \(code)")
            : String(localized: "exited with code \(code)")
    }
}

enum SplashState: Equatable {
    case stopped
    case starting
    case running
    case crashed(CrashInfo)

    var label: String {
        switch self {
        case .stopped: return String(localized: "stopped")
        case .starting: return String(localized: "starting")
        case .running: return String(localized: "running")
        case .crashed: return String(localized: "crashed")
        }
    }
}

/// A banner notification Splash Menu Bar can post; each is switchable in
/// Settings (the Notifications tab).
enum NotificationKind: String, Codable, CaseIterable {
    case requestFinished
    case requestStuck
    case modelReady
    case thermal
    case weightsReleased
    case crash
    case appUpdate

    /// The kind's default: on, except "request finished" — a banner after
    /// every slower chat turn should be opted into, while the others
    /// announce something worth knowing (a download finished, the Mac is
    /// throttling, the server died).
    var defaultEnabled: Bool { self != .requestFinished }
}

/// The `--strict-thinking` mode (Settings › Server › "Finish thinking").
/// splash 1.7.8+ knows the bare flag (= on); 1.8.1 added the off/auto
/// values, so off and auto only pass a flag where the server understands
/// one.
enum StrictThinkingMode: String, Codable, CaseIterable {
    case off, auto, on
}

/// The `--ple-file-cache` mode (Settings › Server › "PLE file cache").
/// splash 1.8.0 added the flag (= on); 1.8.1 added the off/auto values.
/// Omitting the flag means the server's default — auto on 1.8.1+.
enum PleFileCacheMode: String, Codable, CaseIterable {
    case off, auto, on
}

/// Parameters for the `splash serve` command line.
struct SplashConfig: Codable, Equatable {
    var model: String
    var port: Int
    var maxMemory: String?      // --max-memory, e.g. "28G"
    var idleRelease: String?    // --idle-release, e.g. "off" (default 10m)
    var maxContext: String?     // --max-context, e.g. "100K"
    var languageOnly: Bool = false      // --language-only
    var kvFormat: String?       // --kv-format: "int8" (default) | "bf16" | "nvfp4" (Qwen4-35B-A3B's 4-bit KV, splash 1.8.0+) | "q4_gs32_zpf16" (Muse Glimmer 1.5's 4-bit KV, splash 1.9.1+)
    var stateFormat: String?    // --state-format: "fp32" (default) | "bf16"
    var disableANE: Bool = false        // --disable-ane
    var maxCacheDisk: String?   // --max-cache-disk, e.g. "16G" ("0" turns it off)
    var persistentCache: Bool = false   // --persistent-cache
    /// --ple-file-cache (splash 1.8.0+ on; the off/auto values 1.8.1+): read
    /// an MLX checkpoint's streamed PLE table through the macOS file cache.
    var pleFileCacheMode: PleFileCacheMode = .off
    /// --expert-file-cache on (splash 1.9.1+): a model that streams experts
    /// from the SSD reads them through the macOS file cache during decode.
    /// Off is the server's default and leaves the flag out.
    var expertFileCache: Bool = false
    /// --draft-model (splash 1.9.1+): a Hub repository or local directory
    /// for the speculative-decoding draft, e.g. Muse Glimmer's packed INT4
    /// assistant; nil = the family's default draft.
    var draftModel: String?
    /// --max-concurrent-requests: requests the engine runs at once,
    /// 1–64 (nil = the server's default, 4). splash 1.9.0 raised the cap
    /// from 8; older or unknown versions refuse more than 8, so they get
    /// the cap instead.
    var maxConcurrentRequests: Int?
    /// --gpu-share (splash 1.8.1+): the share of the time the engine keeps
    /// the GPU at work, 50–100 (nil = the server's default, 100 — no pauses).
    var gpuShare: Int?
    /// --decode-gap (splash 1.9.0+): prompt step time in whole
    /// milliseconds, 1–30000 (nil = the server's default, 500): the
    /// longest a new prompt's prefill step runs while other requests
    /// generate, and the longest the generation steps between them may
    /// take. Lower keeps other answers' output smoother and slows prompt
    /// processing; higher the reverse.
    var decodeGap: Int?
    var samplingDefaults: String?       // --sampling-default pairs: "temperature=0.7 top_p=0.9"
    var activations: String?            // --activations: "bf16" (nil = auto)
    var verifyRows: String?             // --verify-rows: "all" (nil = auto)
    var cachedStates: String?           // --cached-states: "exact" (nil = int8)
    var recalibrateANE: Bool = false    // --recalibrate-ane (never with --disable-ane)
    var weights: String?                // --weights: "auto" (nil = original)
    var shutdownTimeout: Int?           // --shutdown-timeout in seconds (nil = 5 s)
    var cacheHistorySpacing: String?    // --cache-history-spacing, e.g. "4K" (nil = 8K; splash 1.7.5+)
    /// --loop-adapter: a looped Qwen4-35B-A3B adapter's folder, local (splash
    /// 1.7.7+) or a Hub path as OWNER/REPO:FOLDER (1.7.8+); nil = none.
    var loopAdapter: String?
    /// --thinking-token-budget (splash 1.7.2+): the most thinking tokens a
    /// request that sets no `thinking_token_budget` of its own may spend,
    /// after which its thinking closes (nil = no cap, the server's default).
    /// A Messages request with adaptive thinking takes this budget; one with
    /// enabled thinking keeps its own `budget_tokens`.
    var thinkingTokenBudget: Int?
    /// --lora (splash 1.8.1+): a local PEFT LoRA adapter directory, applied
    /// at runtime without changing the model's weights; nil = none.
    var lora: String?
    /// Extra `splash serve` arguments (Settings › Server › "Extra
    /// arguments"), appended after the generated ones; nil/blank = none.
    /// The flags the app generates itself (--model, --port, --api-key,
    /// --host) never pass from this field.
    var extraArgs: String?
    /// --host 0.0.0.0 (Settings › Server › "Reachable from the local
    /// network"): serve on every interface so other machines can reach
    /// the server; the app keeps polling 127.0.0.1. Needs an API key.
    var lanAccess: Bool = false
    /// --allowed-host (repeatable), comma-separated (Settings › Server ›
    /// "Allowed hosts"): additional HTTP Host names splash accepts, e.g.
    /// the Mac's .local name; nil/blank = none.
    var allowedHosts: String?
    /// Per-model draft model, LoRA directory and extra arguments, keyed
    /// by model id. The effective `draftModel`/`lora`/`extraArgs` above
    /// always belong to `model`; a switch moves them in and out of here
    /// (AppDelegate.switchModel, SettingsModel's model field).
    var modelOverrides: [String: ModelOverride] = [:]

    /// Records the three per-model values under `model`, removing an
    /// all-blank entry.
    mutating func setModelOverride(_ override: ModelOverride?, for model: String) {
        if let override, !override.isEmpty {
            modelOverrides[model] = override
        } else {
            modelOverrides.removeValue(forKey: model)
        }
    }
    /// --strict-thinking (splash 1.7.8+; the off/auto values 1.8.1+): never
    /// end a reply while the model is still thinking.
    var strictThinkingMode: StrictThinkingMode = .off
    /// Start with `--revision` set to the commit of the model's newest
    /// complete snapshot in the Hugging Face cache, so a new commit on the
    /// repository's default branch is not downloaded over the copy already
    /// on disk. Off by default, when splash follows the default branch as
    /// it does from a terminal. With nothing fully in the cache there is no
    /// revision to pin, so the first start downloads as usual and only
    /// restarts after are pinned.
    var pinModelVersion: Bool = false
    /// App setting, not a splash flag: seconds between /status polls, i.e.
    /// how often the flyout and menu bar refresh.
    var refreshInterval: Double = 2
    /// App setting, not a splash flag: minutes of generation the tok/s
    /// graph spans.
    var graphMinutes: Int = 5
    /// App setting, not a splash flag: poll at the UI refresh rate while a
    /// request is in flight (or the flyout is open, or the server is
    /// starting) and only every 10 s when idle, to save battery. Off = the
    /// fixed UI refresh interval applies at all times.
    var adaptivePolling: Bool = true
    /// App setting, not a splash flag: what the menu bar shows next to
    /// the Splash mark — the live speed (default), the served model's
    /// short name, the last finished request's output tokens, or the
    /// mark alone.
    var menuBarDisplay: MenuBarDisplayMode = .speed
    /// App setting, not a splash flag: if splash exits on its own, start it
    /// again (up to `SplashProcess.maxAutoRestarts` attempts in a row before
    /// giving up; a manual Start resets the count).
    var autoRestart: Bool = false
    /// App setting, not a splash flag: start `splash serve` when the app
    /// launches. Off by default, so a first launch doesn't download a model
    /// the user never picked; the flyout shows a setup tip instead.
    var startServerOnLaunch: Bool = false
    /// App setting, not a splash flag: start the app (and with it the
    /// server) at login, registered via `SMAppService.mainApp`.
    var launchAtLogin: Bool = false
    /// App setting, not a splash flag: look for newer Splash Menu Bar and
    /// splash releases (GitHub) at launch and every 4 hours, and show the
    /// update cards. The first launch asks; Settings → App toggles it.
    var checkForUpdates: Bool = true
    /// App setting, not a splash flag: which of the app's banner
    /// notifications post, keyed by `NotificationKind.rawValue` (Settings ›
    /// Notifications). An absent entry means the kind's `defaultEnabled`:
    /// everything on, "request finished" off. A plain [String: Bool] on
    /// purpose: a [NotificationKind: Bool] would encode as a JSON array of
    /// pairs, not an object.
    var notifications: [String: Bool] = [:]

    /// Whether the banner of `kind` posts: the stored choice, else the
    /// kind's default.
    func notificationsEnabled(_ kind: NotificationKind) -> Bool {
        notifications[kind.rawValue] ?? kind.defaultEnabled
    }
    /// App setting, not a splash flag: the flyout is pinned open (it comes
    /// back pinned across app restarts).
    var panelPinned: Bool = false
    /// App setting, not a splash flag: where the pinned flyout sits — its
    /// top-left corner (x = left edge, y = top edge in screen coordinates) —
    /// so a restart drops it back where the user dragged it.
    var pinnedPanelTopLeft: PanelTopLeft? = nil
    /// App setting, not a splash flag: the flyout's appearance.
    var theme: UITheme = .system
    /// App setting, not a splash flag: the unit chip temperatures show in.
    /// .system (the default) follows the computer's Language & Region
    /// settings; the other cases override it.
    var temperatureUnit: TemperatureUnit = .system
    /// App setting, not a splash flag: user-picked colors for the flyout's
    /// gauges, by gauge id (tok/prefill/cached/gpu/cpu/mem/graph/ttft/itl) as
    /// "#RRGGBB" hex — nil for a gauge = its default color.
    var gaugeColors: [String: String] = [:]
    /// App setting, not a splash flag: whether the flyout's gauge section
    /// (the tok/s, prefill and cached rings plus the GPU/CPU/RAM bars) is
    /// expanded — the user's show/hide choice, remembered between launches.
    var gaugesExpanded: Bool = true
    /// App setting, not a splash flag: whether the flyout's graph section
    /// (the tabbed metric sparkline) is expanded.
    var graphExpanded: Bool = true
    /// App setting, not a splash flag: whether the flyout's LAST REQUEST
    /// section (figures for the most recently finished request) is expanded.
    var lastRequestExpanded: Bool = true
    /// App setting, not a splash flag: whether the flyout's LOAD section
    /// (server-wide totals and averages) is expanded.
    var loadExpanded: Bool = true
    /// App setting, not a splash flag: whether the flyout's TODAY section
    /// (aggregates since midnight) is expanded.
    var todayExpanded: Bool = true
    /// App setting, not a splash flag: whether the flyout's SERVER section
    /// (what splash reports: inputs, cache, health and weights) is expanded.
    var serverExpanded: Bool = true
    /// App setting, not a splash flag: whether the flyout's QUICK SETTINGS
    /// section (the model and the controls that change how the server runs)
    /// is expanded.
    var quickSettingsExpanded: Bool = true
    /// App setting, not a splash flag: whether the flyout's gauge section is
    /// shown at all — the Settings toggle; false hides the section entirely
    /// (header included), independent of the chevron's expanded state.
    var gaugesShown: Bool = true
    /// App setting, not a splash flag: whether the flyout's graph section is
    /// shown at all (Settings toggle).
    var graphShown: Bool = true
    /// App setting, not a splash flag: whether the flyout's LAST REQUEST
    /// section is shown at all (Settings toggle).
    var lastRequestShown: Bool = true
    /// App setting, not a splash flag: whether the flyout's LOAD section is
    /// shown at all (Settings toggle).
    var loadShown: Bool = true
    /// App setting, not a splash flag: whether the flyout's TODAY section is
    /// shown at all (Settings toggle).
    var todayShown: Bool = true
    /// App setting, not a splash flag: whether the flyout's SERVER section
    /// is shown at all (Settings toggle).
    var serverShown: Bool = true
    /// App setting, not a splash flag: whether the flyout's QUICK SETTINGS
    /// section is shown at all (Settings toggle).
    var quickSettingsShown: Bool = true

    /// A persisted top-left screen corner.
    struct PanelTopLeft: Codable, Equatable {
        var x: Double
        var y: Double
    }

    /// The draft model, LoRA directory and extra arguments one model was
    /// configured with — keyed by model id in `modelOverrides`, so a
    /// switch no longer hands one model's draft or adapter to another.
    struct ModelOverride: Codable, Equatable {
        var draftModel: String?
        var lora: String?
        var extraArgs: String?

        /// Whether all three are blank — such an entry is dropped.
        var isEmpty: Bool { draftModel == nil && lora == nil && extraArgs == nil }
    }

    /// The pre-1.8.1 Bool keys, read-only: the mode fields replaced their
    /// stored properties, so the synthesized CodingKeys no longer carries
    /// them, and they are never written back (encoding writes the new keys
    /// only).
    enum LegacyCodingKeys: String, CodingKey {
        case strictThinking, pleFileCache
    }

    static let refreshIntervalChoices: [Double] = [0.5, 1, 2, 5, 10]
    static let graphMinutesChoices: [Int] = [1, 3, 5, 10, 15, 30]
    /// Samples kept for the graph: the longest span at the fastest refresh.
    static let maxGraphSamples = Int(Double(graphMinutesChoices.max()! * 60)
                                     / refreshIntervalChoices.min()!)

    /// How many of the latest samples the graph plots. Total over any
    /// stored values (the memberwise init skips load()'s sanitizing): the
    /// interval and span clamp to the pickers' ranges, as sanitize does, so
    /// a zero interval can't turn the division into `Int(+inf)`.
    var graphSampleWindow: Int {
        let interval = refreshInterval.isNaN
            ? 2
            : min(max(refreshInterval, Self.refreshIntervalChoices.min()!),
                  Self.refreshIntervalChoices.max()!)
        let minutes = min(max(graphMinutes, Self.graphMinutesChoices.min()!),
                          Self.graphMinutesChoices.max()!)
        return max(2, Int((Double(minutes * 60) / interval).rounded()))
    }

    static let `default` = SplashConfig(
        model: "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M",
        port: 8000,
        maxMemory: nil,
        idleRelease: nil,
        maxContext: nil,
        languageOnly: false,
        kvFormat: nil,
        stateFormat: nil,
        disableANE: false,
        maxCacheDisk: nil,
        persistentCache: false,
        maxConcurrentRequests: nil,
        samplingDefaults: nil,
        activations: nil,
        verifyRows: nil,
        cachedStates: nil,
        recalibrateANE: false
    )

    init(model: String,
         port: Int,
         maxMemory: String? = nil,
         idleRelease: String? = nil,
         maxContext: String? = nil,
         languageOnly: Bool = false,
         kvFormat: String? = nil,
         stateFormat: String? = nil,
         disableANE: Bool = false,
         maxCacheDisk: String? = nil,
         persistentCache: Bool = false,
         maxConcurrentRequests: Int? = nil,
         gpuShare: Int? = nil,
         decodeGap: Int? = nil,
         samplingDefaults: String? = nil,
         activations: String? = nil,
         verifyRows: String? = nil,
         cachedStates: String? = nil,
         recalibrateANE: Bool = false,
         weights: String? = nil,
         shutdownTimeout: Int? = nil,
         cacheHistorySpacing: String? = nil,
         loopAdapter: String? = nil,
         thinkingTokenBudget: Int? = nil,
         lora: String? = nil,
         extraArgs: String? = nil,
         lanAccess: Bool = false,
         allowedHosts: String? = nil,
         modelOverrides: [String: ModelOverride] = [:],
         strictThinkingMode: StrictThinkingMode = .off,
         pleFileCacheMode: PleFileCacheMode = .off,
         expertFileCache: Bool = false,
         draftModel: String? = nil,
         pinModelVersion: Bool = false,
         refreshInterval: Double = 2,
         graphMinutes: Int = 5,
         adaptivePolling: Bool = true,
         menuBarDisplay: MenuBarDisplayMode = .speed,
         autoRestart: Bool = false,
         startServerOnLaunch: Bool = false,
         launchAtLogin: Bool = false,
         checkForUpdates: Bool = true,
         panelPinned: Bool = false,
         pinnedPanelTopLeft: PanelTopLeft? = nil,
         theme: UITheme = .system,
         temperatureUnit: TemperatureUnit = .system,
         gaugeColors: [String: String] = [:],
         notifications: [String: Bool] = [:],
         gaugesExpanded: Bool = true,
         graphExpanded: Bool = true,
         lastRequestExpanded: Bool = true,
         loadExpanded: Bool = true,
         todayExpanded: Bool = true,
         serverExpanded: Bool = true,
         gaugesShown: Bool = true,
         graphShown: Bool = true,
         lastRequestShown: Bool = true,
         loadShown: Bool = true,
         todayShown: Bool = true,
         serverShown: Bool = true,
         quickSettingsExpanded: Bool = true,
         quickSettingsShown: Bool = true) {
        self.model = model
        self.port = port
        self.maxMemory = maxMemory
        self.idleRelease = idleRelease
        self.maxContext = maxContext
        self.languageOnly = languageOnly
        self.kvFormat = kvFormat
        self.stateFormat = stateFormat
        self.disableANE = disableANE
        self.maxCacheDisk = maxCacheDisk
        self.persistentCache = persistentCache
        self.maxConcurrentRequests = maxConcurrentRequests
        self.gpuShare = gpuShare
        self.decodeGap = decodeGap
        self.samplingDefaults = samplingDefaults
        self.activations = activations
        self.verifyRows = verifyRows
        self.cachedStates = cachedStates
        self.recalibrateANE = recalibrateANE
        self.weights = weights
        self.shutdownTimeout = shutdownTimeout
        self.cacheHistorySpacing = cacheHistorySpacing
        self.loopAdapter = loopAdapter
        self.thinkingTokenBudget = thinkingTokenBudget
        self.lora = lora
        self.extraArgs = extraArgs
        self.lanAccess = lanAccess
        self.allowedHosts = allowedHosts
        self.modelOverrides = modelOverrides
        self.strictThinkingMode = strictThinkingMode
        self.pleFileCacheMode = pleFileCacheMode
        self.expertFileCache = expertFileCache
        self.draftModel = draftModel
        self.pinModelVersion = pinModelVersion
        self.refreshInterval = refreshInterval
        self.graphMinutes = graphMinutes
        self.adaptivePolling = adaptivePolling
        self.menuBarDisplay = menuBarDisplay
        self.autoRestart = autoRestart
        self.startServerOnLaunch = startServerOnLaunch
        self.launchAtLogin = launchAtLogin
        self.checkForUpdates = checkForUpdates
        self.panelPinned = panelPinned
        self.pinnedPanelTopLeft = pinnedPanelTopLeft
        self.theme = theme
        self.temperatureUnit = temperatureUnit
        self.gaugeColors = gaugeColors
        self.notifications = notifications
        self.gaugesExpanded = gaugesExpanded
        self.graphExpanded = graphExpanded
        self.lastRequestExpanded = lastRequestExpanded
        self.loadExpanded = loadExpanded
        self.todayExpanded = todayExpanded
        self.serverExpanded = serverExpanded
        self.gaugesShown = gaugesShown
        self.graphShown = graphShown
        self.lastRequestShown = lastRequestShown
        self.loadShown = loadShown
        self.todayShown = todayShown
        self.serverShown = serverShown
        self.quickSettingsExpanded = quickSettingsExpanded
        self.quickSettingsShown = quickSettingsShown
    }

    /// Tolerates older/minimal config files: every field beyond model and
    /// port is optional at decode time.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // The legacy Bool keys live in their own container over the same
        // JSON object: no stored properties stand behind them anymore.
        let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
        // Only model and port are required. Every other field is read
        // leniently (decodeLenient): a wrong JSON type for one setting
        // reads as its default instead of failing the whole decode and
        // quarantining a file that is otherwise fine.
        model = try c.decode(String.self, forKey: .model)
        port = try c.decode(Int.self, forKey: .port)
        maxMemory = c.decodeLenient(String.self, forKey: .maxMemory)
        idleRelease = c.decodeLenient(String.self, forKey: .idleRelease)
        maxContext = c.decodeLenient(String.self, forKey: .maxContext)
        languageOnly = c.decodeLenient(Bool.self, forKey: .languageOnly) ?? false
        kvFormat = c.decodeLenient(String.self, forKey: .kvFormat)
        stateFormat = c.decodeLenient(String.self, forKey: .stateFormat)
        disableANE = c.decodeLenient(Bool.self, forKey: .disableANE) ?? false
        maxCacheDisk = c.decodeLenient(String.self, forKey: .maxCacheDisk)
        persistentCache = c.decodeLenient(Bool.self, forKey: .persistentCache) ?? false
        maxConcurrentRequests = c.decodeLenient(Int.self, forKey: .maxConcurrentRequests)
        // A hand-edited file can carry any number: only splash's 50–100 is
        // a share it accepts, and anything else — out of range or a wrong
        // JSON type — reads as nil (the server's default) rather than
        // clamping or quarantining the file.
        gpuShare = (try? c.decodeIfPresent(Int.self, forKey: .gpuShare))
            .flatMap { (50...100).contains($0) ? $0 : nil }
        // The same leniency for splash 1.9.0's step time: only a whole
        // 1–30000 ms is a gap the server accepts, and anything else — out
        // of range or a wrong JSON type — reads as nil (the server's
        // 500 ms default) rather than quarantining the file.
        decodeGap = (try? c.decodeIfPresent(Int.self, forKey: .decodeGap))
            .flatMap { (1...30000).contains($0) ? $0 : nil }
        samplingDefaults = c.decodeLenient(String.self, forKey: .samplingDefaults)
        activations = c.decodeLenient(String.self, forKey: .activations)
        verifyRows = c.decodeLenient(String.self, forKey: .verifyRows)
        cachedStates = c.decodeLenient(String.self, forKey: .cachedStates)
        recalibrateANE = c.decodeLenient(Bool.self, forKey: .recalibrateANE) ?? false
        weights = c.decodeLenient(String.self, forKey: .weights)
        // A hand-edited file can carry any number: clamp to splash's 0–15.
        shutdownTimeout = c.decodeLenient(Int.self, forKey: .shutdownTimeout)
            .map { min(max($0, 0), 15) }
        cacheHistorySpacing = c.decodeLenient(String.self, forKey: .cacheHistorySpacing)
        loopAdapter = c.decodeLenient(String.self, forKey: .loopAdapter)
        // The same leniency for the thinking budget: a positive token count
        // is the only budget a request can carry (0 and negatives mean no
        // cap, which nil already says), and anything else — 0, a negative,
        // or a wrong JSON type — reads as nil (the server's own default, no
        // cap) rather than quarantining the file.
        thinkingTokenBudget = (try? c.decodeIfPresent(Int.self, forKey: .thinkingTokenBudget))
            .flatMap { $0 > 0 ? $0 : nil }
        // The LoRA directory is a hand-editable path: trimmed, blank (or a
        // wrong JSON type) = none.
        if let raw = try? c.decodeIfPresent(String.self, forKey: .lora) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            lora = trimmed.isEmpty ? nil : trimmed
        } else {
            lora = nil
        }
        // The Extra arguments field is a hand-editable command-line tail:
        // trimmed, blank (or a wrong JSON type) = none.
        if let raw = try? c.decodeIfPresent(String.self, forKey: .extraArgs) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            extraArgs = trimmed.isEmpty ? nil : trimmed
        } else {
            extraArgs = nil
        }
        lanAccess = c.decodeLenient(Bool.self, forKey: .lanAccess) ?? false
        // The allowed hosts are hand-editable names: trimmed, blank (or a
        // wrong JSON type) = none.
        if let raw = try? c.decodeIfPresent(String.self, forKey: .allowedHosts) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            allowedHosts = trimmed.isEmpty ? nil : trimmed
        } else {
            allowedHosts = nil
        }
        modelOverrides = c.decodeLenient([String: ModelOverride].self,
                                         forKey: .modelOverrides) ?? [:]
        // splash 1.8.1's mode keys replace the pre-1.8.1 Bool keys. The new
        // key wins even when its value is unrecognised — a bad string falls
        // back to the default instead of quarantining the file, as
        // menuBarDisplay's does — and the legacy Bool migrates true → on,
        // false/absent → off (a wrong-typed legacy value reads as off).
        if c.contains(.strictThinkingMode) {
            strictThinkingMode = (try? c.decodeIfPresent(StrictThinkingMode.self,
                                                         forKey: .strictThinkingMode)) ?? .off
        } else {
            strictThinkingMode = ((try? legacy.decodeIfPresent(Bool.self,
                                                               forKey: .strictThinking)) ?? false)
                ? .on : .off
        }
        if c.contains(.pleFileCacheMode) {
            pleFileCacheMode = (try? c.decodeIfPresent(PleFileCacheMode.self,
                                                       forKey: .pleFileCacheMode)) ?? .off
        } else {
            pleFileCacheMode = ((try? legacy.decodeIfPresent(Bool.self,
                                                             forKey: .pleFileCache)) ?? false)
                ? .on : .off
        }
        expertFileCache = (try? c.decodeIfPresent(Bool.self, forKey: .expertFileCache)) ?? false
        // The draft is a hand-editable repository or path: trimmed, blank
        // (or a wrong JSON type) = the family's default.
        if let raw = try? c.decodeIfPresent(String.self, forKey: .draftModel) {
            let trimmed = raw.trimmingCharacters(in: .whitespaces)
            draftModel = trimmed.isEmpty ? nil : trimmed
        } else {
            draftModel = nil
        }
        pinModelVersion = c.decodeLenient(Bool.self, forKey: .pinModelVersion) ?? false
        let interval = c.decodeLenient(Double.self, forKey: .refreshInterval) ?? 2
        refreshInterval = min(max(interval, 0.25), 60)
        let minutes = c.decodeLenient(Int.self, forKey: .graphMinutes) ?? 5
        graphMinutes = min(max(minutes, 1), Self.graphMinutesChoices.max()!)
        adaptivePolling = c.decodeLenient(Bool.self, forKey: .adaptivePolling) ?? true
        // A hand-edited file can carry a value the app doesn't know;
        // try? falls back to the default rather than quarantining the file.
        menuBarDisplay = (try? c.decodeIfPresent(MenuBarDisplayMode.self, forKey: .menuBarDisplay)) ?? .speed
        autoRestart = c.decodeLenient(Bool.self, forKey: .autoRestart) ?? false
        startServerOnLaunch = c.decodeLenient(Bool.self, forKey: .startServerOnLaunch) ?? false
        launchAtLogin = c.decodeLenient(Bool.self, forKey: .launchAtLogin) ?? false
        checkForUpdates = c.decodeLenient(Bool.self, forKey: .checkForUpdates) ?? true
        notifications = c.decodeLenient([String: Bool].self, forKey: .notifications) ?? [:]
        panelPinned = c.decodeLenient(Bool.self, forKey: .panelPinned) ?? false
        pinnedPanelTopLeft = c.decodeLenient(PanelTopLeft.self, forKey: .pinnedPanelTopLeft)
        theme = (try? c.decodeIfPresent(UITheme.self, forKey: .theme)) ?? .system
        temperatureUnit = (try? c.decodeIfPresent(TemperatureUnit.self, forKey: .temperatureUnit)) ?? .system
        gaugeColors = c.decodeLenient([String: String].self, forKey: .gaugeColors) ?? [:]
        // Files from before the sections were collapsible load expanded and
        // shown (the unshipped single stats-flag build's key is ignored).
        gaugesExpanded = c.decodeLenient(Bool.self, forKey: .gaugesExpanded) ?? true
        graphExpanded = c.decodeLenient(Bool.self, forKey: .graphExpanded) ?? true
        lastRequestExpanded = c.decodeLenient(Bool.self, forKey: .lastRequestExpanded) ?? true
        loadExpanded = c.decodeLenient(Bool.self, forKey: .loadExpanded) ?? true
        todayExpanded = c.decodeLenient(Bool.self, forKey: .todayExpanded) ?? true
        serverExpanded = c.decodeLenient(Bool.self, forKey: .serverExpanded) ?? true
        gaugesShown = c.decodeLenient(Bool.self, forKey: .gaugesShown) ?? true
        graphShown = c.decodeLenient(Bool.self, forKey: .graphShown) ?? true
        lastRequestShown = c.decodeLenient(Bool.self, forKey: .lastRequestShown) ?? true
        loadShown = c.decodeLenient(Bool.self, forKey: .loadShown) ?? true
        todayShown = c.decodeLenient(Bool.self, forKey: .todayShown) ?? true
        serverShown = c.decodeLenient(Bool.self, forKey: .serverShown) ?? true
        quickSettingsExpanded = c.decodeLenient(Bool.self, forKey: .quickSettingsExpanded) ?? true
        quickSettingsShown = c.decodeLenient(Bool.self, forKey: .quickSettingsShown) ?? true
    }

    /// The user-picked color for a gauge, parsed from its stored hex; nil =
    /// the gauge's default.
    func gaugeColor(id: String) -> Color? {
        guard let hex = gaugeColors[id] else { return nil }
        return Color(hex: hex)
    }

    /// Overridable in tests; production always uses the home directory.
    static var configURLOverride: URL?

    static var configURL: URL {
        configURLOverride ?? URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent(".splashmenubar.json")
    }

    /// Loads the saved config. A file that can't be read or parsed is
    /// moved aside to `~/.splashmenubar.json.bak` (so it can be inspected
    /// instead of being silently discarded) and `warning` says why the
    /// defaults are in use — the caller surfaces it.
    static func load() -> (config: SplashConfig, warning: String?) {
        let data: Data
        do {
            data = try Data(contentsOf: configURL)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return (.default, nil)   // no file yet: first launch
        } catch {
            // The file exists but can't be read (permissions, I/O): that is
            // not a first launch, so the user is told and the file is set
            // aside rather than silently replaced by the defaults.
            return (.default, unreadableWarning(moved: quarantineCorruptConfig()))
        }
        guard let raw = try? JSONDecoder().decode(SplashConfig.self, from: data) else {
            return (.default, unreadableWarning(moved: quarantineCorruptConfig()))
        }
        return (sanitize(migrateModelOverrides(raw)), nil)
    }

    /// A file from before per-model overrides carries the draft, LoRA
    /// and extra arguments for whatever model it names: move them under
    /// that model, so switching away from it and back keeps them. The
    /// decode itself stays faithful — this is a load-time step, and the
    /// next save writes the dict out.
    static func migrateModelOverrides(_ cfg: SplashConfig) -> SplashConfig {
        var c = cfg
        guard c.modelOverrides.isEmpty,
              c.draftModel != nil || c.lora != nil || c.extraArgs != nil else { return c }
        c.modelOverrides[c.model] = ModelOverride(draftModel: c.draftModel,
                                                  lora: c.lora,
                                                  extraArgs: c.extraArgs)
        return c
    }

    /// The load warning; claims the move only when it happened.
    private static func unreadableWarning(moved: Bool) -> String {
        "Saved settings could not be read, so the defaults are in use. "
            + (moved
               ? "The unreadable file was moved to ~/.splashmenubar.json.bak."
               : "The unreadable file could not be moved aside and will be "
                 + "replaced by the next change.")
    }

    /// The file is hand-editable, so valid JSON can still carry out-of-range
    /// values. In particular `refreshInterval` ≤ 0 would trap the poll loop
    /// (the UInt64 nanoseconds conversion) and the graph window (division by
    /// zero), so clamp it to the picker's range; port, graph minutes and
    /// the concurrency cap to theirs — the cap splash 1.9.0 allows, 1–64.
    private static func sanitize(_ cfg: SplashConfig) -> SplashConfig {
        var c = cfg
        c.refreshInterval = min(max(c.refreshInterval,
                                    refreshIntervalChoices.min()!),
                                refreshIntervalChoices.max()!)
        c.port = min(max(c.port, 1), 65535)
        c.maxConcurrentRequests = c.maxConcurrentRequests.map { min(max($0, 1), 64) }
        c.graphMinutes = min(max(c.graphMinutes,
                                 graphMinutesChoices.min()!),
                             graphMinutesChoices.max()!)
        return c
    }

    /// Moves an unreadable config out of the way; a newer corrupt file
    /// replaces an older .bak. `false` when the move didn't happen.
    private static func quarantineCorruptConfig() -> Bool {
        let fm = FileManager.default
        let bak = configURL.deletingPathExtension().appendingPathExtension("json.bak")
        try? fm.removeItem(at: bak)
        return (try? fm.moveItem(at: configURL, to: bak)) != nil
    }

    /// Writes the config to disk (atomically, so a crash mid-write can't
    /// corrupt it). `false` with `saveError` set when it couldn't — the
    /// caller reports that instead of claiming success.
    @discardableResult
    mutating func save() -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            // saveError is transient state, not a setting: a copy without it
            // is what the synthesized encoding sees, so a failed save never
            // leaves its message in the next successful file.
            var persisted = self
            persisted.saveError = nil
            try encoder.encode(persisted).write(to: Self.configURL, options: .atomic)
            saveError = nil
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    /// The last write failure, when `save()` returned false.
    private(set) var saveError: String?

    /// The earliest splash that knows `--thinking-token-budget`, the
    /// version-gate for it. The release notes first name the flag in 1.7.2
    /// (and repeat it in 1.7.3), both times as an option that already
    /// exists — no note introduces it — so the flag is treated as known
    /// from 1.7.2 on; an older or unknown version omits it and keeps its
    /// own default (no cap).
    static let thinkingTokenBudgetGate = "1.7.2"

    /// The first splash that knows `--gpu-share` and `POST /v1/gpu-share`
    /// (Energy mode): an older or unknown version omits the flag.
    static let gpuShareGate = "1.8.1"

    /// The full `splash serve` argument list for this configuration, as it
    /// would launch from an install of `launchVersion` — the version of the
    /// CLI or bundle about to run, nil when it can't be determined. The
    /// splash 1.8.1 options (`--strict-thinking off|auto`,
    /// `--ple-file-cache off|auto`, `--gpu-share`, `--lora`) are gated on
    /// it: an older or unknown version omits what it doesn't know, except
    /// bare `--strict-thinking` (on), which every splash 1.7.8+ accepts.
    /// `--shutdown-timeout 0` is gated on 1.8.2 the same way: earlier
    /// versions failed a start with it, so they keep the 5 s default.
    /// splash 1.9.0's `--decode-gap` passes only there (older and unknown
    /// versions keep the 500 ms default), and so does a
    /// `--max-concurrent-requests` above 8: those versions refuse more
    /// than 8, so they get the 8 cap instead. splash 1.9.1's
    /// `--kv-format q4_gs32_zpf16` (Muse Glimmer 1.5 only),
    /// `--expert-file-cache on` and `--draft-model` pass only on 1.9.1+.
    /// `--thinking-token-budget` passes on 1.7.2+ only
    /// (`thinkingTokenBudgetGate`); an older or unknown version keeps its
    /// own default, no cap.
    func serveArguments(launchVersion: String?) -> [String] {
        var args = ["splash", "serve", "--model", model, "--port", String(port)]
        // --host 0.0.0.0 (Settings › Server › "Reachable from the local
        // network"): splash knows it since 1.0.2 — far below the app's
        // oldest gate — so it passes ungated. The app keeps polling
        // 127.0.0.1.
        if lanAccess { args += ["--host", "0.0.0.0"] }
        // --allowed-host is repeatable: one flag per comma-separated name.
        for host in Self.allowedHostNames(allowedHosts) {
            args += ["--allowed-host", host]
        }
        if let v = clean(maxMemory) { args += ["--max-memory", v] }
        if let v = clean(idleRelease) { args += ["--idle-release", v] }
        if let v = clean(maxContext) { args += ["--max-context", v] }
        if languageOnly { args.append("--language-only") }
        // NVFP4 is the 4-bit KV Qwen4-35B-A3B was trained with; splash
        // refuses a start with it on any other model, so a 4-bit choice
        // made there leaves the command line of every other model, which
        // starts on int8 (splash 1.8.0+).
        // q4_gs32_zpf16 is Muse Glimmer 1.5's 4-bit KV (splash 1.9.1+):
        // older and unknown versions don't know the value, and other
        // models refuse it, so both start on int8.
        if let v = clean(kvFormat) {
            switch v.lowercased() {
            case "nvfp4":
                if SplashModels.takesNVFP4KV(model) { args += ["--kv-format", v] }
            case "q4_gs32_zpf16":
                if SplashVersion.isAtLeast(launchVersion, "1.9.1"),
                   SplashModels.takesQ4KV(model) {
                    args += ["--kv-format", v]
                }
            default:
                args += ["--kv-format", v]
            }
        }
        if let v = clean(stateFormat) { args += ["--state-format", v] }
        if disableANE { args.append("--disable-ane") }
        if let v = clean(maxCacheDisk) { args += ["--max-cache-disk", v] }
        if let v = clean(cacheHistorySpacing) { args += ["--cache-history-spacing", v] }
        // --loop-adapter is Qwen4-35B-A3B's alone and splash refuses another
        // model's start with it, so an adapter chosen on Qwen4 stays in the
        // config for the next Qwen4 start and leaves every other model's
        // command line.
        if let v = clean(loopAdapter), SplashModels.takesLoopAdapter(model) {
            args += ["--loop-adapter", v]
        }
        // --thinking-token-budget: the server's budget for a request that
        // sets none. Older and unknown versions keep their own default (no
        // cap); so do 0, a negative and nil.
        if let n = thinkingTokenBudget, n > 0,
           SplashVersion.isAtLeast(launchVersion, Self.thinkingTokenBudgetGate) {
            args += ["--thinking-token-budget", String(n)]
        }
        // --lora (splash 1.8.1+): a local PEFT adapter directory, applied
        // at runtime without changing the model's weights.
        if SplashVersion.isAtLeast(launchVersion, "1.8.1"), let v = clean(lora) {
            args += ["--lora", v]
        }
        // --strict-thinking: bare (on) is what every splash 1.7.8+ knows;
        // the off/auto values arrived with 1.8.1 and pass only there.
        switch strictThinkingMode {
        case .off, .auto:
            if SplashVersion.isAtLeast(launchVersion, "1.8.1") {
                args += ["--strict-thinking", strictThinkingMode.rawValue]
            }
        case .on:
            args.append("--strict-thinking")
        }
        // --ple-file-cache: on arrived with 1.8.0, off/auto with 1.8.1.
        // Omitting it means the server's default — auto on 1.8.1+, off on
        // 1.8.0 — so an unknown version leaves the flag out.
        switch pleFileCacheMode {
        case .on:
            if SplashVersion.isAtLeast(launchVersion, "1.8.0") {
                args += ["--ple-file-cache", pleFileCacheMode.rawValue]
            }
        case .off, .auto:
            if SplashVersion.isAtLeast(launchVersion, "1.8.1") {
                args += ["--ple-file-cache", pleFileCacheMode.rawValue]
            }
        }
        // --expert-file-cache (splash 1.9.1+): off by default, so only on
        // passes; a model that doesn't stream experts ignores it.
        if expertFileCache, SplashVersion.isAtLeast(launchVersion, "1.9.1") {
            args += ["--expert-file-cache", "on"]
        }
        // --draft-model (splash 1.9.1+): the packed INT4 assistant of
        // Muse Glimmer arrived with it.
        if SplashVersion.isAtLeast(launchVersion, "1.9.1"), let v = clean(draftModel) {
            args += ["--draft-model", v]
        }
        if persistentCache { args.append("--persistent-cache") }
        // splash 1.9.0 raised the concurrency cap from 8 to 64; older and
        // unknown versions refuse more than 8, so they get the cap.
        if let n = maxConcurrentRequests {
            let cap = SplashVersion.isAtLeast(launchVersion, "1.9.0") ? 64 : 8
            args += ["--max-concurrent-requests", String(min(max(n, 1), cap))]
        }
        // --decode-gap (splash 1.9.0+): the prompt step time; older and
        // unknown versions keep the server's 500 ms default.
        if SplashVersion.isAtLeast(launchVersion, "1.9.0"),
           let n = decodeGap, (1...30000).contains(n) {
            args += ["--decode-gap", String(n)]
        }
        // --gpu-share (splash 1.8.1+): the server's default is 100, so only
        // a share below it passes; 100 and out-of-range values never do.
        if SplashVersion.isAtLeast(launchVersion, Self.gpuShareGate),
           let share = gpuShare, (50...99).contains(share) {
            args += ["--gpu-share", String(share)]
        }
        // One --sampling-default per NAME=VALUE pair; splash checks the
        // name and the value's range at a start.
        for pair in (samplingDefaults ?? "").split(whereSeparator: \.isWhitespace) {
            args += ["--sampling-default", String(pair)]
        }
        if let v = clean(activations) { args += ["--activations", v] }
        if let v = clean(verifyRows) { args += ["--verify-rows", v] }
        if let v = clean(cachedStates) { args += ["--cached-states", v] }
        if let v = clean(weights) { args += ["--weights", v] }
        // splash refuses the pair: --recalibrate-ane needs the Neural Engine.
        if recalibrateANE, !disableANE { args.append("--recalibrate-ane") }
        // 0 (stop at once) starts only on splash 1.8.2+; 1.8.1 and earlier
        // failed at startup with it, and an unknown version is treated the
        // same, so those leave the flag out and drain for the default 5 s.
        if let n = shutdownTimeout.map({ min(max($0, 0), 15) }),
           n > 0 || SplashVersion.isAtLeast(launchVersion, "1.8.2") {
            args += ["--shutdown-timeout", String(n)]
        }
        // Only a complete copy in the cache gives a commit to pin; without
        // one the first start downloads the default branch as usual.
        if pinModelVersion, let revision = SplashModels.cachedCommit(for: model) {
            args += ["--revision", revision]
        }
        // Extra arguments (Settings › Server) go last: splash's parser
        // takes the last occurrence of a repeated flag, so what the user
        // typed wins over a generated one — except the flags the app
        // owns, which this field may not carry: Settings refuses them at
        // Save, and a hand-edited file's are dropped here rather than
        // override the app's. A bare owned flag's value is the next
        // token and goes with it — a value left standing would be a
        // stray positional argument splash refuses; a `--flag=value`
        // spelling carries its own.
        var ownedValue = false
        for token in Self.parseExtraArguments(extraArgs) {
            if ownedValue { ownedValue = false; continue }
            if Self.isOwnedArgumentFlag(token) {
                ownedValue = !token.contains("=")
                continue
            }
            args.append(token)
        }
        return args
    }

    private func clean(_ s: String?) -> String? {
        guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// The flags the app generates itself: the Extra arguments field may
    /// not carry them (Settings refuses them at Save).
    static let ownedArgumentFlags = ["--model", "--port", "--api-key", "--host"]

    /// Whether a token is one of the app's own flags, in its `--flag` or
    /// `--flag=value` spelling.
    static func isOwnedArgumentFlag(_ token: String) -> Bool {
        ownedArgumentFlags.contains { token == $0 || token.hasPrefix($0 + "=") }
    }

    /// Splits the Extra arguments field into command-line tokens:
    /// whitespace-separated, with 'single' and "double" quotes grouping —
    /// a quoted run keeps its spaces and the other quote character, and
    /// an unterminated quote runs to the end of the input.
    static func parseExtraArguments(_ s: String?) -> [String] {
        var tokens: [String] = []
        var current = ""
        var started = false
        var quote: Character?
        for ch in s ?? "" {
            if let q = quote {
                if ch == q { quote = nil } else { current.append(ch) }
            } else if ch == "'" || ch == "\"" {
                quote = ch
                started = true
            } else if ch.isWhitespace {
                if started { tokens.append(current); current = ""; started = false }
            } else {
                current.append(ch)
                started = true
            }
        }
        if started { tokens.append(current) }
        return tokens
    }

    /// The --allowed-host names of a comma-separated field: trimmed,
    /// empties dropped.
    static func allowedHostNames(_ s: String?) -> [String] {
        (s ?? "").split(whereSeparator: { $0 == "," || $0.isWhitespace })
            .map(String.init)
            .filter { !$0.isEmpty }
    }

    /// SIGKILL grace for a Stop: at least 5 s, and long enough for splash's
    /// own --shutdown-timeout drain (splash 1.7.4+; 5 s default, 15 at most)
    /// to finish in-flight requests before the escalation kills them. A 0
    /// counts as the default drain: before splash 1.8.2 the flag is left
    /// out and the server drains for 5 s, and the longer grace costs
    /// nothing on a server that really stops at once.
    var stopGraceSeconds: TimeInterval {
        let drain = shutdownTimeout.map { min($0, 15) }.flatMap { $0 > 0 ? $0 : nil } ?? 5
        return max(5, Double(drain) + 2)
    }
}

extension KeyedDecodingContainer {
    /// The value for `key`, or nil when it is absent or not of type `T`:
    /// unlike `decodeIfPresent`, a wrong JSON type doesn't throw.
    func decodeLenient<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
        try? decodeIfPresent(type, forKey: key)
    }
}

extension Color {
    /// Parses "#RRGGBB" (case-insensitive); nil for anything else.
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self = Color(.sRGB,
                     red: Double((v >> 16) & 0xFF) / 255,
                     green: Double((v >> 8) & 0xFF) / 255,
                     blue: Double(v & 0xFF) / 255)
    }

    /// "#RRGGBB" in sRGB (non-sRGB colors are converted, not rejected).
    var hexString: String {
        let c = NSColor(self).usingColorSpace(.sRGB) ?? .white
        return String(format: "#%02X%02X%02X",
                      Int((c.redComponent * 255).rounded()),
                      Int((c.greenComponent * 255).rounded()),
                      Int((c.blueComponent * 255).rounded()))
    }
}

/// Owns the `splash serve` child process and streams its output lines.
/// Output is read with FileHandle readability handlers (see OutputReader)
/// and lines are dispatched to the main thread.
final class SplashProcess {
    private(set) var state: SplashState = .stopped
    private var proc: Process?
    /// True while the app's own `splash serve` child is running (so quitting
    /// the app stops it).
    var ownsRunningChild: Bool { proc?.isRunning ?? false }
    private var readers: [OutputReader] = []
    private var intentionalStop = false
    private var pendingRestart = false
    private var lastConfig = SplashConfig.default
    /// Bumped on every start; output still arriving from an older child is
    /// dropped instead of being attributed to the new one.
    private var generation = 0
    /// Set while a restart waits for the old server — an external one, or
    /// the leftovers of our own child's engine tree — to be gone before
    /// starting ours; Stop clears it so that start never happens.
    private var externalRestartToken: UUID?
    /// Unexpected exits in a row that auto-restart is covering; a manual
    /// start resets it.
    private var autoRestartStreak = 0
    /// Set while an auto-restart is waiting; Stop or Start clears it so the
    /// pending start never happens.
    private var autoRestartToken: UUID?
    /// Set while a start is resolving the launch version off the main
    /// thread: Stop and Restart cancel it, as they cancel the other tokens.
    private var launchToken: UUID?
    /// True while a crashed server is about to auto-restart (the app uses
    /// this to stay quiet instead of notifying).
    var autoRestartScheduled: Bool { autoRestartToken != nil }
    /// Consecutive unexpected exits auto-restart tolerates before giving up.
    static let maxAutoRestarts = 3

    /// Descendants recorded for the current child while it is alive, keyed
    /// by `engineTreeGen`: the wrapper can die and its engine be reparented
    /// to launchd before the termination handler runs, after which
    /// `pgrep -P` can no longer find the engine — the periodic sweep
    /// records it while the wrapper still owns it, and the unexpected-exit
    /// path kills from this snapshot. Guarded by `engineTreeLock` (the
    /// sweep runs off the main thread).
    private var engineTreePids: Set<pid_t> = []
    private var engineTreeGen = 0
    /// The child the sweep records for (nil once it is gone), guarded by
    /// `engineTreeLock`.
    private var treeWatchPID: pid_t?
    private let engineTreeLock = NSLock()
    /// Where the periodic sweep runs: a handful of pgrep forks per sweep,
    /// cheap enough to be unnoticeable at this rate, frequent enough that
    /// the engine is recorded well before a crash is likely.
    private let treeSweepQueue = DispatchQueue(label: "ai.inco.splashmenubar.enginetree",
                                               qos: .utility)
    private var treeTimer: DispatchSourceTimer?
    /// Seconds between descendant sweeps of the running child.
    static let treeSweepInterval: TimeInterval = 25

    /// The descendants recorded for the current child so far — what the
    /// unexpected-exit path kills from. For tests.
    var recordedEngineTree: [pid_t] {
        engineTreeLock.lock(); defer { engineTreeLock.unlock() }
        return Array(engineTreePids)
    }

    /// Called on the main thread, once per output line (stdout or stderr).
    var onLine: ((String) -> Void)?
    /// Called on the main thread.
    var onState: ((SplashState) -> Void)?

    func start(_ config: SplashConfig, manual: Bool = true) {
        if let old = proc {
            guard !old.isRunning else { return }
            // The child already exited but its termination handler hasn't
            // run yet (it ignores a proc that was replaced): retire the
            // child here, engine tree included, and start once that's done
            // — rather than dropping this start. launchToken lets Stop
            // cancel the wait, as it cancels the version lookup.
            teardown()
            pendingRestart = false
            let token = UUID()
            launchToken = token
            setState(.starting)
            killRecordedEngineTree { [weak self] in
                guard let self, self.launchToken == token else { return }
                self.launchToken = nil
                self.start(config, manual: manual)
            }
            return
        }
        externalRestartToken = nil
        autoRestartToken = nil
        if manual { autoRestartStreak = 0 }
        lastConfig = config
        intentionalStop = false
        generation += 1
        let gen = generation
        setState(.starting)

        // The splash 1.8.1 flags are gated on the version of the install
        // about to be launched, and the CLI's version is a `splash
        // --version` subprocess: resolve it off the main thread, then
        // spawn. A Stop or Restart in the meantime cancels the launch (the
        // token), as it cancels the other restart paths; the gated flags
        // are omitted (fail closed) only when the version genuinely can't
        // be determined.
        let token = UUID()
        launchToken = token
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let version = SplashInstaller.installedVersion()
            DispatchQueue.main.async {
                guard let self, self.launchToken == token, self.proc == nil,
                      !self.intentionalStop else { return }
                self.launchToken = nil
                self.spawnChild(config, launchVersion: version, gen: gen)
            }
        }
    }

    /// Spawns the child `start` resolved its launch version for:
    /// `launchVersion` is the version of the install the child runs out of
    /// — the arguments were gated on it, and it is what the
    /// launched-process record carries.
    private func spawnChild(_ config: SplashConfig, launchVersion: String?, gen: Int) {
        guard let launch = SplashInstaller.serveLaunch(config, launchVersion: launchVersion) else {
            self.proc = nil
            self.setState(.crashed(CrashInfo(code: -1, bySignal: false,
                                             note: "splash is not installed")))
            return
        }
        let key = APIKeyStore.load()
        // LAN access without a key would serve plain HTTP unauthenticated
        // on the network: the Settings toggle is gated on a key, but a
        // hand-edited config or a failed Keychain write can still carry
        // it. Drop the exposure rather than start unprotected.
        let arguments = Self.droppingLANWithoutKey(launch.arguments,
                                                   lanAccess: config.lanAccess,
                                                   hasKey: key != nil)
        if arguments != launch.arguments {
            AppLog.shared.log(String(localized: "LAN access needs an API key — the server starts on 127.0.0.1 instead"),
                              level: .warning)
        }
        let p = Process()
        let stdout = Pipe()
        let stderr = Pipe()
        p.executableURL = URL(fileURLWithPath: launch.executable)
        p.arguments = arguments
        var env = Self.childEnvironment()
        // huggingface_hub hides its download progress bars when stderr is not
        // a TTY; -1 forces them on so the app can show download progress.
        env["TQDM_POSITION"] = "-1"
        // The app's own server requires the configured API key — as an
        // environment variable, not the --api-key flag, where `ps` would
        // show it. With no key set, a SPLASH_API_KEY inherited from the
        // app's own environment is dropped, so the child's auth matches
        // what the app sends on the wire.
        if let key {
            env["SPLASH_API_KEY"] = key
        } else {
            env.removeValue(forKey: "SPLASH_API_KEY")
        }
        if launch.workingDirectory != nil {
            // The bundle's launcher runs the same CLI as the brew wrapper,
            // which sets PYTHONDONTWRITEBYTECODE; keep them in parity, and
            // give the launcher a stable cwd.
            env["PYTHONDONTWRITEBYTECODE"] = "1"
            p.currentDirectoryURL = launch.workingDirectory
        }
        p.environment = env
        p.standardOutput = stdout
        p.standardError = stderr
        p.terminationHandler = { [weak self] finished in
            DispatchQueue.main.async {
                guard let self, self.proc === finished else { return }
                self.teardown()
                let restart = self.pendingRestart
                self.pendingRestart = false
                if restart {
                    // A user-initiated restart: start the new child (with the
                    // config restart(with:) already stored in lastConfig),
                    // even though this one was killed on purpose — once the
                    // old engine tree is gone, or the new engine would run
                    // beside a surviving one. The token lets Stop cancel the
                    // wait.
                    let token = UUID()
                    self.externalRestartToken = token
                    self.killRecordedEngineTree { [weak self] in
                        guard let self, self.externalRestartToken == token,
                              self.proc == nil else { return }
                        self.externalRestartToken = nil
                        self.start(self.lastConfig)
                    }
                    return
                }
                if self.intentionalStop {
                    // The wrapper is gone: an engine it left behind is an
                    // orphan, so the snapshot is used here too — a Stop
                    // whose wrapper exited before or during its own sweep
                    // would otherwise leave it holding GPU/RAM.
                    self.killRecordedEngineTree()
                    self.setState(.stopped)
                    return
                }
                // For a process killed by a signal, terminationStatus holds
                // the signal number (15 = SIGTERM, 9 = SIGKILL), not a code.
                let info = CrashInfo(code: finished.terminationStatus,
                                     bySignal: finished.terminationReason == .uncaughtSignal)
                // The wrapper died unexpectedly: an engine it spawned may
                // already be reparented to launchd, where nothing can find
                // it. Kill the tree the sweep recorded while the wrapper
                // was alive before anything spawns a replacement — whether
                // that is an auto-restart (which waits for the kill to
                // finish, or it would double GPU/RAM behind the engine) or
                // a later manual Start.
                // Schedule the restart before announcing the crash: the
                // crash banner's guard checks autoRestartScheduled as
                // .crashed is delivered, and announcing first would banner
                // "the server is stopped" for a server auto-restart is
                // about to bring back.
                if self.lastConfig.autoRestart,
                   self.autoRestartStreak < Self.maxAutoRestarts {
                    self.maybeScheduleAutoRestart()
                } else {
                    self.killRecordedEngineTree()
                }
                self.setState(.crashed(info))
            }
        }
        self.proc = p
        do {
            try p.run()
            // Record the version of the install this child runs out of —
            // the same resolved version the arguments were gated on: after
            // a swap the kernel still reports the old path, which would
            // resolve to the new install's version.
            if let launchVersion {
                Self.recordLaunchedVersion(pid: p.processIdentifier, version: launchVersion)
            }
        } catch {
            self.proc = nil
            self.setState(.crashed(CrashInfo(code: -1, bySignal: false,
                                             note: "couldn't launch: \(error.localizedDescription)")))
            return
        }

        readers = [stdout, stderr].map { pipe in
            OutputReader(handle: pipe.fileHandleForReading) { [weak self] line in
                DispatchQueue.main.async {
                    guard let self, self.generation == gen else { return }
                    self.onLine?(line)
                }
            }
        }
        beginEngineTreeWatch(pid: p.processIdentifier, gen: gen)
        setState(.running)
    }

    /// Starts recording the child's descendants: one sweep right away (the
    /// engine may already be up) and then a low-frequency timer until
    /// teardown. Every recorded pid is killed from on an unexpected exit —
    /// see `killRecordedEngineTree`.
    private func beginEngineTreeWatch(pid: pid_t, gen: Int) {
        engineTreeLock.lock()
        engineTreePids.removeAll()
        engineTreeGen = gen
        treeWatchPID = pid
        engineTreeLock.unlock()
        treeSweepQueue.async { [weak self] in self?.sweepEngineTree() }
        let timer = DispatchSource.makeTimerSource(queue: treeSweepQueue)
        timer.schedule(deadline: .now() + Self.treeSweepInterval,
                       repeating: Self.treeSweepInterval, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in self?.sweepEngineTree() }
        treeTimer = timer
        timer.resume()
    }

    /// One sweep of the current child's tree: every process below it joins
    /// the per-generation snapshot. Runs on the utility sweep queue (or
    /// from tests); the pgrep forks block, so never on the main thread in
    /// production. The generation check keeps a sweep that outlived its
    /// child from merging into a replacement's snapshot.
    func sweepEngineTree() {
        engineTreeLock.lock()
        let (gen, pid) = (engineTreeGen, treeWatchPID)
        engineTreeLock.unlock()
        guard let pid, kill(pid, 0) == 0 else { return }   // child gone
        let tree = Self.descendants(of: pid)
        guard !tree.isEmpty else { return }
        engineTreeLock.lock()
        if engineTreeGen == gen {
            engineTreePids.formUnion(tree)
        }
        engineTreeLock.unlock()
    }

    /// Kills the descendants the sweep recorded for the current child that
    /// are still alive — the unexpected-exit counterpart to the
    /// intentional-stop paths' before-kill snapshot. By the time the
    /// termination handler runs, a surviving engine has been reparented to
    /// launchd and `pgrep -P` can no longer find it, and neither the port
    /// probe nor the serve record sees it either — so without this, the
    /// auto-restart replacement would spawn a SECOND engine, doubling
    /// GPU/RAM. Every pid is re-identified as splash before it is
    /// signalled (a recycled pid is left alone), and the escalation reuses
    /// killAfterGrace. The kill blocks, so it runs off the main thread;
    /// `then` runs on the main thread once the engines are gone (at once
    /// when there is nothing to kill) — a replacement waits for it, since
    /// the SIGTERM→SIGKILL grace can outlast any fixed restart delay.
    private func killRecordedEngineTree(then: (() -> Void)? = nil) {
        engineTreeLock.lock()
        let pids = Array(engineTreePids)
        engineTreePids.removeAll()
        engineTreeLock.unlock()
        guard !pids.isEmpty else {
            then?()
            return
        }
        let grace = lastConfig.stopGraceSeconds
        DispatchQueue.global(qos: .utility).async {
            Self.terminateSurvivors(pids, grace: grace)
            if let then { DispatchQueue.main.async(execute: then) }
        }
    }

    /// SIGTERMs whichever of `pids` are still alive and still splash (a pid
    /// recycled by something else is left alone), then escalates with
    /// killAfterGrace. Blocks; call off the main thread.
    private static func terminateSurvivors(_ pids: [pid_t], grace: TimeInterval) {
        let alive = pids.filter { kill($0, 0) == 0 && isSplashProcess($0) }
        guard !alive.isEmpty else { return }
        for pid in alive { kill(pid, SIGTERM) }
        killAfterGrace(alive, grace: grace)
    }

    /// Store the config for the next start — an auto-restart included —
    /// without touching a running child: app-side options (auto-restart,
    /// the refresh interval) change without a server restart, but a later
    /// auto-restart must read the new values.
    func updateConfig(_ config: SplashConfig) {
        lastConfig = config
    }

    /// Schedules an auto-restart, first re-checking the port: when a splash
    /// we didn't start owns it (serving it, or still starting under splash
    /// 1.7.4+'s serve record), the child died with "address in use" and
    /// spawning would only crash-loop behind it — the app adopts it instead
    /// (the flyout shows the "external" chip). The token is held across the
    /// probe so a Stop in the meantime cancels the restart, as it does for
    /// the 2 s delay.
    private func maybeScheduleAutoRestart() {
        let token = UUID()
        autoRestartToken = token
        // The crashed child's engine tree is killed first and the probe
        // only starts once it is gone: a survivor still holding the port
        // would read as a server to adopt, and the replacement must not
        // spawn beside it.
        killRecordedEngineTree { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.autoRestartToken == token,
                      self.proc == nil, !self.intentionalStop
                else { return }
                let port = self.lastConfig.port
                let recordPID: pid_t? = await Task.detached(priority: .utility) {
                    Self.serveRecordPID(port: port)
                }.value
                // A keyed server answers 401, not a document: the probe
                // counts it as serving too, or auto-restart would spawn
                // beside it on a serve-record-less (older) splash.
                let probe = await StatusClient.probe(port: port, timeout: 1,
                                                     apiKey: APIKeyStore.load())
                let answering: Bool
                switch probe {
                case .splash, .authRequired: answering = true
                case .other, .nothing: answering = false
                }
                let serving = recordPID != nil || answering
                if serving {
                    self.autoRestartToken = nil
                    return
                }
                self.scheduleAutoRestart(with: token)
            }
        }
    }

    /// After an unexpected exit (with auto-restart on), wait briefly and
    /// start again. Bails if Stop/Start happened in the meantime; gives up
    /// after `maxAutoRestarts` consecutive crashes — only a manual start
    /// resets the streak.
    private func scheduleAutoRestart(with token: UUID) {
        autoRestartStreak += 1
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.autoRestartToken == token,
                  self.proc == nil, !self.intentionalStop
            else { return }
            self.autoRestartToken = nil
            self.start(self.lastConfig, manual: false)
        }
    }

    /// Port of an adopted splash the app didn't start, when it differs from
    /// the configured port (found by `discoverServerPorts`). Stop and
    /// Restart act on it instead of the configured port.
    var externalPort: Int?

    /// Stop the splash server on our port: our child if we have one,
    /// otherwise a splash server started outside the app (UI "Stop"). Also
    /// cancels a restart in progress.
    func stop() {
        pendingRestart = false
        // A Stop always wins over a pending restart, whichever kind: both
        // tokens are cancelled before anything else is decided.
        let autoRestartPending = autoRestartToken != nil
        let externalRestartPending = externalRestartToken != nil
        autoRestartToken = nil
        externalRestartToken = nil
        if autoRestartPending {
            // A crashed server is about to restart itself; cancel that and
            // settle into the stopped state.
            setState(.stopped)
            return
        }
        if externalRestartPending {
            setState(.stopped)
        }
        if launchToken != nil {
            // A start is still resolving the launch version: cancel it —
            // no child has spawned, so there is nothing to stop.
            launchToken = nil
            setState(.stopped)
            return
        }
        if proc != nil {
            stopOwnChild(grace: lastConfig.stopGraceSeconds)
            return
        }
        // No child of ours: shut down a splash serving the port (started
        // outside the app, or left over). Never anything that isn't splash.
        stopExternalServer(on: externalPort ?? lastConfig.port)
    }

    /// SIGTERM our child. Splash itself drains in-flight requests
    /// (--shutdown-timeout) and stops the engine under it afterwards — a
    /// direct SIGTERM to the engine would kill it before the drain — so the
    /// engine is only touched here by the escalation: SIGKILL, if it
    /// outlives the wrapper plus the stop grace (5 s plus the configured
    /// drain, splash 1.7.4+). The termination handler updates the state.
    ///
    /// The whole sequence — tree snapshot, SIGTERM, escalation — runs on a
    /// utility queue. `descendants` forks and waits on pgrep per level, and
    /// Stop/Restart are main-thread entry points (the menu), so the
    /// blocking sweep must not run there — the same rule stopExternalServer
    /// follows. Snapshotting *before* the SIGTERM also keeps the guarantee
    /// that the engine is collected while it is still the wrapper's child:
    /// no reliance on the wrapper's drain window keeping it parented. The
    /// only cost is that SIGTERM waits out the sweep — milliseconds of pgrep
    /// forks against a drain that lasts seconds.
    private func stopOwnChild(grace: TimeInterval) {
        guard let p = proc else { return }
        intentionalStop = true
        // Already exited: its termination handler is queued and finishes
        // up, killing the engine tree the periodic sweep recorded.
        guard p.isRunning else { return }
        let pid = p.processIdentifier
        DispatchQueue.global(qos: .utility).async {
            // Collect the engine before the wrapper exits and it is
            // reparented, so the escalation can reach it.
            let tree = Self.descendants(of: pid)
            // The wrapper may have exited on its own while the sweep ran:
            // the engine is then reparented to launchd and nothing else
            // knows the tree this sweep found, so it is terminated here
            // with the crash path's SIGTERM→SIGKILL escalation. (The
            // termination handler covers the periodic sweep's snapshot.)
            guard p.isRunning else {
                Self.terminateSurvivors(tree, grace: grace)
                return
            }
            p.terminate()
            Self.killAfterGrace([pid] + tree, grace: grace)
        }
    }

    /// Used on app quit: stop our own child and its engine, waiting (briefly)
    /// until they're gone so nothing is orphaned holding the model in memory.
    /// Never touches an externally started server.
    func stopChildBeforeQuit() {
        guard let p = proc, p.isRunning else { return }
        intentionalStop = true
        let pid = p.processIdentifier
        let pids = [pid] + Self.descendants(of: pid)
        for each in pids { kill(each, SIGTERM) }
        Self.killAfterGrace(pids, grace: 3)
    }

    private func stopExternalServer(on port: Int) {
        let grace = lastConfig.stopGraceSeconds
        // findServerPIDs and serveRecordPID run lsof/ps and block: keep the
        // whole sequence off the main thread (see discoverServerPorts' doc).
        DispatchQueue.global(qos: .utility).async {
            var pids = Self.findServerPIDs(port: port)
            if pids.isEmpty, let rec = Self.serveRecordPID(port: port) {
                // Not listening yet (splash 1.7.4+ still starting): the serve
                // record names the pid; stop it there.
                pids = [rec] + Self.descendants(of: rec)
            }
            guard !pids.isEmpty else { return }
            for pid in pids { kill(pid, SIGTERM) }
            Self.killAfterGrace(pids, grace: grace)
        }
    }

    /// Blocks until every pid has exited or `grace` seconds pass, then
    /// SIGKILLs the survivors — re-identified first, so a pid that was
    /// reused by an unrelated process in the meantime is left alone.
    private static func killAfterGrace(_ pids: [pid_t], grace: TimeInterval) {
        let deadline = Date().addingTimeInterval(grace)
        while Date() < deadline, pids.contains(where: { kill($0, 0) == 0 }) {
            Thread.sleep(forTimeInterval: 0.1)
        }
        for pid in pids where kill(pid, 0) == 0 && isSplashProcess(pid) {
            kill(pid, SIGKILL)
        }
    }

    /// PIDs of the splash server listening on `port` and its child processes
    /// (the `serve-native` engine). A listener that isn't splash, such as
    /// another app using the port, is never included.
    /// TCP ports that splash processes are listening on, on any port — for
    /// finding a splash started outside the app (e.g. `splash serve` in a
    /// terminal) without knowing its port. Blocking (runs lsof and ps), so
    /// call it off the main thread; callers confirm each port with a
    /// /status probe, since the engine may listen on internal ports too.
    static func discoverServerPorts() -> [Int] {
        // -F: one field per line: "p<pid>", then "n<address:port>" per socket.
        guard let out = runCapture("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpn"])
        else { return [] }
        var portsByPID: [pid_t: Set<Int>] = [:]
        var pid: pid_t?
        for line in out.split(separator: "\n") {
            if line.hasPrefix("p") {
                pid = pid_t(line.dropFirst())
            } else if line.hasPrefix("n"), let pid,
                      let colon = line.lastIndex(of: ":"),
                      let port = Int(line[line.index(after: colon)...]) {
                portsByPID[pid, default: []].insert(port)
            }
        }
        guard !portsByPID.isEmpty else { return [] }
        let list = portsByPID.keys.map(String.init).joined(separator: ",")
        guard let ps = runCapture("/bin/ps", ["-o", "pid=,args=", "-p", list]) else { return [] }
        var ports = Set<Int>()
        for row in ps.split(separator: "\n") {
            let parts = row.trimmingCharacters(in: .whitespaces)
                .split(separator: " ", maxSplits: 1).map(String.init)
            guard parts.count == 2, let p = pid_t(parts[0]),
                  isSplashCommandLine(parts[1]) else { continue }
            ports.formUnion(portsByPID[p] ?? [])
        }
        return ports.sorted()
    }

    /// The runtime directory splash writes its serve records into
    /// (`~/Library/Application Support/Splash/runtime`).
    static func serveRecordDir(_ base: URL? = nil) -> URL? {
        base ?? FileManager.default
            .urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Application Support/Splash/runtime")
    }

    /// The live splash pid that owns `port`'s serve record (splash 1.7.4+):
    /// splash writes `~/Library/Application Support/Splash/runtime/
    /// serve-<port>.json` early in startup and refuses another serve for
    /// the port while that pid is alive — even while the model is still
    /// loading and the port isn't listening yet. nil when the record is
    /// missing (older splash), the pid is gone, or the pid is no longer a
    /// splash process (recycled). Blocking (ps), so call it off the main
    /// thread.
    static func serveRecordPID(port: Int, base: URL? = nil) -> pid_t? {
        guard let dir = serveRecordDir(base) else { return nil }
        return serveRecordPID(port: port, in: dir)
    }

    /// Every port with a live splash serve record (splash 1.7.4+), sorted
    /// by port: a server still starting — the model warming before its
    /// port listens, the Splash app's server on its own port, say — is
    /// known only by its record, invisible to a listening-port scan.
    /// Stale records (pid gone, no longer splash, or a recycled pid
    /// serving another port) and malformed or misnamed files are skipped.
    /// Blocking (ps per record), so call it off the main thread.
    static func liveServeRecords(base: URL? = nil) -> [(port: Int, pid: pid_t)] {
        guard let dir = serveRecordDir(base),
              let names = try? FileManager.default
                  .contentsOfDirectory(atPath: dir.path)
        else { return [] }
        var out: [(port: Int, pid: pid_t)] = []
        for name in names
        where name.hasPrefix("serve-") && name.hasSuffix(".json") {
            let stem = name.dropFirst("serve-".count).dropLast(".json".count)
            guard let port = Int(String(stem)),
                  let pid = serveRecordPID(port: port, in: dir) else { continue }
            out.append((port, pid))
        }
        return out.sorted { $0.port < $1.port }
    }

    private static func serveRecordPID(port: Int, in dir: URL) -> pid_t? {
        guard let data = try? Data(contentsOf: dir
                  .appendingPathComponent("serve-\(port).json")),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let raw = obj["pid"] as? Int,
              let pid = pid_t(exactly: raw), pid > 0,
              let args = runCapture("/bin/ps", ["-o", "args=", "-p", "\(pid)"]),
              isSplashCommandLine(args)
        else { return nil }
        // The recorded pid must own this port: a recycled pid that a splash
        // for another port now occupies is not the owner.
        let tokens = args.split(whereSeparator: \.isWhitespace).map(String.init)
        let portStr = String(port)
        let ownsPort = tokens.contains("--port=\(portStr)")
            || (tokens.firstIndex(of: "--port").map { $0 + 1 < tokens.count && tokens[$0 + 1] == portStr } ?? false)
        guard ownsPort else { return nil }
        return pid
    }

    static func findServerPIDs(port: Int) -> [pid_t] {
        var pids = Set<pid_t>()
        for pid in pidList(runCapture("/usr/sbin/lsof", ["-tiTCP:\(port)", "-sTCP:LISTEN"]))
        where isSplashProcess(pid) {
            pids.insert(pid)
            pids.formUnion(descendants(of: pid))
        }
        return Array(pids)
    }

    /// True if the process's command line is splash's. The engine binary is
    /// named `splash`, and the Python server runs from inside the splash
    /// install (Homebrew Cellar, a pipx venv, …), so a path token counts
    /// when `splash` is a whole path component: `…/Cellar/splash/…/python3`,
    /// `…/engine/splash`. A bare substring never matches, so e.g.
    /// `~/projects/splashy/train.py` is left alone.
    private static func isSplashProcess(_ pid: pid_t) -> Bool {
        guard let args = runCapture("/bin/ps", ["-o", "args=", "-p", "\(pid)"]) else { return false }
        return isSplashCommandLine(args)
    }

    /// True if a command line is splash's: `splash` as a whole word or path
    /// component (`splash serve`, `…/engine/splash serve-native`,
    /// `…/Cellar/splash/…/python3 -m server.server`) — not merely containing
    /// it (`java -splash:icon.gif`, `…/splashmenubar/…`).
    static func isSplashCommandLine(_ args: String) -> Bool {
        for token in args.lowercased().split(whereSeparator: \.isWhitespace) {
            if token == "splash" || token.hasSuffix("/splash") || token.contains("/splash/") {
                return true
            }
        }
        return false
    }

    /// All processes below `pid`, children first.
    private static func descendants(of pid: pid_t) -> [pid_t] {
        var out: [pid_t] = []
        var queue = [pid]
        while let next = queue.popLast(), out.count < 64 {
            let kids = pidList(runCapture("/usr/bin/pgrep", ["-P", "\(next)"]))
            out += kids
            queue += kids
        }
        return out
    }

    private static func pidList(_ output: String?) -> [pid_t] {
        (output ?? "").split(separator: "\n").compactMap {
            Int32($0.trimmingCharacters(in: .whitespaces))
        }
    }

    /// The stdout of `launchPath`; nil when it can't be launched or doesn't
    /// exit within `timeout` seconds (it is killed then, so discovery and
    /// stop paths can't hang on a stuck lsof/ps). The output is drained
    /// while the child runs, so a reply larger than the pipe buffer can't
    /// block the child, and a grandchild that keeps the pipe open after the
    /// child exited is waited on for a second at most.
    static func runCapture(_ launchPath: String, _ arguments: [String],
                           timeout: TimeInterval = 10) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = arguments
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        let reader = pipe.fileHandleForReading
        let lock = NSLock()
        var data = Data()
        let eof = DispatchSemaphore(value: 0)
        let exited = DispatchSemaphore(value: 0)
        reader.readabilityHandler = { h in
            let chunk = h.availableData
            if chunk.isEmpty {
                h.readabilityHandler = nil   // EOF
                eof.signal()
                return
            }
            lock.lock()
            data.append(chunk)
            lock.unlock()
        }
        p.terminationHandler = { _ in exited.signal() }
        do {
            try p.run()
        } catch {
            reader.readabilityHandler = nil
            return nil
        }
        guard exited.wait(timeout: .now() + timeout) == .success else {
            reader.readabilityHandler = nil
            p.terminate()
            if exited.wait(timeout: .now() + 1) == .timedOut {
                kill(p.processIdentifier, SIGKILL)
            }
            return nil
        }
        _ = eof.wait(timeout: .now() + 1)
        reader.readabilityHandler = nil
        lock.lock()
        defer { lock.unlock() }
        return String(data: data, encoding: .utf8)
    }

    /// The version of the splash server `pid` is running, read from the
    /// install the process was launched out of — a `brew upgrade` may have
    /// replaced (or removed) that install since, so the PATH's `splash`
    /// only answers for the current install and is the fallback. A launch
    /// recorded by the app (a bundle-launched child) wins over all of it:
    /// after a bundle swap the path still resolves, but to the new version.
    static func serverVersion(pid: pid_t) -> String? {
        if let recorded = launchedVersion(pid: pid) { return recorded }
        guard let exec = executablePath(of: pid) else { return pathSplashVersion() }
        // The Splash.app (DMG) install: its release.json, else Info.plist.
        // Runs before the Cellar/prefix walk — a bundle has no `bin/splash`.
        if let v = appBundleVersion(of: exec) { return v }
        if let v = cellarVersion(in: exec) { return v }
        if let prefix = prefixWithSplashBinary(exec) {
            let bin = (prefix as NSString).appendingPathComponent("bin/splash")
            if let v = versionString(runCapture(bin, ["--version"])) { return v }
        }
        return pathSplashVersion()
    }

    /// The version of the Splash.app (DMG install) a process runs out of:
    /// its server stack's release.json, else the bundle's Info.plist — for
    /// when the path is inside a `Splash.app` bundle.
    static func appBundleVersion(of path: String) -> String? {
        var dir = (path as NSString).deletingLastPathComponent
        for _ in 0..<12 {
            if (dir as NSString).lastPathComponent.lowercased() == "splash.app" {
                return SplashInstaller.bundleVersion(in: URL(fileURLWithPath: dir))
            }
            let parent = (dir as NSString).deletingLastPathComponent
            guard parent != dir else { return nil }
            dir = parent
        }
        return nil
    }

    /// Versions recorded at launch, for servers the app started itself:
    /// after a bundle swap the kernel still reports the old executable
    /// path, which resolves to the new install's version — the recorded
    /// version is what the child actually runs.
    private static var launchedVersions: [pid_t: String] = [:]
    private static let launchedVersionsLock = NSLock()

    private static func recordLaunchedVersion(pid: pid_t, version: String?) {
        launchedVersionsLock.lock(); defer { launchedVersionsLock.unlock() }
        if let version {
            launchedVersions[pid] = version
        } else {
            launchedVersions.removeValue(forKey: pid)
        }
    }

    private static func launchedVersion(pid: pid_t) -> String? {
        launchedVersionsLock.lock(); defer { launchedVersionsLock.unlock() }
        return launchedVersions[pid]
    }

    /// The PATH's `splash --version`, for when the running server's own
    /// install can't be reached (no pid, or its install is gone and the
    /// launch command carries no version).
    private static func pathSplashVersion() -> String? {
        guard let splash = SplashInstaller.locate("splash") else { return nil }
        return versionString(runCapture(splash, ["--version"]))
    }

    /// The process's executable path: the kernel's record, falling back to
    /// the launch command line (`ps` still holds it) when the binary itself
    /// is gone — the usual case after a Homebrew upgrade removes the old
    /// Cellar.
    static func executablePath(of pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 {
            return String(cString: buf)
        }
        guard let raw = runCapture("/bin/ps", ["-o", "args=", "-p", "\(pid)"]) else { return nil }
        let args = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = args.split(separator: " ", maxSplits: 1).first else { return nil }
        var path = first
        if path.hasPrefix("\""), path.count >= 2, path.hasSuffix("\"") {
            path = path.dropFirst().dropLast()
        }
        return path.isEmpty ? nil : String(path)
    }

    /// The version baked into a Homebrew Cellar path
    /// (`…/Cellar/splash/1.5.0/…` → "1.5.0"): still readable after the
    /// upgrade removed the install. Other formulas' Cellars don't count.
    static func cellarVersion(in path: String) -> String? {
        let parts = path.split(separator: "/")
        guard let i = parts.firstIndex(of: "Cellar"),
              i + 2 < parts.count, parts[i + 1] == "splash"
        else { return nil }
        return String(parts[i + 2])
    }

    /// The install prefix owning `path`: the nearest ancestor directory
    /// holding a `bin/splash` (a Homebrew Cellar root, a pipx venv, …).
    static func prefixWithSplashBinary(_ path: String) -> String? {
        var dir = (path as NSString).deletingLastPathComponent
        let fm = FileManager.default
        for _ in 0..<10 {
            let bin = (dir as NSString).appendingPathComponent("bin/splash")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: bin, isDirectory: &isDir),
               !isDir.boolValue,
               fm.isExecutableFile(atPath: bin) {
                return dir
            }
            let parent = (dir as NSString).deletingLastPathComponent
            guard parent != dir else { break }
            dir = parent
        }
        return nil
    }

    /// `splash --version`'s reply ("Splash 1.6.0") → "1.6.0".
    static func versionString(_ output: String?) -> String? {
        let token = output?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0 == " " || $0 == "\t" }).last
            .map(String.init)
        guard let token, token.contains(where: \.isNumber) else { return nil }
        return token
    }

    /// Stops whatever serves splash now and starts it with `config` (which
    /// may name a different model or port than the running server).
    func restart(with config: SplashConfig) {
        // A start still resolving the launch version is cancelled: the
        // restart's own start resolves it again. So is any restart already
        // waiting (auto or external): this one supersedes it, and a stale
        // token left behind would later start a second server.
        launchToken = nil
        autoRestartToken = nil
        externalRestartToken = nil
        // Our own child: stop it; the termination handler starts lastConfig.
        if proc != nil {
            // The running server drains with its own settings, so the grace
            // is the old config's, read before the overwrite.
            let grace = lastConfig.stopGraceSeconds
            lastConfig = config
            pendingRestart = true
            stopOwnChild(grace: grace)
            return
        }

        // No child of ours, but a splash started elsewhere (or one left over
        // from an earlier run of the app) may hold the old or the new port.
        // Only splash processes are stopped; if something else holds the new
        // port, splash fails to start and the crash card says why.
        let oldPorts = Set([lastConfig.port, config.port] + (externalPort.map { [$0] } ?? []))
        // The stopping server drains with its own settings: the old
        // config's grace, read before the overwrite.
        let grace = lastConfig.stopGraceSeconds
        lastConfig = config
        externalPort = nil
        let token = UUID()
        externalRestartToken = token
        setState(.starting)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // findServerPIDs and serveRecordPID run lsof/ps and block, so
            // keep them off the main thread (see discoverServerPorts' doc).
            var pids = Set<pid_t>()
            for port in oldPorts {
                pids.formUnion(Self.findServerPIDs(port: port))
                if let rec = Self.serveRecordPID(port: port) {
                    // A starting splash isn't listening yet: the record
                    // names it.
                    pids.formUnion([rec] + Self.descendants(of: rec))
                }
            }
            let all = Array(pids)
            if !all.isEmpty {
                for pid in all { kill(pid, SIGTERM) }
                Self.killAfterGrace(all, grace: grace)
                Thread.sleep(forTimeInterval: 0.5)   // let the port free up
            }
            DispatchQueue.main.async {
                // Stop (or a fresh Start) while waiting cancels this start.
                guard let self, self.externalRestartToken == token, self.proc == nil else { return }
                self.externalRestartToken = nil
                self.start(self.lastConfig)
            }
        }
    }

    /// Removes terminal escape sequences (colors, cursor moves between
    /// stacked progress bars).
    static func stripANSI(_ s: String) -> String {
        guard s.contains("\u{1B}") else { return s }
        return s.replacingOccurrences(
            of: #"\u001B\[[0-9;?]*[ -/]*[@-~]"#, with: "", options: .regularExpression
        )
    }

    private func teardown() {
        // Let the readers drain what the child wrote just before exiting (its
        // final error line), then stop them. They also stop by themselves at
        // EOF; the engine can outlive the wrapper and hold the pipes open.
        let old = readers
        readers.removeAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            old.forEach { $0.cancel() }
        }
        // Stop the descendant sweep: the child is gone (or about to be
        // replaced). The snapshot it built stays for the unexpected-exit
        // path to kill from; the next start() resets it.
        treeTimer?.cancel()
        treeTimer = nil
        engineTreeLock.lock()
        treeWatchPID = nil
        engineTreeLock.unlock()
        if let pid = proc?.processIdentifier {
            Self.recordLaunchedVersion(pid: pid, version: nil)
        }
        proc = nil
    }

    private func setState(_ s: SplashState) {
        state = s
        onState?(s)
    }

    /// LAN access without an API key would serve plain HTTP unauthenticated
    /// on the network. The Settings toggle is gated on a key, but a
    /// hand-edited config or a failed Keychain write can still carry
    /// `lanAccess` with no key: drop the `--host 0.0.0.0` pair from the
    /// launch arguments rather than start unprotected. The caller logs
    /// when this strips anything.
    static func droppingLANWithoutKey(_ args: [String], lanAccess: Bool,
                                      hasKey: Bool) -> [String] {
        guard lanAccess, !hasKey,
              let i = args.firstIndex(of: "--host"), i + 1 < args.count else { return args }
        var out = args
        out.removeSubrange(i...i + 1)
        return out
    }

    /// Apps launched via LaunchServices (Finder, `open`) get a minimal PATH
    /// that excludes Homebrew, so prepend the usual user tool locations.
    static func childEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        var path = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        for extra in ["/opt/homebrew/bin", "/usr/local/bin",
                      FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path]
        where !path.components(separatedBy: ":").contains(extra) {
            path = extra + ":" + path
        }
        env["PATH"] = path
        return env
    }
}

/// Splits one pipe's output into lines. Uses a readability handler rather
/// than a thread blocked in `availableData`, so it can be stopped and its
/// handle closed safely at any time; a final line without a newline is still
/// delivered at EOF or on cancel.
final class OutputReader {
    private let handle: FileHandle
    private let onLine: (String) -> Void
    private let lock = NSLock()
    private var pending = Data()
    private var done = false

    init(handle: FileHandle, onLine: @escaping (String) -> Void) {
        self.handle = handle
        self.onLine = onLine
        // Non-blocking: the readability handler must never block. A spurious
        // wakeup with no data and no EOF (the engine can outlive the wrapper
        // and keep the pipe open) would otherwise hold the lock through a
        // blocking read and hang cancel() on the main thread.
        let flags = fcntl(handle.fileDescriptor, F_GETFL)
        if flags >= 0 { fcntl(handle.fileDescriptor, F_SETFL, flags | O_NONBLOCK) }
        handle.readabilityHandler = { [weak self] h in
            self?.read(from: h)
        }
    }

    private func read(from h: FileHandle) {
        var buf = [UInt8](repeating: 0, count: 1 << 16)
        let n = Darwin.read(h.fileDescriptor, &buf, buf.count)
        let chunk: Data
        if n > 0 {
            chunk = Data(buf[0..<n])
        } else if n == 0 {
            chunk = Data()                       // EOF
        } else if errno == EAGAIN || errno == EWOULDBLOCK {
            return                               // spurious wakeup
        } else {
            chunk = Data()                       // EBADF/EIO: handle closed
        }
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        if chunk.isEmpty {
            finishLocked()   // EOF
            return
        }
        pending.append(chunk)
        let split = Self.splitLines(pending)
        pending = split.rest
        for line in split.lines { emit(line) }
    }

    /// Splits `data` into complete lines and the tail still waiting for its
    /// terminator. A bare \r counts as a terminator too: progress bars
    /// (tqdm, used for model downloads) redraw with \r and no \n. A line
    /// boundary can never fall inside a multibyte UTF-8 character (neither
    /// 0x0A nor 0x0D occurs in one), so a character split across pipe
    /// chunks stays in `rest` until its remaining bytes arrive; only an
    /// unterminated tail at EOF degrades to a replacement glyph.
    static func splitLines(_ data: Data) -> (lines: [Data], rest: Data) {
        var lines: [Data] = []
        var rest = data
        while let nl = rest.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let line = Data(rest[rest.startIndex..<nl])
            rest = Data(rest[rest.index(after: nl)...])
            lines.append(line)
        }
        return (lines, rest)
    }

    /// Stops reading, delivers any unterminated last line, closes the handle.
    func cancel() {
        lock.lock()
        defer { lock.unlock() }
        finishLocked()
    }

    private func finishLocked() {
        guard !done else { return }
        done = true
        handle.readabilityHandler = nil
        if !pending.isEmpty {
            emit(pending)
            pending.removeAll()
        }
        try? handle.close()
    }

    private func emit(_ data: Data) {
        let line = SplashProcess.stripANSI(String(decoding: data, as: UTF8.self))
        if line.trimmingCharacters(in: .whitespaces).isEmpty { return }
        onLine(line)
    }
}
