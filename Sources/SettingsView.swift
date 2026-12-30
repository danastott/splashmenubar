import SwiftUI
import Combine
import AppKit

/// The app's version from Info.plist: the short version with the build
/// number in parentheses when it differs ("1.0 (2)"); "?" when the bare
/// binary runs outside the .app bundle. (Defined here, not in App.swift,
/// so the test build — which excludes App.swift — still sees it.)
let appVersion: String = {
    let info = Bundle.main.infoDictionary
    let short = (info?["CFBundleShortVersionString"] as? String) ?? "?"
    guard let build = info?["CFBundleVersion"] as? String, build != short else {
        return short
    }
    return "\(short) (\(build))"
}()

/// Editable form state for the `splash serve` parameters.
final class SettingsModel: ObservableObject {
    @Published var model: String
    @Published var port: String
    @Published var maxMemory: String
    @Published var idleRelease: String
    @Published var maxContext: String
    @Published var languageOnly: Bool
    @Published var kvFormat: String
    @Published var stateFormat: String
    @Published var disableANE: Bool
    @Published var maxCacheDisk: String
    @Published var persistentCache: Bool
    @Published var cacheHistorySpacing: String
    @Published var loopAdapter: String
    /// The Loop adapter picker's own choice, derived from `loopAdapter` so a
    /// stored config opens on the right row; the picker writes `loopAdapter`,
    /// which is the field that reaches `--loop-adapter`.
    @Published var loopAdapterChoice: LoopAdapterChoice
    /// The Thinking budget's Custom field: what is typed, kept while the
    /// picker sits on Custom (a preset pick doesn't touch it).
    @Published var thinkingBudgetField: String
    /// The Thinking budget picker's own choice, derived from
    /// `thinkingTokenBudget` the same way.
    @Published var thinkingBudgetChoice: ThinkingBudgetChoice
    @Published var lora: String
    /// The Extra arguments field: flags appended to the generated
    /// `splash serve` command line. Not part of any generated flag —
    /// `SplashConfig.extraArgs` carries it, and the app's own flags
    /// (--model, --port, --api-key, --host) may not appear in it.
    @Published var extraArgs: String
    /// "Reachable from the local network" (--host 0.0.0.0). Needs an
    /// API key: splash serves plain HTTP.
    @Published var lanAccess: Bool
    /// The Allowed hosts field: comma-separated --allowed-host names.
    @Published var allowedHosts: String
    /// The API key field (Settings › Server). Lives in the Keychain,
    /// not the config: the form loads it from APIKeyStore and Save
    /// writes it back (AppDelegate.applySettings); it is deliberately
    /// not part of `asConfig` or of the config file.
    @Published var apiKey: String
    @Published var strictThinkingMode: StrictThinkingMode
    @Published var pleFileCacheMode: PleFileCacheMode
    @Published var expertFileCache: Bool
    @Published var draftModel: String
    @Published var maxConcurrentRequests: Int?
    @Published var gpuShare: Int?
    @Published var decodeGap: String
    @Published var samplingDefaults: String
    @Published var activations: String
    @Published var verifyRows: String
    @Published var cachedStates: String
    @Published var recalibrateANE: Bool
    @Published var weights: String
    @Published var shutdownTimeout: Int?
    @Published var pinModelVersion: Bool
    @Published var refreshInterval: Double
    @Published var graphMinutes: Int
    @Published var adaptivePolling: Bool
    @Published var menuBarDisplay: MenuBarDisplayMode
    @Published var autoRestart: Bool
    @Published var startServerOnLaunch: Bool
    @Published var launchAtLogin: Bool
    @Published var checkForUpdates: Bool
    /// The Notifications tab: one toggle per banner the app can post.
    @Published var notifyRequestFinished: Bool
    @Published var notifyRequestStuck: Bool
    @Published var notifyModelReady: Bool
    @Published var notifyThermal: Bool
    @Published var notifyWeightsReleased: Bool
    @Published var notifyCrash: Bool
    @Published var notifyAppUpdate: Bool
    @Published var theme: UITheme
    @Published var temperatureUnit: TemperatureUnit
    /// The flyout's section show/hide toggles (Settings | App); the flyout
    /// chevron's expanded state stays the flyout's own.
    @Published var gaugesShown: Bool
    @Published var graphShown: Bool
    @Published var lastRequestShown: Bool
    @Published var loadShown: Bool
    @Published var todayShown: Bool
    @Published var serverShown: Bool
    @Published var quickSettingsShown: Bool
    /// UI language choice ("" = system); persisted to app defaults, not to
    /// the server config.
    @Published var language: String
    /// True once "Reset to defaults" was pressed, so a following Save also
    /// clears the flyout gauge colors (which the form doesn't edit itself).
    private var didResetToDefaults = false
    /// Read by the app on Save: after a reset the flyout's live gauge
    /// colors must not be carried back into the config.
    var resetToDefaultsApplied: Bool { didResetToDefaults }
    /// True when the Model field is free text instead of a listed model.
    @Published var customModel: Bool
    /// Listed models: the catalog, plus other variants found in the cache
    /// once the background scan finishes.
    @Published private(set) var modelChoices: [KnownModel] = SplashModels.choices()
    /// Bytes on disk of each fully downloaded model id.
    @Published private(set) var downloadedSizes: [String: Int64] = [:]
    /// False until the cache scan has finished.
    @Published private(set) var scanned = false
    /// Results of checking typed-in custom ids (nil value = not downloaded).
    @Published private var customSizes: [String: Int64?] = [:]
    /// The config the form was opened with, so `asConfig` can carry fields
    /// the form doesn't edit (the flyout's pin state and position) through a
    /// Save unchanged.
    private(set) var base: SplashConfig
    /// The model the three per-model fields (draft, LoRA, extra
    /// arguments) currently belong to: the model field's last value.
    /// The swap sink keeps it in step, so a Save stores the fields
    /// under the model they were typed for.
    private var fieldsModel: String
    /// The override entries accumulated while the form is open (nil =
    /// the base config's): a model-field change stashes the outgoing
    /// model's values and loads the incoming model's.
    private var pendingModelOverrides: [String: SplashConfig.ModelOverride]?
    /// True while init/reload assign the fields: the swap sink must not
    /// read a half-assigned form.
    private var reloadingForm = true
    private var cancellables = Set<AnyCancellable>()
    /// Bumped on every rescan: a scan that finishes after a newer one
    /// started must not overwrite the newer scan's results.
    private var rescanGeneration = 0

    static let customTag = "__custom__"

    enum DownloadStatus { case checking, downloaded(Int64), notDownloaded }

    /// Whole-GB RAM of this Mac, to check the selected model against.
    static let macMemoryGB: Int =
        Int(ProcessInfo.processInfo.physicalMemory / 1_073_741_824)

    /// The model id as typed, trimmed ("" when empty).
    var modelID: String {
        model.trimmingCharacters(in: .whitespaces)
    }
    /// Parsed port, nil when the field isn't a number.
    var portValue: Int? {
        Int(port.trimmingCharacters(in: .whitespaces))
    }
    /// Inline validation shown under the field; nil = valid.
    var portError: String? {
        guard let v = portValue else { return "must be a number" }
        guard (1...65535).contains(v) else { return "must be between 1 and 65535" }
        return nil
    }
    /// The typed Prompt step time as whole milliseconds, nil when the
    /// field is blank (splash's 500 ms default) or not a whole number.
    var decodeGapValue: Int? {
        let t = decodeGap.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return Int(t)
    }
    /// Inline validation for the Prompt step time field; nil = valid.
    var decodeGapError: String? {
        guard !decodeGap.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let v = decodeGapValue, (1...30000).contains(v) else {
            return "must be a whole number of milliseconds, 1 to 30,000"
        }
        return nil
    }
    var modelError: String? {
        modelID.isEmpty ? "is required" : nil
    }
    /// The sampling field names splash's --sampling-default accepts.
    static let samplingFields = ["temperature", "top_p", "top_k", "min_p",
                                 "presence_penalty", "frequency_penalty",
                                 "repetition_penalty"]
    /// The Energy mode picker's shares below the server's 100 default
    /// (splash 1.8.1's --gpu-share); a persisted share in between snaps to
    /// the nearest of these (nil = the server's default stays itself).
    static let gpuShareChoices: [Int] = [100, 75, 50]

    /// The offered share nearest a persisted one, nil for nil: the picker
    /// has no tag for a value it doesn't offer.
    private static func nearestOfferedShare(_ share: Int?) -> Int? {
        guard let share else { return nil }
        return gpuShareChoices.min { abs($0 - share) < abs($1 - share) }
    }
    /// The concurrency limits the picker offers: 1 through 8 on every Mac
    /// (splash 1.9.0 raised the cap to 64), then 12, 16 and 24, and 32,
    /// 48 and 64 only on a Mac with more than 36 GB of memory — each lane
    /// costs memory for its states and arenas (splash's own app offers
    /// 32 and 64 only there). A persisted value the list doesn't offer
    /// (a hand-edited file) is always included, so the picker has a
    /// matching tag; the result is sorted and duplicate-free.
    static func concurrencyChoices(macMemoryGB: Int, current: Int?) -> [Int] {
        var choices = Array(1...8) + [12, 16, 24]
        if macMemoryGB > 36 {
            choices += [32, 48, 64]
        }
        if let current, !choices.contains(current) {
            choices.append(current)
        }
        return Array(Set(choices)).sorted()
    }
    /// The Loop adapter picker's choices, in order. `off` writes an empty
    /// `loopAdapter`; `two`/`three` write the published Looped-Qwen4-35B-A3B
    /// adapter's Hub path; `custom` writes whatever the text field holds.
    /// The choice is derived from the stored string, so a config saved by an
    /// older app — or hand-edited — still opens on the row it means.
    enum LoopAdapterChoice: String, CaseIterable {
        case off, two, three, custom

        /// The `--loop-adapter` value the two published adapters pass.
        static let twoPasses = "sliderforthewin/Looped-Qwen4-35B-A3B:mlx/default_t2"
        static let threePasses = "sliderforthewin/Looped-Qwen4-35B-A3B:mlx/default_t3"

        /// The choice a stored `loopAdapter` value stands for: blank is Off,
        /// either published path is its preset, and anything else — a local
        /// folder or another Hub path — is Custom.
        static func derive(_ stored: String) -> LoopAdapterChoice {
            let t = stored.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { return .off }
            if t == twoPasses { return .two }
            if t == threePasses { return .three }
            return .custom
        }

        /// The `--loop-adapter` value a choice writes: nil for Off, the
        /// preset's path for the two presets, and the field's own text for
        /// Custom (trimmed, or nil when blank).
        func storedValue(_ custom: String) -> String? {
            switch self {
            case .off: return nil
            case .two: return Self.twoPasses
            case .three: return Self.threePasses
            case .custom:
                let t = custom.trimmingCharacters(in: .whitespaces)
                return t.isEmpty ? nil : t
            }
        }
    }

    /// The Thinking budget picker's choices, in order. `noCap` writes a nil
    /// `thinkingTokenBudget`; the three presets write their token count;
    /// `custom` writes whatever the numeric field holds.
    enum ThinkingBudgetChoice: String, CaseIterable {
        case noCap, k1024, k4096, k16384, custom

        /// The presets, in the picker's order, as choices.
        static let offered: [ThinkingBudgetChoice] = [.k1024, .k4096, .k16384]

        /// A preset's token count (0 for No cap and Custom, which have
        /// none): the one place the three budgets are written down.
        static func budget(of choice: ThinkingBudgetChoice) -> Int {
            switch choice {
            case .k1024: return 1024
            case .k4096: return 4096
            case .k16384: return 16384
            case .noCap, .custom: return 0
            }
        }

        /// A preset's row label, e.g. "1,024 tokens": the count grouped in
        /// this locale's digits inside the catalogs' "%@ tokens". Localize
        /// first, then fill the count in — a `LocalizedStringKey` built from
        /// the finished string never matches the catalog key, which leaves
        /// the word in English.
        static func label(of choice: ThinkingBudgetChoice) -> String {
            let grouped = NumberFormatter.localizedString(
                from: NSNumber(value: budget(of: choice)), number: .decimal)
            return String(format: String(localized: "%@ tokens"), grouped)
        }

        /// The choice a stored `thinkingTokenBudget` stands for: nil is No
        /// cap, an offered count is its preset, and any other positive count
        /// — a hand-edited 8192, say — is Custom.
        static func derive(_ stored: Int?) -> ThinkingBudgetChoice {
            guard let n = stored, n > 0 else { return .noCap }
            return offered.first { budget(of: $0) == n } ?? .custom
        }

        /// The budget a choice writes: nil for No cap, the preset's count for
        /// the three presets, and the field's own value for Custom (nil
        /// while it is blank or not a whole number).
        func storedValue(_ custom: Int?) -> Int? {
            switch self {
            case .noCap: return nil
            case .k1024, .k4096, .k16384: return Self.budget(of: self)
            case .custom: return custom
            }
        }
    }

    /// The typed Thinking budget as whole tokens, nil when the field is
    /// blank or not a whole number (the Prompt step time field's rule).
    var thinkingBudgetValue: Int? {
        let t = thinkingBudgetField.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        return Int(t)
    }
    /// Inline validation for the Thinking budget's Custom field; nil = valid.
    /// Only the Custom row reads the field, so a preset or No cap never shows
    /// an error (or blocks Save) over text the picker has hidden. Blank stays
    /// valid — it means no cap, the server's own default — so the error only
    /// appears once something is typed that isn't a positive count.
    var thinkingBudgetError: String? {
        guard thinkingBudgetChoice == .custom else { return nil }
        guard !thinkingBudgetField.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        guard let v = thinkingBudgetValue, v > 0 else {
            return "must be a whole number of tokens, greater than 0"
        }
        return nil
    }
    /// Inline validation for the Sampling defaults field; nil = valid.
    var samplingDefaultsError: String? {
        for pair in samplingDefaults.split(whereSeparator: \.isWhitespace) {
            let kv = pair.split(separator: "=", maxSplits: 1,
                                omittingEmptySubsequences: false)
            guard kv.count == 2,
                  Self.samplingFields.contains(String(kv[0])),
                  Double(kv[1]) != nil else {
                return "must be NAME=VALUE pairs, NAME one of: "
                    + Self.samplingFields.joined(separator: ", ")
            }
        }
        return nil
    }
    /// False while a field shows an error; Save is disabled then.
    var isValid: Bool {
        portError == nil && modelError == nil && samplingDefaultsError == nil
            && decodeGapError == nil && thinkingBudgetError == nil
            && extraArgsError == nil && networkError == nil && apiKeyError == nil
    }

    /// Inline validation for the Extra arguments field; nil = valid. The
    /// app generates --model, --port, --api-key and --host itself:
    /// splash takes the last occurrence of a repeated flag, so one
    /// carried here would override them — the field may not.
    var extraArgsError: String? {
        for token in SplashConfig.parseExtraArguments(extraArgs)
        where SplashConfig.isOwnedArgumentFlag(token) {
            return "can't carry \(token) — the app sets it"
        }
        return nil
    }

    /// Why the network choice can't be saved: LAN access without an API
    /// key. The toggle is only offered with a key set; this covers
    /// clearing the key while the toggle stays on.
    var networkError: String? {
        lanAccess && apiKeyIsBlank ? "needs an API key" : nil
    }

    /// Inline validation for the API key field; nil = valid. splash
    /// refuses a start with a key holding anything but visible ASCII —
    /// no spaces, no control characters, nothing outside ASCII
    /// (`validate_api_key`) — and a bad key would only surface as a
    /// failed start, so the form refuses it here.
    var apiKeyError: String? {
        guard !apiKeyIsBlank else { return nil }
        for ch in apiKey {
            guard let ascii = ch.asciiValue, (33...126).contains(Int(ascii)) else {
                return "must be visible ASCII, with no spaces"
            }
        }
        return nil
    }

    /// The selected model from the list (nil while Custom is shown).
    var selectedModel: KnownModel? {
        modelChoices.first { $0.id == model.trimmingCharacters(in: .whitespaces) }
    }

    /// GB this Mac is short of the selected model's target RAM, if any.
    var modelMemoryShortfallGB: Int? {
        guard let m = selectedModel, let need = m.minMemoryGB,
              need > Self.macMemoryGB else { return nil }
        return need - Self.macMemoryGB
    }

    init(config: SplashConfig) {
        base = config
        model = config.model
        customModel = !SplashModels.offered.contains { $0.id == config.model }
        port = String(config.port)
        maxMemory = config.maxMemory ?? ""
        idleRelease = config.idleRelease ?? ""
        maxContext = config.maxContext ?? ""
        languageOnly = config.languageOnly
        kvFormat = config.kvFormat ?? "int8"
        stateFormat = config.stateFormat ?? "fp32"
        disableANE = config.disableANE
        maxCacheDisk = config.maxCacheDisk ?? ""
        persistentCache = config.persistentCache
        cacheHistorySpacing = config.cacheHistorySpacing ?? ""
        loopAdapter = config.loopAdapter ?? ""
        loopAdapterChoice = LoopAdapterChoice.derive(config.loopAdapter ?? "")
        thinkingBudgetChoice = ThinkingBudgetChoice.derive(config.thinkingTokenBudget)
        thinkingBudgetField = config.thinkingTokenBudget.map { String($0) } ?? ""
        lora = config.lora ?? ""
        extraArgs = config.extraArgs ?? ""
        lanAccess = config.lanAccess
        allowedHosts = config.allowedHosts ?? ""
        // The key comes from the Keychain, never from the config: a
        // reload keeps whatever is stored, whatever config it is given.
        apiKey = APIKeyStore.load() ?? ""
        strictThinkingMode = config.strictThinkingMode
        pleFileCacheMode = config.pleFileCacheMode
        expertFileCache = config.expertFileCache
        draftModel = config.draftModel ?? ""
        fieldsModel = config.model
        maxConcurrentRequests = config.maxConcurrentRequests
        // A hand-edited file can carry a share the Energy mode picker
        // doesn't offer (any 50–100); snap to the nearest offered one, as
        // the weights and grace fields below do.
        gpuShare = Self.nearestOfferedShare(config.gpuShare)
        decodeGap = config.decodeGap.map { String($0) } ?? ""
        samplingDefaults = config.samplingDefaults ?? ""
        activations = config.activations ?? "auto"
        verifyRows = config.verifyRows ?? "auto"
        cachedStates = config.cachedStates ?? "int8"
        recalibrateANE = config.recalibrateANE
        // A hand-edited file can carry a value the pickers don't offer
        // (any weights string, any 0–15 grace); snap to the nearest offered
        // one, else the Picker has no matching tag.
        weights = config.weights == "auto" ? "auto" : "original"
        if let n = config.shutdownTimeout {
            let nearest = [0, 5, 10, 15].min { abs($0 - n) < abs($1 - n) }
            shutdownTimeout = nearest == 5 ? nil : nearest
        } else {
            shutdownTimeout = nil
        }
        pinModelVersion = config.pinModelVersion
        refreshInterval = config.refreshInterval
        graphMinutes = config.graphMinutes
        adaptivePolling = config.adaptivePolling
        menuBarDisplay = config.menuBarDisplay
        autoRestart = config.autoRestart
        startServerOnLaunch = config.startServerOnLaunch
        launchAtLogin = config.launchAtLogin
        checkForUpdates = config.checkForUpdates
        notifyRequestFinished = config.notificationsEnabled(.requestFinished)
        notifyRequestStuck = config.notificationsEnabled(.requestStuck)
        notifyModelReady = config.notificationsEnabled(.modelReady)
        notifyThermal = config.notificationsEnabled(.thermal)
        notifyWeightsReleased = config.notificationsEnabled(.weightsReleased)
        notifyCrash = config.notificationsEnabled(.crash)
        notifyAppUpdate = config.notificationsEnabled(.appUpdate)
        theme = config.theme
        temperatureUnit = config.temperatureUnit
        gaugesShown = config.gaugesShown
        graphShown = config.graphShown
        lastRequestShown = config.lastRequestShown
        loadShown = config.loadShown
        todayShown = config.todayShown
        serverShown = config.serverShown
        quickSettingsShown = config.quickSettingsShown
        language = AppLanguage.selected()

        // Scanning the Hugging Face cache walks and resolves every snapshot
        // file, so keep it off the main thread.
        rescan()

        // Check a typed-in custom id once typing pauses, in the background.
        Publishers.CombineLatest($model, $customModel)
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .map { $0.0.trimmingCharacters(in: .whitespaces) }
            .sink { [weak self] id in
                guard let self, self.customModel, !id.isEmpty,
                      self.customSizes[id] == nil else { return }
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let size = SplashModels.downloadedSize(id)
                    DispatchQueue.main.async { self?.customSizes[id] = .some(size) }
                }
            }
            .store(in: &cancellables)

        // The model field's value decides which model the three per-model
        // fields belong to: a change moves them in and out of the
        // overrides. Immediate, not debounced like the size check: a
        // half-typed custom id must not leave the fields belonging to a
        // model they aren't for.
        $model
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .removeDuplicates()
            .sink { [weak self] id in self?.modelFieldChanged(to: id) }
            .store(in: &cancellables)
        reloadingForm = false
    }

    /// The model field moved to another id: the three per-model fields
    /// belong to the model being left — store them under it — and take
    /// the new model's saved values, blank when it has none.
    private func modelFieldChanged(to id: String) {
        guard !reloadingForm, id != fieldsModel else { return }
        var overrides = pendingModelOverrides ?? base.modelOverrides
        Self.stashModelOverride(&overrides, model: fieldsModel,
                                draftModel: draftModel, lora: lora, extraArgs: extraArgs)
        fieldsModel = id
        pendingModelOverrides = overrides
        let next = overrides[id]
        draftModel = next?.draftModel ?? ""
        lora = next?.lora ?? ""
        extraArgs = next?.extraArgs ?? ""
    }

    /// Records the three fields under `model` in `overrides`, removing
    /// an all-blank entry.
    private static func stashModelOverride(_ overrides: inout [String: SplashConfig.ModelOverride],
                                           model: String, draftModel: String,
                                           lora: String, extraArgs: String) {
        let o = SplashConfig.ModelOverride(draftModel: blank(draftModel),
                                           lora: blank(lora),
                                           extraArgs: blank(extraArgs))
        if o.isEmpty { overrides.removeValue(forKey: model) } else { overrides[model] = o }
    }

    /// Whether the API key field is blank: the LAN toggle's gate — the
    /// network choice needs a key, splash serving plain HTTP without one.
    var apiKeyIsBlank: Bool {
        apiKey.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var asConfig: SplashConfig {
        var c = SplashConfig.default
        // The UI gates Save on isValid, so the fallbacks below are only
        // reached if this is called with fields the form wouldn't accept.
        c.model = modelID.isEmpty ? SplashConfig.default.model : modelID
        c.port = portValue ?? c.port
        c.maxMemory = Self.blank(maxMemory)
        c.idleRelease = Self.blank(idleRelease)
        c.maxContext = Self.blank(maxContext)
        c.maxCacheDisk = Self.blank(maxCacheDisk)
        c.languageOnly = languageOnly
        c.kvFormat = kvFormat == "int8" ? nil : kvFormat
        c.stateFormat = stateFormat == "fp32" ? nil : stateFormat
        c.disableANE = disableANE
        c.persistentCache = persistentCache
        c.cacheHistorySpacing = Self.blank(cacheHistorySpacing)
        // The picker's own choice decides the stored value, so choosing a
        // preset writes it and Off clears the field.
        c.loopAdapter = loopAdapterChoice.storedValue(loopAdapter)
        c.thinkingTokenBudget = thinkingBudgetChoice.storedValue(thinkingBudgetValue)
        c.lora = Self.blank(lora)
        c.extraArgs = Self.blank(extraArgs)
        c.lanAccess = lanAccess
        c.allowedHosts = Self.blank(allowedHosts)
        c.strictThinkingMode = strictThinkingMode
        c.pleFileCacheMode = pleFileCacheMode
        c.expertFileCache = expertFileCache
        c.draftModel = Self.blank(draftModel)
        // The draft, LoRA and extra arguments belong to the model the
        // form names (the swap sink keeps fieldsModel in step): store
        // them under it, carrying the swaps made while the form was
        // open. Every model the picker can name counts as real — the
        // catalog plus the downloaded variants found in the cache — as
        // does the form's model and anything a saved file carried;
        // entries none of those carry (fragments of a custom id typed
        // part-way) never reach the file.
        var overrides = pendingModelOverrides ?? base.modelOverrides
        Self.stashModelOverride(&overrides, model: c.model,
                                draftModel: draftModel, lora: lora, extraArgs: extraArgs)
        let knownIDs = Set(modelChoices.map { $0.id })
        c.modelOverrides = overrides.filter {
            knownIDs.contains($0.key) || $0.key == c.model
                || base.modelOverrides[$0.key] != nil
        }
        c.maxConcurrentRequests = maxConcurrentRequests
        c.gpuShare = gpuShare
        c.decodeGap = decodeGapValue
        c.samplingDefaults = Self.blank(samplingDefaults)
        c.activations = activations == "auto" ? nil : activations
        c.verifyRows = verifyRows == "auto" ? nil : verifyRows
        c.cachedStates = cachedStates == "int8" ? nil : cachedStates
        c.recalibrateANE = recalibrateANE
        c.weights = weights == "original" ? nil : weights
        c.shutdownTimeout = shutdownTimeout
        c.pinModelVersion = pinModelVersion
        c.refreshInterval = refreshInterval
        c.graphMinutes = graphMinutes
        c.adaptivePolling = adaptivePolling
        c.menuBarDisplay = menuBarDisplay
        c.autoRestart = autoRestart
        c.startServerOnLaunch = startServerOnLaunch
        c.launchAtLogin = launchAtLogin
        c.checkForUpdates = checkForUpdates
        c.notifications = [
            NotificationKind.requestFinished.rawValue: notifyRequestFinished,
            NotificationKind.requestStuck.rawValue: notifyRequestStuck,
            NotificationKind.modelReady.rawValue: notifyModelReady,
            NotificationKind.thermal.rawValue: notifyThermal,
            NotificationKind.weightsReleased.rawValue: notifyWeightsReleased,
            NotificationKind.crash.rawValue: notifyCrash,
            NotificationKind.appUpdate.rawValue: notifyAppUpdate,
        ]
        c.theme = theme
        c.temperatureUnit = temperatureUnit
        // The flyout's pin state and position live with the app, not the
        // form: carrying them through keeps a Save from resetting them.
        c.panelPinned = base.panelPinned
        c.pinnedPanelTopLeft = base.pinnedPanelTopLeft
        // The flyout's section show/hide toggles: the form's checkboxes.
        c.gaugesShown = gaugesShown
        c.graphShown = graphShown
        c.lastRequestShown = lastRequestShown
        c.loadShown = loadShown
        c.todayShown = todayShown
        c.serverShown = serverShown
        c.quickSettingsShown = quickSettingsShown
        // The chevron's expanded state isn't a form field (it stays at the
        // default here); applySettings applies the flyout's live state on a
        // normal Save, or the default on a reset.
        // Gauge colors live in the flyout (right-click), not the form: a
        // Save carries the current picks through — or clears them after
        // "Reset to defaults".
        c.gaugeColors = didResetToDefaults ? [:] : base.gaugeColors
        return c
    }

    /// Whether the model in the field is downloaded, from the background
    /// scan (listed models) or a debounced background check (custom ids).
    var currentStatus: DownloadStatus {
        let id = model.trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return .notDownloaded }
        if let size = downloadedSizes[id] { return .downloaded(size) }
        if let checked = customSizes[id] {
            return checked.map { .downloaded($0) } ?? .notDownloaded
        }
        if customModel || !scanned { return .checking }
        return .notDownloaded
    }

    /// Runs the background cache scan; call it again after the cache
    /// changed (e.g. Manage models) so the picker's downloaded list
    /// refreshes.
    func rescan() {
        let initialModel = base.model
        rescanGeneration += 1
        let generation = rescanGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let scan = SplashModels.scan()
            DispatchQueue.main.async {
                guard let self, generation == self.rescanGeneration else { return }
                self.modelChoices = SplashModels.choices(extras: scan.extras)
                self.downloadedSizes = scan.sizes
                self.scanned = true
                // The saved model turned out to be a downloaded variant: list it.
                if self.customModel, self.model == initialModel,
                   scan.extras.contains(where: { $0.id == initialModel }) {
                    self.customModel = false
                }
            }
        }
    }

    /// Reloads all form fields from `config`, discarding any unsaved edits
    /// and clearing the reset-to-defaults flag.
    func reload(from config: SplashConfig) {
        // The swap sink reads a half-assigned form mid-reload: stand it
        // down until every field is in place.
        reloadingForm = true
        defer { reloadingForm = false }
        base = config
        model = config.model
        customModel = !modelChoices.contains { $0.id == config.model }
        port = String(config.port)
        maxMemory = config.maxMemory ?? ""
        idleRelease = config.idleRelease ?? ""
        maxContext = config.maxContext ?? ""
        languageOnly = config.languageOnly
        kvFormat = config.kvFormat ?? "int8"
        stateFormat = config.stateFormat ?? "fp32"
        disableANE = config.disableANE
        maxCacheDisk = config.maxCacheDisk ?? ""
        persistentCache = config.persistentCache
        cacheHistorySpacing = config.cacheHistorySpacing ?? ""
        loopAdapter = config.loopAdapter ?? ""
        loopAdapterChoice = LoopAdapterChoice.derive(loopAdapter)
        thinkingBudgetChoice = ThinkingBudgetChoice.derive(config.thinkingTokenBudget)
        thinkingBudgetField = config.thinkingTokenBudget.map { String($0) } ?? ""
        lora = config.lora ?? ""
        extraArgs = config.extraArgs ?? ""
        lanAccess = config.lanAccess
        allowedHosts = config.allowedHosts ?? ""
        // The key comes from the Keychain, never from the config.
        apiKey = APIKeyStore.load() ?? ""
        strictThinkingMode = config.strictThinkingMode
        pleFileCacheMode = config.pleFileCacheMode
        expertFileCache = config.expertFileCache
        draftModel = config.draftModel ?? ""
        fieldsModel = config.model
        pendingModelOverrides = nil
        maxConcurrentRequests = config.maxConcurrentRequests
        gpuShare = Self.nearestOfferedShare(config.gpuShare)
        decodeGap = config.decodeGap.map { String($0) } ?? ""
        samplingDefaults = config.samplingDefaults ?? ""
        activations = config.activations ?? "auto"
        verifyRows = config.verifyRows ?? "auto"
        cachedStates = config.cachedStates ?? "int8"
        recalibrateANE = config.recalibrateANE
        weights = config.weights == "auto" ? "auto" : "original"
        if let n = config.shutdownTimeout {
            let nearest = [0, 5, 10, 15].min { abs($0 - n) < abs($1 - n) }
            shutdownTimeout = nearest == 5 ? nil : nearest
        } else {
            shutdownTimeout = nil
        }
        pinModelVersion = config.pinModelVersion
        refreshInterval = config.refreshInterval
        graphMinutes = config.graphMinutes
        adaptivePolling = config.adaptivePolling
        menuBarDisplay = config.menuBarDisplay
        autoRestart = config.autoRestart
        startServerOnLaunch = config.startServerOnLaunch
        launchAtLogin = config.launchAtLogin
        checkForUpdates = config.checkForUpdates
        notifyRequestFinished = config.notificationsEnabled(.requestFinished)
        notifyRequestStuck = config.notificationsEnabled(.requestStuck)
        notifyModelReady = config.notificationsEnabled(.modelReady)
        notifyThermal = config.notificationsEnabled(.thermal)
        notifyWeightsReleased = config.notificationsEnabled(.weightsReleased)
        notifyCrash = config.notificationsEnabled(.crash)
        notifyAppUpdate = config.notificationsEnabled(.appUpdate)
        theme = config.theme
        temperatureUnit = config.temperatureUnit
        gaugesShown = config.gaugesShown
        graphShown = config.graphShown
        lastRequestShown = config.lastRequestShown
        loadShown = config.loadShown
        todayShown = config.todayShown
        serverShown = config.serverShown
        quickSettingsShown = config.quickSettingsShown
        language = AppLanguage.selected()
        didResetToDefaults = false
    }

    /// Restores every field to its default, as `SplashConfig.default`
    /// defines it (blank = splash's own default for that flag).
    func resetToDefaults() {
        let previousBase = base
        reload(from: .default)
        base = previousBase
        customModel = !SplashModels.offered.contains { $0.id == SplashConfig.default.model }
        language = ""
        didResetToDefaults = true
    }

    private static func blank(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : t
    }
}

/// Form for the `splash serve` command-line parameters.
struct SettingsView: View {
    @ObservedObject var settings: SettingsModel
    @ObservedObject var harnesses: HarnessModel
    /// Returns whether the config was written (or needed no write), so
    /// the language choice persists only on a successful save.
    let onSave: (SplashConfig) -> Bool
    let onDismiss: () -> Void
    let onManageModels: () -> Void

    /// Help text shared by the Model row and the Custom field row.
    private static var modelHelp: String {
        String(localized: "--model: a supported model, or Custom… for any Hugging Face model as OWNER/REPO[:VARIANT] with the GGUF variant after ':'. Downloaded models are found in the Hugging Face cache; others download on first start, along with their draft.")
    }

    /// Help text shared by the Thinking budget picker and its Custom field.
    private static var thinkingBudgetHelp: String {
        // The key is long enough that its literals are split across source
        // lines; Swift concatenates them in a `let`, and
        // String(localized:) takes the one result.
        let key = "--thinking-token-budget (splash 1.7.2+): the most thinking tokens a request may spend before splash closes its thinking and the model answers with what is left "
            + "of the output limit. It applies to a Chat Completions or Responses request that sets no thinking_token_budget of its own, and to a Messages request whose "
            + "thinking is adaptive; a Messages request with enabled thinking keeps its own budget_tokens, and text completions refuse a budget with 400. No cap is the "
            + "server's default — unset, thinking has no cap. An older splash omits the flag."
        return (Bundle.main.localizedString(forKey: key, value: nil, table: nil))
    }

    /// Help text for the Loop adapter picker.
    private static var loopAdapterHelp: String {
        // The key is long enough that its literals are split across source
        // lines; Swift concatenates them in a `let`, and
        // String(localized:) takes the one result.
        let key = "--loop-adapter (splash 1.7.7+; Hub 1.7.8+): runs Qwen4-35B-A3B looped, its middle layers 12 to 27 running again for each token. Off (default) runs it plain; Two "
            + "passes runs them twice and Three passes three times. On a 32-core M5 Max with the MLX 4-bit model that measured 230 tok/s plain, 178 with two passes and 137 "
            + "with three, and three passes take about 1.8 times the KV and state of the plain model per token. Custom… takes another Looped Qwen4 adapter — a folder holding "
            + "loop_adapter_mlx.json and loop_adapter_mlx.safetensors, as Looped-Qwen4-35B-A3B ships them, or a Hub repository as OWNER/REPO:FOLDER. With a Hub path, splash "
            + "downloads the adapter into the Hub cache when the server starts, unless HF_HUB_OFFLINE is set. Only Qwen4-35B-A3B takes a loop adapter; another family starts "
            + "without it."
        return (Bundle.main.localizedString(forKey: key, value: nil, table: nil))
    }

    /// Help text for the Loop adapter's Custom field.
    private static var loopAdapterCustomHelp: String {
        // The key is long enough that its literals are split across source
        // lines; Swift concatenates them in a `let`, and
        // String(localized:) takes the one result.
        let key = "--loop-adapter (splash 1.7.7+; Hub 1.7.8+): a Looped Qwen4 adapter's folder — loop_adapter_mlx.json and .safetensors, as Looped-Qwen4-35B-A3B ships them — on "
            + "disk, or of a Hub repository as OWNER/REPO:FOLDER, e.g. sliderforthewin/Looped-Qwen4-35B-A3B:mlx/default_t3, which runs Qwen4-35B-A3B's middle layers two or "
            + "three times per token. With a Hub path, splash fetches the two files into the Hub cache when the server starts, unless HF_HUB_OFFLINE is set. Blank = none."
        return (Bundle.main.localizedString(forKey: key, value: nil, table: nil))
    }

    /// Help text for the API key field.
    private static var apiKeyHelp: String {
        String(localized: "--api-key (default: SPLASH_API_KEY): the key a server started with --api-key requires on every request. The app sends it as a Bearer token on its own requests, and starts the server it launches with it in the environment (SPLASH_API_KEY) — not the command line, where ps would show it. Stored in this Mac's Keychain, not in the config file. A server started outside the app with its own key: type the same key here. Blank = no key.")
    }

    /// Help text for the LAN access toggle.
    private static var lanAccessHelp: String {
        String(localized: "--host 0.0.0.0: serve on every interface, so other machines on your network can reach the server at this Mac's address; the app keeps watching it on 127.0.0.1. splash serves plain HTTP — anyone who can reach the port can read prompts and answers — so this needs an API key, which the field above sets. Changing it restarts the server.")
    }

    /// Help text for the Allowed hosts field.
    private static var allowedHostsHelp: String {
        String(localized: "--allowed-host: an additional HTTP Host name the server accepts, comma-separated — e.g. this Mac's .local name, so a client that reaches the server by name instead of its IP is not refused with 403. Does not change the bind address. Blank = none. Changing it restarts the server.")
    }

    /// Help text for the Extra arguments field.
    private static var extraArgumentsHelp: String {
        String(localized: "Flags appended to splash serve's command line after the ones the app generates — e.g. --offline, --no-webui, --queue-size 64. splash's parser takes the last occurrence of a repeated flag, so these win over the app's — except the app's own --model, --port, --api-key and --host, which this field may not carry. splash serve --help lists every option. Blank = none. Changing it restarts the server.")
    }

    /// The config file's path, with the home directory shown as ~.
    private var configFileDisplay: String {
        SplashConfig.configURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                modelPane
                    .tabItem { Label("Model", systemImage: "cpu") }
                harnessPane
                    .tabItem { Label("AI harness", systemImage: "terminal") }
                serverPane
                    .tabItem { Label("Server", systemImage: "server.rack") }
                notificationsPane
                    .tabItem { Label("Notifications", systemImage: "bell") }
                appPane
                    .tabItem { Label("App", systemImage: "gearshape") }
                aboutPane
                    .tabItem { Label("About", systemImage: "info.circle") }
            }
            // One SettingsModel backs every tab, so this bar always acts
            // on the whole draft, whatever tab is open.
            HStack {
                Button("Reset to defaults", action: { settings.resetToDefaults() })
                    .help("Set every option to its default. Nothing is saved or restarted until you press Save.")
                Spacer()
                Button("Cancel", action: onDismiss)
                    .help("Close without saving.")
                Button("Save", action: {
                    let languageChanged = AppLanguage.selected() != settings.language
                    guard onSave(settings.asConfig) else { return }
                    if languageChanged {
                        AppLanguage.persist(settings.language)
                        // The choice is persisted, but macOS reads the app's
                        // language at launch, so offer the relaunch.
                        let alert = NSAlert()
                        alert.messageText = String(localized: "Relaunch to apply the language?")
                        alert.informativeText = String(localized: "The new language takes effect when Splash Menu Bar relaunches. The splash server keeps running.")
                        alert.addButton(withTitle: String(localized: "Relaunch Now"))
                        alert.addButton(withTitle: String(localized: "Later"))
                        if alert.runModal() == .alertFirstButtonReturn {
                            AppDelegate.shared?.relaunch()
                        }
                    }
                })
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!settings.isValid)
                .help("Save these options to ~/.splashmenubar.json and restart splash with them.")
            }
            .padding(12)
        }
        .frame(width: 560)
        .preferredColorScheme(settings.theme.colorScheme)
    }

    // MARK: - Panes

    private var modelPane: some View {
        Form {
            Section {
                if settings.customModel {
                    LabeledContent("Model") {
                        TextField("OWNER/REPO[:VARIANT]", text: $settings.model)
                            .textFieldStyle(.roundedBorder)
                    }
                    .help(Self.modelHelp)
                    if let err = settings.modelError {
                        Text("Model \(err)")
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                    }
                } else {
                    modelPicker
                        .help(Self.modelHelp)
                }
                VStack(alignment: .leading, spacing: 4) {
                    modelStatus
                    if let need = settings.selectedModel?.minMemoryGB,
                       settings.modelMemoryShortfallGB != nil {
                        Label("Needs about \(need) GB of RAM — this Mac has \(SettingsModel.macMemoryGB) GB, so this model will likely not run here",
                              systemImage: "exclamationmark.triangle")
                            .foregroundColor(.orange)
                            .font(.system(size: 10))
                    }
                    if !settings.customModel, let about = settings.selectedModel?.about {
                        Text(about)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                }
                LabeledContent("Model cache") {
                    Button("Manage…") { onManageModels() }
                }
                .help("The Hugging Face cache (~/.cache/huggingface/hub) where splash keeps downloaded models, including the separate versions of a repo it has fetched. Manage lists them, downloads new models, and removes what's no longer wanted.")
                Toggle("Pin model version", isOn: $settings.pinModelVersion)
                    .help("--revision: pin splash to the commit of the model already in the Hugging Face cache, so a new commit on the repository's default branch is not re-downloaded over the copy on disk. Off by default, when splash follows the default branch. With no complete copy in the cache there is no version to pin, so the first start downloads as usual and only restarts after are pinned.")
            }
        }
        .formStyle(.grouped)
    }

    private var harnessPane: some View {
        Form {
            Section {
                Picker("AI harness", selection: $harnesses.selectedID) {
                    ForEach(harnesses.supported) { h in
                        if harnesses.installedIDs.contains(h.id) {
                            Text(h.name).tag(Optional(h.id))
                        } else {
                            // The ternary form coerced both branches to String
                            // and skipped localization of "(not installed)".
                            Text("\(h.name) (not installed)").tag(Optional(h.id))
                        }
                    }
                }
                .labelsHidden()
                .help("Point a coding harness at the splash server. Auto Connect writes the harness's own configuration, so it uses splash from a terminal too; start it in a new session after connecting. Every supported harness is listed; the uninstalled ones can be connected once their binary is on the PATH.")
                .onChange(of: harnesses.selectedID) { _ in
                    harnesses.selectionChanged()
                }
                VStack(alignment: .leading, spacing: 4) {
                    harnessStatusLine
                    HStack(spacing: 8) {
                        let title: LocalizedStringKey = harnesses.busy ? "Connecting…" : "Auto Connect"
                        Button(title) {
                            harnesses.connect()
                        }
                        .disabled(harnesses.busy || !harnesses.selectedIsInstalled)
                        if !harnesses.selectedIsInstalled {
                            Text("Install it to connect it — Auto Connect writes the harness's own configuration.")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        } else if let note = harnesses.note {
                            Text(note)
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                                .textSelection(.enabled)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var serverPane: some View {
        Form {
            Section {
                LabeledContent("Port") {
                    // An explicit prompt, not a title: a title hoists out of
                    // the LabeledContent as a second gray "8000" beside the
                    // field (read as the remembered value).
                    TextField("", text: $settings.port, prompt: Text("8000"))
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 90)
                }
                .help("--port: HTTP port the server listens on (127.0.0.1).")
                if let err = settings.portError {
                    Text("Port \(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                SecureField("API key", text: $settings.apiKey, prompt: Text("none"))
                    .help(Self.apiKeyHelp)
                if let err = settings.apiKeyError {
                    Text("API key \(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                Toggle("Reachable from the local network", isOn: $settings.lanAccess)
                    // Gated on a key — except when it is already on:
                    // clearing the key must still leave a way to turn
                    // the toggle off (Save then blocks on the error).
                    .disabled(settings.apiKeyIsBlank && !settings.lanAccess)
                    .help(Self.lanAccessHelp)
                if let err = settings.networkError {
                    Text("Local network \(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                TextField("Allowed hosts", text: $settings.allowedHosts,
                          prompt: Text("e.g. mymac.local"))
                    .help(Self.allowedHostsHelp)
                TextField("Max memory", text: $settings.maxMemory, prompt: Text("auto (e.g. 28G)"))
                    .help("--max-memory: Metal memory budget, e.g. 28G. It can only lower the automatic budget. Blank = auto.")
                TextField("Idle release", text: $settings.idleRelease, prompt: Text("10m default (e.g. off)"))
                    .help("--idle-release: time without a request before splash frees the model weights and the prefix cache's memory, writing the cache to the SSD cache first, e.g. 30m, 1h; off keeps them loaded. Blank = 10m.")
                Picker("Stop grace", selection: $settings.shutdownTimeout) {
                    Text("Stop at once (0)").tag(Int?.some(0))
                    Text("5 s (default)").tag(Int?.none)
                    Text("10 s").tag(Int?.some(10))
                    Text("15 s").tag(Int?.some(15))
                }
                .help("--shutdown-timeout: seconds splash gives in-flight requests to finish after a stop (splash 1.7.4+; 5 s by default, at most 15; 0 stops at once on splash 1.8.2+, an older version keeping the 5 s default). Longer lets a running reply finish when you press Stop, at the cost of a slower stop.")
                TextField("Max context", text: $settings.maxContext, prompt: Text("auto (e.g. 100K)"))
                    .help("--max-context: context token limit, e.g. 100K or 1M. Past the model's native window it turns on YaRN, which changes answers, so go higher only when needed. Blank = auto.")
                Picker("KV format", selection: $settings.kvFormat) {
                    Text("int8 (default)").tag("int8")
                    Text("bf16").tag("bf16")
                    Text("4-bit (nvfp4)").tag("nvfp4")
                    Text("4-bit (q4_gs32_zpf16)").tag("q4_gs32_zpf16")
                }
                .help("--kv-format: storage for the KV cache. int8 (default) uses less memory; bf16 uses more; nvfp4 (splash 1.8.0+) is the 4-bit KV Qwen4-35B-A3B was trained with, in about 0.58 times int8's memory; q4_gs32_zpf16 (splash 1.9.1+) is Muse Glimmer 1.5's 4-bit KV, 39% less memory per token across its 13 full-attention layers — its sliding-window layers stay BF16, so a short chat can use more memory than int8. Other models refuse these formats, so the flag is left off for them.")
                if settings.kvFormat == "q4_gs32_zpf16" && !SplashModels.takesQ4KV(settings.modelID) {
                    Text("This 4-bit KV is Muse Glimmer 1.5's — on another model the server starts on int8")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                if settings.kvFormat == "nvfp4" && !SplashModels.takesNVFP4KV(settings.modelID) {
                    Text("4-bit KV is Qwen4-35B-A3B's — on another model the server starts on int8")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                Picker("State format", selection: $settings.stateFormat) {
                    Text("fp32 (default)").tag("fp32")
                    Text("bf16").tag("bf16")
                }
                .help("--state-format: storage for recurrent state. fp32 (default); bf16 halves each state, so memory and the SSD cache hold about twice as many. Muse Glimmer keeps no recurrent state, so it changes only its draft's.")
                Picker("Weights", selection: $settings.weights) {
                    Text("original (default)").tag("original")
                    Text("auto").tag("auto")
                }
                .help("--weights: how the model's weights load. original (default) loads them as published; auto reduces memory use for supported weights. Changing it on splash 1.7.4+ starts the persistent SSD cache cold once.")
                TextField("Max cache disk", text: $settings.maxCacheDisk, prompt: Text("auto (e.g. 16G; 0 = off)"))
                    .help("--max-cache-disk: SSD quota for cached KV pages and states, e.g. 16G; 0 disables the SSD cache. Blank = auto (a quarter of free space, at most 32G).")
                Toggle("Language only", isOn: $settings.languageOnly)
                    .help("--language-only: skip loading vision; image, PDF and video input are refused. Saves memory and startup time.")
                Toggle("Disable Neural Engine", isOn: $settings.disableANE)
                    .help("--disable-ane: prefill on the GPU alone. By default long prompts on dense models also use the Neural Engine when that's faster.")
                Toggle("Persistent cache", isOn: $settings.persistentCache)
                    .help("--persistent-cache: keep the SSD prompt cache across restarts, so earlier conversations resume without re-prefilling.")
                TextField("Cache history spacing", text: $settings.cacheHistorySpacing, prompt: Text("8K default (e.g. 4K)"))
                    .help("--cache-history-spacing (splash 1.7.5+): how far apart, in tokens, the SSD cache writes the points of a conversation's earlier turns once it goes on, from 4K; a turn regenerated or edited there recomputes from the nearest point, so a smaller spacing recomputes less and writes more to the SSD. Needs the SSD cache. Blank = 8K.")
                Picker("Finish thinking", selection: $settings.strictThinkingMode) {
                    Text("Off (default)").tag(StrictThinkingMode.off)
                    Text("Auto").tag(StrictThinkingMode.auto)
                    Text("On").tag(StrictThinkingMode.on)
                }
                .help("--strict-thinking: never end a reply while the model is still thinking — some models stop mid-thought, which leaves a coding agent a reply of reasoning alone. Off (the default) lets a reply end whenever the model stops; Auto holds only the requests that offer tools, an agent's turns (splash 1.8.1+); On holds every thinking request — the flag alone, which splash 1.7.8+ already knows. Off and Auto pass their value only on splash 1.8.1+; on older versions the server's own default (off) applies.")
                Picker("Thinking budget", selection: $settings.thinkingBudgetChoice) {
                    Text("No cap (default)").tag(SettingsModel.ThinkingBudgetChoice.noCap)
                    ForEach(SettingsModel.ThinkingBudgetChoice.offered, id: \.self) { choice in
                        Text(verbatim: SettingsModel.ThinkingBudgetChoice.label(of: choice))
                            .tag(choice)
                    }
                    Text("Custom…").tag(SettingsModel.ThinkingBudgetChoice.custom)
                }
                .help(Self.thinkingBudgetHelp)
                if settings.thinkingBudgetChoice == .custom {
                    TextField("Thinking budget", text: $settings.thinkingBudgetField,
                              prompt: Text("tokens, e.g. 8192"))
                        .help(Self.thinkingBudgetHelp)
                }
                if let err = settings.thinkingBudgetError {
                    Text("Thinking budget \(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                Picker("Loop adapter", selection: $settings.loopAdapterChoice) {
                    Text("Off (default)").tag(SettingsModel.LoopAdapterChoice.off)
                    Text("Two passes").tag(SettingsModel.LoopAdapterChoice.two)
                    Text("Three passes").tag(SettingsModel.LoopAdapterChoice.three)
                    Text("Custom…").tag(SettingsModel.LoopAdapterChoice.custom)
                }
                .disabled(!SplashModels.takesLoopAdapter(settings.modelID))
                .help(Self.loopAdapterHelp)
                if settings.loopAdapterChoice == .custom {
                    TextField("Loop adapter", text: $settings.loopAdapter,
                              prompt: Text("none (e.g. OWNER/REPO:FOLDER)"))
                        .help(Self.loopAdapterCustomHelp)
                }
                if !SplashModels.takesLoopAdapter(settings.modelID) {
                    Text("Loop adapter is Qwen4-35B-A3B's — on another model the server starts without it")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                TextField("Draft model", text: $settings.draftModel, prompt: Text("family default (e.g. meta-models/Muse-Glimmer-1.5-30B-INT4-assistant)"))
                    .help("--draft-model (splash 1.9.1+): the speculative-decoding draft, a Hub repository or a local directory, in place of the family's default. Muse Glimmer's default is the publisher's BF16 assistant; meta-models/Muse-Glimmer-1.5-30B-INT4-assistant is its packed INT4 one. Blank = the default.")
                Toggle("Expert file cache", isOn: $settings.expertFileCache)
                    .help("--expert-file-cache on (splash 1.9.1+): a model that streams experts from the SSD reads them through the macOS file cache during decode. Repeated reads can be faster, but a cache miss can take longer. The cached pages count toward system memory outside Max memory, and macOS reclaims them under pressure. Off by default.")
                TextField("LoRA adapter directory", text: $settings.lora, prompt: Text("none (e.g. ~/adapters/my-lora)"))
                    .help("--lora (splash 1.8.1+): a local PEFT LoRA adapter directory for a Hub or local model, applied at runtime without changing its weights. Not supported on an oQh checkpoint: splash refuses the start. Blank = none.")
                Picker("Concurrency limit", selection: $settings.maxConcurrentRequests) {
                    ForEach(SettingsModel.concurrencyChoices(macMemoryGB: SettingsModel.macMemoryGB,
                                                             current: settings.maxConcurrentRequests),
                            id: \.self) { n in
                        if n == 4 {
                            Text("4 (default)").tag(Int?.none)
                        } else {
                            Text("\(n)").tag(Int?.some(n))
                        }
                    }
                }
                .help("--max-concurrent-requests: requests the engine runs at once, 1 to 64 (default 4). More let more clients be answered together, each a little slower, and take memory for their states and arenas — where that streams more of the weights or leaves less context than four would, the start logs both. Above 8 needs splash 1.9.0+; an older version caps it at 8. 32, 48 and 64 are offered only on a Mac with more than 36 GB of memory — each of those lanes costs memory of its own.")
                Picker("Energy mode", selection: $settings.gpuShare) {
                    Text("Server default").tag(Int?.none)
                    Text("High Performance (100%)").tag(Int?.some(100))
                    Text("Balanced (75%)").tag(Int?.some(75))
                    Text("Power Saver (50%)").tag(Int?.some(50))
                }
                .help("--gpu-share (splash 1.8.1+): the share of the time the engine keeps the GPU at work, 50 to 100. Server default (100) leaves the GPU at full tilt; below 100 each command — prefill or decode — owes a pause of its time times 100 / percent − 1, which the engine waits once 50 ms is owed, so the GPU draws less power and the fans may slow down while answers come about that much slower. The server also takes a new share live (POST /v1/gpu-share); a restart brings back the Settings value.")
                TextField("Prompt step time", text: $settings.decodeGap, prompt: Text("500 ms default (e.g. 250)"))
                    .help("--decode-gap (splash 1.9.0+): prompt step time in milliseconds (default 500, 1 to 30,000) — how long each step of a new prompt takes while other answers generate, and the longest each generation step between them may take, so their output pauses for about one of each. Lower keeps the output of other answers smoother but slows prompt processing; higher the reverse. Blank = the server's 500 ms default; an older splash omits the flag.")
                if let err = settings.decodeGapError {
                    Text("Prompt step time \(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
            } header: {
                Text("splash serve — parameters")
            } footer: {
                Text("Changing a splash option restarts the server.")
            }
            Section {
                TextField("Sampling defaults", text: $settings.samplingDefaults,
                          prompt: Text("e.g. temperature=0.7 top_p=0.9"))
                    .help("--sampling-default: the value of a sampling parameter for requests that set none — NAME=VALUE pairs, space separated, one of: temperature, top_p, top_k, min_p, presence_penalty, frequency_penalty, repetition_penalty. Blank = the served model's published sampling.")
                if let err = settings.samplingDefaultsError {
                    Text("Sampling defaults \(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
                Picker("Activations", selection: $settings.activations) {
                    Text("Model's default (auto)").tag("auto")
                    Text("bf16").tag("bf16")
                }
                .help("--activations: the model's own default (auto) — Inkling-2 models run bf16 on splash 1.7.4+; other models round activations to 8 bits where the GPU multiplies them twice as fast (M5 and later), while reading prompts and, for some Muse Glimmer files, while writing — faster, but outputs can differ at near ties. splash 1.9.2+ does this for Qwen4-35B-A3B and Muse Glimmer 1.5 too (1.9.1 kept them on bf16) and rounds more than 1.9.1 did. bf16 keeps every activation exact, for evaluations, parity and beside a LoRA adapter on Muse Glimmer's attention; it also takes back the larger --max-context that splash 1.9.2 can refuse at the very limit of what the Mac holds.")
                Picker("Verify rows", selection: $settings.verifyRows) {
                    Text("auto (default)").tag("auto")
                    Text("all").tag("all")
                }
                .help("--verify-rows: auto (default) picks each decode cycle's verified rows by the costs the start measured — faster, but greedy and seeded outputs can differ from run to run; all verifies every row, so those outputs repeat.")
                Picker("Cached states", selection: $settings.cachedStates) {
                    Text("int8 (default)").tag("int8")
                    Text("exact").tag("exact")
                }
                .help("--cached-states: storage of cached recurrent states. int8 (default) codes take about a quarter of an fp32 state, and a restored state can differ at near ties; exact keeps the State format's precision, so a restore is exact.")
                Toggle("Recalibrate Neural Engine", isOn: $settings.recalibrateANE)
                    .disabled(settings.disableANE)
                    .help("--recalibrate-ane: calibrate the Neural Engine's share of long prompts again at every start instead of taking the one this Mac kept. Useful after another app used the Neural Engine heavily — a calibration taken beside a busy Mac keeps a smaller share. Unavailable while the Neural Engine is disabled.")
                Picker("PLE file cache", selection: $settings.pleFileCacheMode) {
                    Text("Off (default)").tag(PleFileCacheMode.off)
                    Text("Auto").tag(PleFileCacheMode.auto)
                    Text("On").tag(PleFileCacheMode.on)
                }
                .help("--ple-file-cache (splash 1.8.0+ on; Off and Auto 1.8.1+): an MLX checkpoint's streamed PLE table (Qwen3.8-Flash-Next, Qwen4-35B-A3B) reads its rows' scales and biases through the macOS file cache while the Mac has room for their pages — 1.28 GB of Qwen4-35B-A3B's, outside Max memory — so a row the row cache lacks is one SSD read instead of three. On reads through the file cache while macOS reports normal memory pressure; Auto only an MLX checkpoint's table on a Mac of 48 GB or more, while its file cache is also above its floor, and as Off otherwise; Off reads every row uncached. Omitting the flag means the server's default — Auto on splash 1.8.1+; a GGUF's rows read uncached either way.")
                TextField("Extra arguments", text: $settings.extraArgs,
                          prompt: Text("e.g. --offline --no-webui"))
                    .help(Self.extraArgumentsHelp)
                if let err = settings.extraArgsError {
                    Text("Extra arguments \(err)")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                }
            } header: {
                Text("splash serve — advanced")
            } footer: {
                Text("Changing a splash option restarts the server.")
            }
        }
        .formStyle(.grouped)
    }

    private var notificationsPane: some View {
        Form {
            Section {
                Toggle("Request finished", isOn: $settings.notifyRequestFinished)
                    .help("Post a notification when a request that ran at least \(Int(RequestMetrics.notifyMinSeconds)) seconds finishes, with its output tokens and speed. Shorter requests stay silent. App-launched servers only — a server started outside the app has no log for the app to read. Clicking the banner reopens the flyout. Changing it does not restart the server.")
                Toggle("Request appears stuck", isOn: $settings.notifyRequestStuck)
                    .help("Post a notification when a request makes no progress for a minute; the flyout also shows an orange stuck card. Changing it does not restart the server.")
                Toggle("Model ready", isOn: $settings.notifyModelReady)
                    .help("Post a notification when a downloaded model has loaded and is serving; loading a model that is already on disk stays silent. Changing it does not restart the server.")
                Toggle("Thermal warnings", isOn: $settings.notifyThermal)
                    .help("Post a notification when the Mac's thermal state crosses into serious or critical, when the CPU and GPU are being throttled and generation slows down. Changing it does not restart the server.")
                Toggle("splash released the model", isOn: $settings.notifyWeightsReleased)
                    .help("Post a notification when, after idleness, splash frees the model weights and the prefix cache's memory to give the RAM back; the next request restores the weights and reads back what the SSD cache kept. Changing it does not restart the server.")
                Toggle("splash exited", isOn: $settings.notifyCrash)
                    .help("Post a notification with a Start splash action when splash exits on its own. A crash that is being auto-restarted stays silent either way. Changing it does not restart the server.")
                Toggle("New app version", isOn: $settings.notifyAppUpdate)
                    .help("Post a notification when a newer Splash Menu Bar release appears on GitHub; the flyout offers the update. Posted once per version. Changing it does not restart the server.")
            }
        }
        .formStyle(.grouped)
    }

    private var appPane: some View {
        Form {
            Section {
                Picker("Language", selection: $settings.language) {
                    Text("System (\(AppLanguage.systemLanguageName))").tag("")
                    ForEach(AppLanguage.supported, id: \.code) { option in
                        Text(option.name).tag(option.code)
                    }
                }
                .help("The app's UI language. System (the default) follows the computer's language — System Settings → General → Language & Region — and falls back to English when the system language isn't supported. Saving a different language relaunches the app to apply it; the splash server keeps running.")
                Picker("UI refresh", selection: $settings.refreshInterval) {
                    ForEach(SplashConfig.refreshIntervalChoices, id: \.self) { v in
                        Text(v < 1 ? "\(Int(v * 1000)) ms"
                                  : v == 2 ? "\(Int(v)) s (default)"
                                          : "\(Int(v)) s").tag(v)
                    }
                }
                .help("How often the app polls splash's /status endpoint to update the flyout and the menu bar. With Adaptive refresh on, this is the rate while a request is in flight, a model is loading, or the flyout is open; while idle the app polls only every 10 s. Faster is more responsive and costs a little more CPU. Changing only this does not restart the server.")
                Toggle("Adaptive refresh", isOn: $settings.adaptivePolling)
                    .help("Polls splash at the UI refresh rate above while a request is in flight, a model is loading, or the flyout is open, and only every 10 s while idle, to save battery. When off, the UI refresh rate applies at all times. Changing it does not restart the server.")
                Picker("Menu bar shows", selection: $settings.menuBarDisplay) {
                    ForEach(MenuBarDisplayMode.allCases, id: \.self) { m in
                        Text(m.label).tag(m)
                    }
                }
                .help("What the menu bar shows next to the Splash icon. Speed (the default): the live token rate while generating. Model name: the active model's short name. Last request tokens: the output of the last finished request (App-launched servers only — a server started outside the app has no log for the app to read). Icon only: the icon alone. Changing it does not restart the server.")
                Picker("Speed graph span", selection: $settings.graphMinutes) {
                    ForEach(SplashConfig.graphMinutesChoices, id: \.self) { m in
                        Text(m == 5 ? "\(m) min (default)" : "\(m) min").tag(m)
                    }
                }
                .help("How many minutes of generation the tok/s graph shows. Only time spent generating is sampled, so idle gaps don't count. Changing only this does not restart the server.")
                Toggle("Auto-restart", isOn: $settings.autoRestart)
                    .help("If splash exits on its own, start it again after a moment — up to \(SplashProcess.maxAutoRestarts) times in a row before giving up. Pressing Start resets the count; a Stop always wins over it. A crash also gets a notification unless it is being auto-restarted.")
                Toggle("Start 'splash' server on launch", isOn: $settings.startServerOnLaunch)
                    .help("Start the splash server with the model above whenever Splash Menu Bar launches. Off by default: the app opens with the server stopped (a splash already running on the port is still picked up), and you press Start. Changing it does not restart the server.")
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
                    .help("Start Splash Menu Bar when you log in — with Start 'splash' server on launch also on, the splash server comes up without opening the app. Registered as a system login item (System Settings → General → Login Items); changing it does not restart the server.")
                Toggle("Check for updates automatically", isOn: $settings.checkForUpdates)
                    .help("Looks for newer Splash Menu Bar and splash releases on GitHub at launch and every 4 hours, and shows an update card when one is available. Nothing is installed without your confirmation. The first launch asks whether to turn this on; the answer is remembered here.")
                Picker("Appearance", selection: $settings.theme) {
                    ForEach(UITheme.allCases, id: \.self) { t in
                        Text(t.label).tag(t)
                    }
                }
                .help("The flyout's (and this window's) color theme: follow the system's dark/light mode, or force one. The preview here updates as you pick; the flyout takes it on Save. Changing only this does not restart the server.")
                Picker("Temperature", selection: $settings.temperatureUnit) {
                    ForEach(TemperatureUnit.allCases, id: \.self) { u in
                        Text(u.label).tag(u)
                    }
                }
                .help("The unit the chip temperature shows in. System (the default) follows the computer's region — System Settings → General → Language & Region; pick Fahrenheit or Celsius to override it. Changing only this does not restart the server.")
            }
            Section("Flyout sections") {
                Toggle("Gauges", isOn: $settings.gaugesShown)
                    .help("Hide or show the gauge row — the speed rings and the GPU/CPU/RAM bars. Your choice is remembered between launches.")
                Toggle("Graph", isOn: $settings.graphShown)
                    .help("Hide or show the metric graph. Your choice is remembered between launches.")
                Toggle("Last request", isOn: $settings.lastRequestShown)
                    .help("Hide or show the last request section — figures for the most recently finished request, from splash's Done log line. Your choice is remembered between launches.")
                Toggle("Load", isOn: $settings.loadShown)
                    .help("Hide or show the load section — server-wide totals and averages since splash started. Your choice is remembered between launches.")
                Toggle("Today", isOn: $settings.todayShown)
                    .help("Hide or show the today section — aggregates since midnight for today's requests, persisted across server restarts. Your choice is remembered between launches.")
                Toggle("Quick settings", isOn: $settings.quickSettingsShown)
                    .help("Hide or show the quick settings section — the model and the controls that change how the server runs. Your choice is remembered between launches.")
                Toggle("Server", isOn: $settings.serverShown)
                    .help("Hide or show the server section — what splash is serving and where. Your choice is remembered between launches.")
            }
        }
        .formStyle(.grouped)
    }

    private var aboutPane: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    if let icon = NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 72, height: 72)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Splash Menu Bar")
                            .font(.system(size: 16, weight: .semibold))
                        Text("Version \(appVersion)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                            .help("The version of this app (from its bundle).")
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
                LabeledContent("Config file") {
                    Text(configFileDisplay)
                        .textSelection(.enabled)
                }
            }
            Section("Open source & credits") {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button {
                            NSWorkspace.shared.open(URL(string: "https://github.com/incoai/splash")!)
                        } label: {
                            Label("Splash on GitHub", systemImage: "arrow.up.forward.app")
                        }
                        .help("The splash repository on GitHub.")
                        Button {
                            NSWorkspace.shared.open(URL(string: "https://inco.ai")!)
                        } label: {
                            Label("IncoAI", systemImage: "person.2")
                        }
                        .help("The website of IncoAI, the company that makes splash.")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "heart.fill")
                            .foregroundColor(.red)
                        Text("Splash LLM Runtime by IncoAI — Thank you!")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Model picker

    private var modelSelection: Binding<String> {
        Binding(
            get: { settings.customModel ? SettingsModel.customTag : settings.model },
            set: { v in
                if v == SettingsModel.customTag {
                    settings.customModel = true
                } else {
                    settings.customModel = false
                    settings.model = v
                }
            })
    }

    private var modelPicker: some View {
        let downloaded = settings.modelChoices.filter { settings.downloadedSizes[$0.id] != nil }
        let available = settings.modelChoices.filter {
            settings.downloadedSizes[$0.id] == nil && SplashModels.isSuggested($0.id)
        }
        let other = settings.modelChoices.filter {
            settings.downloadedSizes[$0.id] == nil && !SplashModels.isSuggested($0.id)
        }
        return Picker("Model", selection: modelSelection) {
            if !downloaded.isEmpty {
                Section("Downloaded") {
                    ForEach(downloaded) { m in
                        Text("\(m.id) — \(Fmt.bytes(Int(settings.downloadedSizes[m.id] ?? 0)))").tag(m.id)
                    }
                }
            }
            if !available.isEmpty {
                Section("Recommended") {
                    ForEach(available) { m in
                        if let gb = m.downloadGB {
                            Text("\(m.id) · \(gb) GB").tag(m.id)
                        } else {
                            Text(m.id).tag(m.id)
                        }
                    }
                }
            }
            if !other.isEmpty {
                Section("Other") {
                    ForEach(other) { m in
                        if let gb = m.downloadGB {
                            Text("\(m.id) · \(gb) GB").tag(m.id)
                        } else {
                            Text(m.id).tag(m.id)
                        }
                    }
                }
            }
            Divider()
            Text("Custom…").tag(SettingsModel.customTag)
        }
    }

    @ViewBuilder
    private var modelStatus: some View {
        switch settings.currentStatus {
        case .downloaded(let size):
            let text = String(localized: "Downloaded · \(Fmt.bytes(Int(size))) on disk")
            if let url = SplashModels.storageURL(for: settings.modelID) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                        Text(text)
                            .foregroundColor(.blue)
                            .underline()
                    }
                    .font(.system(size: 10))
                }
                .buttonStyle(.plain)
                .help("Open in Finder the folder where this model is stored (the Hugging Face cache).")
            } else {
                Label(text, systemImage: "checkmark.circle.fill")
                    .foregroundColor(.green)
                    .font(.system(size: 10))
            }
        case .notDownloaded:
            Label("Not downloaded · the first start downloads it", systemImage: "arrow.down.circle")
                .foregroundColor(.secondary)
                .font(.system(size: 10))
        case .checking:
            Label("Checking the model cache…", systemImage: "hourglass")
                .foregroundColor(.secondary)
                .font(.system(size: 10))
        }
    }

    @ViewBuilder
    private var harnessStatusLine: some View {
        switch harnesses.status {
        case .connected:
            Label("Connected to this splash server", systemImage: "checkmark.circle")
                .foregroundColor(.green)
                .font(.system(size: 11))
        case .elsewhere(let url):
            Label("Points at \(url)", systemImage: "arrow.turn.down.right")
                .foregroundColor(.orange)
                .font(.system(size: 11))
                .textSelection(.enabled)
        case .notInstalled:
            Label("Not installed", systemImage: "circle.dashed")
                .foregroundColor(.secondary)
                .font(.system(size: 11))
        case .notConfigured:
            Label("Not configured", systemImage: "circle.dashed")
                .foregroundColor(.secondary)
                .font(.system(size: 11))
        case .unreadable(let reason):
            Label("Config unreadable: \(reason)", systemImage: "exclamationmark.triangle")
                .foregroundColor(.orange)
                .font(.system(size: 11))
        }
    }
}

/// Root of the standard Settings scene. The form state is owned by the
/// app delegate (its `settingsModel` / `harnesses` accessors) so it
/// survives the window closing and other code can reach it; this view
/// just binds to it and routes actions back to the delegate.
struct SettingsSceneView: View {
    @ObservedObject private var settings: SettingsModel
    @ObservedObject private var harnesses: HarnessModel

    init() {
        let delegate = AppDelegate.shared
        let settings = delegate?.settingsModel ?? SettingsModel(config: SplashConfig.load().config)
        let harnesses = delegate?.harnesses ?? HarnessModel(connectionProvider: { nil })
        _settings = ObservedObject(wrappedValue: settings)
        _harnesses = ObservedObject(wrappedValue: harnesses)
    }

    var body: some View {
        SettingsView(
            settings: settings,
            harnesses: harnesses,
            onSave: { saved in
                AppDelegate.shared?.applySettings(saved) ?? false
            },
            onDismiss: {
                AppDelegate.shared?.dismissSettings()
            },
            onManageModels: {
                AppDelegate.shared?.openManageModels()
            }
        )
        .onAppear {
            // A harness (or a model) may have been installed or downloaded
            // since the window was last open; refresh both lists.
            harnesses.rescan()
            settings.rescan()
        }
    }
}
