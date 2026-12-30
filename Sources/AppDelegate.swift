import AppKit
import SwiftUI
import Combine
import UserNotifications
import ServiceManagement

/// Borderless, non-activating panel used for the metrics flyout.
final class MetricsPanel: NSPanel {
    /// Called on Esc; the app decides whether to close (not when pinned).
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

/// The status item's text and how its "●" is colored: yellow while splash is
/// starting, green once it runs — the same states and colors as the flyout's
/// status dot.
struct MenuBarStatus: Equatable {
    let title: String
    let startingUp: Bool
    init(_ title: String, startingUp: Bool = false) {
        self.title = title
        self.startingUp = startingUp
    }
}

/// What the status item should say, decided from the store's state, before
/// the display setting (Settings › App › "Menu bar shows") formats it.
enum MenuBarContent: Equatable {
    /// Downloading or loading a model; the fraction is the progress, nil
    /// while nothing measurable is reported yet.
    case starting(Double?)
    /// Processing the prompt, this far along.
    case prefill(Double)
    /// Generating, at this many tokens per second.
    case decoding(Double)
    /// A model is serving and nothing is in flight.
    case serving
    /// The server crashed.
    case crashed
    /// Stopped with nothing answering — no text.
    case none
}

/// One title-pipeline emission: the state content plus everything the
/// display setting needs to render it. A struct, not a plain tuple, so
/// the pipeline's removeDuplicates can deduplicate emissions.
struct MenuBarRenderInput: Equatable {
    let content: MenuBarContent
    let mode: MenuBarDisplayMode
    let model: String?
    let lastTokens: Int?
}

extension MenuBarStatus {
    /// The text for `content` under the user's display `mode`. `model` is
    /// the served model's id (nil = unknown), `lastTokens` the last finished
    /// request's output tokens (nil = none yet). The transient states —
    /// startup and prefill progress, the crash mark — read the same in every
    /// mode; the mode only swaps the steady metric. Icon only shows no text.
    static func render(_ content: MenuBarContent,
                       mode: MenuBarDisplayMode,
                       model: String?,
                       lastTokens: Int?) -> MenuBarStatus {
        switch content {
        case .starting(let fraction):
            guard mode != .iconOnly else { return MenuBarStatus("") }
            if let fraction {
                return MenuBarStatus(String(format: " ● %d%%", Int(fraction * 100)),
                                     startingUp: true)
            }
            return MenuBarStatus(" ●", startingUp: true)
        case .prefill(let fraction):
            guard mode != .iconOnly else { return MenuBarStatus("") }
            return MenuBarStatus(String(format: " ◐ %d%%", Int(fraction * 100)))
        case .decoding(let tps):
            switch mode {
            case .iconOnly: return MenuBarStatus("")
            case .speed: return MenuBarStatus(String(format: " %.1f t/s", tps))
            case .model: return MenuBarStatus(model.map { " ● \(shortModelName($0))" } ?? " ●")
            case .lastTokens:
                return MenuBarStatus(lastTokens.map { " ● \(Fmt.int($0)) tok" } ?? " ●")
            }
        case .serving:
            switch mode {
            case .iconOnly: return MenuBarStatus("")
            case .speed: return MenuBarStatus(" ●")
            case .model: return MenuBarStatus(model.map { " ● \(shortModelName($0))" } ?? " ●")
            case .lastTokens:
                return MenuBarStatus(lastTokens.map { " ● \(Fmt.int($0)) tok" } ?? " ●")
            }
        case .crashed:
            return mode == .iconOnly ? MenuBarStatus("") : MenuBarStatus(" ✕")
        case .none:
            return MenuBarStatus("")
        }
    }

    /// The menu bar's short form of a model id: the repo name without the
    /// Hugging Face org or the variant tag —
    /// "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M" becomes "Qwen3.8-27B".
    static func shortModelName(_ id: String) -> String {
        var name = id
        if let slash = name.lastIndex(of: "/") {
            name = String(name[name.index(after: slash)...])
        }
        if let colon = name.firstIndex(of: ":") {
            name = String(name[..<colon])
        }
        for suffix in ["-GGUF", "-gguf"] where name.hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        return name
    }
}

/// Coalesces a burst of events into a single delayed write — one write
/// after the last event of a burst — mirroring GaugeColorPanel's
/// color-pick coalescing. Used for the pinned flyout's drag: a drag posts
/// NSWindow.didMoveNotification continuously, and the config write must
/// not follow every pixel. A `flush` writes a pending burst now and
/// cancels the timer; between bursts it does nothing.
final class CoalescedWriter {
    /// How long after the last event to wait before writing.
    let delay: TimeInterval
    /// The write; runs once per burst, `delay` after its last event (or
    /// immediately on `flush`).
    private let write: () -> Void
    private var timer: Timer?
    /// A write is pending (events since the last write).
    private(set) var pending = false

    init(delay: TimeInterval, write: @escaping () -> Void) {
        self.delay = delay
        self.write = write
    }

    /// Records one event: the write lands `delay` after this one — each
    /// event reschedules the timer, so a burst writes once.
    func event() {
        pending = true
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            self?.flush()
        }
    }

    /// Writes now if anything is pending, cancelling the timer; a no-op
    /// between bursts.
    func flush() {
        timer?.invalidate()
        timer = nil
        guard pending else { return }
        pending = false
        write()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// SwiftUI's @NSApplicationDelegateAdaptor keeps this object out of
    /// NSApp.delegate (a private proxy stands in for it), so the scene's
    /// views reach the delegate through this reference instead.
    static weak var shared: AppDelegate?

    override init() {
        super.init()
        Self.shared = self
        // Load the saved settings before anything else (not in
        // applicationDidFinishLaunching): the Settings scene's view — and
        // with it the settings form — can be built while the scene installs
        // its menu, before that runs. A form built from the default config
        // would show defaults instead of the saved values, and a Save would
        // write the defaults back over the file.
        let loaded = SplashConfig.load()
        config = loaded.config
        // The server's API key: the Keychain, not the config file. Read
        // once here; every request the app makes carries it, and the
        // child it launches gets it as SPLASH_API_KEY at spawn.
        apiKey = APIKeyStore.load()
        // Keep the process layer's copy in sync from the start: with a
        // loaded (non-default) port, Stop/Restart of an adopted — never
        // started by this app — server would otherwise target the default.
        proc.updateConfig(loaded.config)
        configLoadWarning = loaded.warning
    }

    private var statusItem: NSStatusItem!
    /// The Settings › App display choice, fed to the title pipeline so a
    /// Save re-renders the menu bar without waiting for the next state change.
    private let menuBarMode = CurrentValueSubject<MenuBarDisplayMode, Never>(.speed)
    /// The flyout's state — not private (as `settingsModel` is not) so the
    /// update-check tests can assert what the seams write.
    let store = MetricsStore()

    private let proc = SplashProcess()
    /// The default stands in only until init loads the saved config.
    private var config = SplashConfig.default
    /// The splash server's API key (Settings › Server), from the
    /// Keychain: sent as a Bearer token on the app's requests, and
    /// handed to the app's own child as SPLASH_API_KEY. Nil = none.
    private var apiKey: String?
    /// Why the defaults are in use (the saved file couldn't be read);
    /// applicationDidFinishLaunching shows it.
    private var configLoadWarning: String?
    /// The version of the splash that would be launched (the PATH CLI's,
    /// else the Splash.app bundle's), resolved off the main thread: the
    /// Save comparison gates its two argument lists on it. A launch
    /// resolves it fresh (SplashProcess.start); this copy only feeds the
    /// comparison, so a stale value between refreshes delays a gated-flag
    /// restart at most — the next Start launches the flags the new version
    /// knows. Nil while the first resolution is in flight or splash isn't
    /// installed: the comparison then fails closed on both sides.
    private var launchVersion: String?
    /// Server launch cycles (one per `.starting` transition): a deferred
    /// gated-flag re-evaluation skips itself once a newer launch has
    /// started — the newer child already reads the saved config.
    private var serverLaunches = 0
    /// The pending gated-flag re-evaluation's token: a newer Save, a Stop,
    /// a Restart or a quit cancels it, so a deferred restart decision can
    /// never fire on state it didn't account for.
    private var gatedRecheckToken: UUID?
    private var cancellables = Set<AnyCancellable>()
    /// The menu bar mark's alpha: solid while a model serves, faint otherwise.
    private var menuBarServing = false

    private var panel: MetricsPanel?
    private var panelVisible = false
    /// Set before closing the panel so windowWillClose doesn't reopen it.
    private var deferPanelReopen = false
    /// Set when the window a flyout action opens replaced the flyout (the
    /// action dismissed it first): that window's close brings the flyout
    /// back. Windows opened without a flyout behind them — the app-menu
    /// Settings… item (⌘,), wired by SwiftUI itself, and the launch
    /// install prompt — never set it, so their close leaves the flyout
    /// closed.
    private var panelReplacedByWindow = false
    /// Coalesces the pinned flyout's drag — didMove fires on every move
    /// event — into one config write after the last move. closePanel
    /// flushes it (a close right after a drag still persists the
    /// position); applicationWillTerminate's persistPanelState covers a
    /// quit right after one. Lazy: the write closure captures self
    /// weakly, which a stored property can't do before super.init().
    private lazy var panelMoveWriter = CoalescedWriter(delay: 0.5) { [weak self] in
        self?.persistPanelState()
    }
    private var panelHosting: NSHostingView<MetricsView>?
    private var panelScrolls = false
    private var localMonitor: Any?
    private var globalMonitor: Any?

    // The settings form state lives here (not in the Settings scene's
    // view) so it survives the window closing and reopening, and other
    // app code can reach it (the cache rescan after Manage models
    // closes). Lazily created on first access — ⌘, reaches the scene
    // without going through openSettings().
    private var _settingsModel: SettingsModel?
    var settingsModel: SettingsModel {
        if let m = _settingsModel { return m }
        let m = SettingsModel(config: config)
        _settingsModel = m
        return m
    }
    private var _harnesses: HarnessModel?
    var harnesses: HarnessModel {
        if let m = _harnesses { return m }
        // Auto Connect needs what the server reports about itself — the
        // served model's name, its context window and what it accepts —
        // as the last /status said (a stopped server keeps its last one).
        let m = HarnessModel(connectionProvider: { [weak self] in
            guard let self,
                  let model = self.store.modelFromStatus, !model.isEmpty,
                  let context = self.store.maxContextTokens, context > 0
            else { return nil }
            return HarnessConnection(port: self.config.port,
                                      model: model,
                                      context: context,
                                      modalities: self.store.inputModalities,
                                      serverVersion: self.store.serverVersion,
                                      apiKey: self.apiKey)
        })
        _harnesses = m
        return m
    }
    private var modelManageWindow: NSWindow?
    /// The window's state object, kept so a title-bar close can stop a
    /// running download (the Close button is disabled while one runs, but
    /// the red button isn't).
    private var modelManageModel: ModelManageModel?
    private var installWindow: NSWindow?
    private var installModel: InstallModel?
    /// Each "update available" fact is logged once per launch, not on
    /// every check (the checks repeat on each server start).
    private var announcedSplashUpdate = false
    private var announcedAppUpdate = false
    private var pollTask: Task<Void, Never>?
    /// Bumped by Stop/Restart (and by a newer Start): a `startServer`
    /// probe still in flight must not spawn or adopt after the user has
    /// changed their mind.
    private var startGeneration = 0
    /// Bumped by Stop/Restart: a poll fetch begun before the stop must not
    /// apply its pre-stop answer over the stopped state.
    private var stopGeneration = 0
    /// Until this instant, poll answers are dropped: a stopped server
    /// keeps answering /status while it drains, and applying one would
    /// revive `endpointAlive` over the stop.
    private var pollSuppressUntil: Date?
    /// Scans for a splash started outside the app while none is connected.
    private var discoveryTask: Task<Void, Never>?
    /// Seconds between scans for an externally started splash.
    private static let discoveryInterval: TimeInterval = 5
    /// Ports whose server the app itself stopped, with the stop time: a
    /// splash being stopped drains for its stop grace, and while it drains
    /// its serve record still names a live pid — discovery must not
    /// re-adopt it (as "starting") while it dies. Cooled for
    /// `stopAdoptCooldown`; a per-process list, so a fresh launch adopts
    /// whatever runs on a port a previous session stopped.
    private var stoppedPorts: [(port: Int, at: Date)] = []
    private static let stopAdoptCooldown: TimeInterval = 120
    /// Set when the user presses Start or Restart: once the app's own
    /// server is up and the Splash app's UI can't see it (the flyover's
    /// notice condition), a banner says so at that moment too.
    private var informAfterStartRequested = false
    /// Seconds the flyover has shown the hidden-server notice in total
    /// (accumulates across openings): at 10 s the notice is considered
    /// read and retires until the next occurrence.
    private var noticeSeenSeconds: TimeInterval = 0
    private var noticeTick: Date = .now
    private let thermalSensor = ThermalSensor()
    private let systemMonitor = SystemMonitor()
    /// Set when the quit dialog chose to leave the app's own server
    /// running: it then survives the quit (reparented to launchd; the next
    /// start adopts it on the configured port).
    private var leaveServerRunningOnQuit = false
    /// Set before a programmatic terminate (the relaunch after an update or
    /// a language change) so the quit dialog is skipped.
    private var forceTerminate = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        // No settings file yet: this is the app's first launch.
        let firstLaunch = !FileManager.default.fileExists(atPath: SplashConfig.configURL.path)
        AppLog.shared.log(String(
            format: String(localized: "App started — Splash Menu Bar %@"),
            appVersion))
        store.gaugeColors = config.gaugeColors
        store.gaugesExpanded = config.gaugesExpanded
        store.graphExpanded = config.graphExpanded
        store.lastRequestExpanded = config.lastRequestExpanded
        store.loadExpanded = config.loadExpanded
        store.todayExpanded = config.todayExpanded
        store.serverExpanded = config.serverExpanded
        store.quickSettingsExpanded = config.quickSettingsExpanded
        if let warning = configLoadWarning {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Couldn't read saved settings")
            alert.informativeText = warning
            alert.addButton(withTitle: String(localized: "OK"))
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            // Splash's own mark, faint until a model serves (as the Splash app shows it).
            // Template: the system tints it for the menu bar's appearance.
            button.image = SplashMark.menuBarImage(serving: false)
            button.image?.accessibilityDescription = "Splash"
            button.imagePosition = .imageLeading
            button.action = #selector(togglePanel)
            button.target = self
        }

        // Readers and state callbacks arrive on the main thread.
        proc.onLine = { [weak self] line in
            self?.store.handle(line: line)
        }
        proc.onState = { [weak self] s in
            guard let self else { return }
            // A dead server is worth a notification — unless it is being
            // auto-restarted, where the flyout and menu bar already say so.
            if case .crashed(let info) = s, !self.proc.autoRestartScheduled {
                self.postCrashNotificationIfNeeded(info)
            }
            self.store.state = s
            self.logServerState(s)
            self.updateSplashUINotice()
        }

        // The saved display choice seeds the title pipeline; every Save
        // re-sends it (applySettings) so the menu bar re-renders right away.
        menuBarMode.send(config.menuBarDisplay)
        Publishers.CombineLatest(
            Publishers.CombineLatest(
                Publishers.CombineLatest4(
                    store.$state, store.$liveTokensPerSecond, store.$requests, store.$endpointAlive
                ),
                Publishers.CombineLatest4(
                    store.$startupFraction, store.$readyModel, store.$endpointReady, store.$prefillFraction
                )
            ),
            // The display setting plus the /status model id, so a changed
            // choice or model re-renders the menu bar without waiting for
            // the next state change.
            Publishers.CombineLatest(store.$modelFromStatus, menuBarMode)
        )
            .map { first, modelMode -> MenuBarRenderInput in
                let (activity, startup) = first
                let (state, live, requests, endpointAlive) = activity
                let (fraction, readyModel, endpointReady, prefill) = startup
                let (modelFromStatus, mode) = modelMode
                // Same as store.isStartingStatus, from the emitted (new)
                // values: @Published fires before the property is stored.
                let startingUp = state == .starting || (readyModel == nil && !endpointReady)
                // Speed only while decoding; idle shows the green dot rather
                // than the last request's (stale) speed.
                let tps = live
                // Prompt prefill in progress and nothing decoding: show how far
                // along the prompt is instead of a stale speed.
                let prefillFraction: Double? = (live == nil ? prefill : nil)
                let content: MenuBarContent
                switch state {
                case .running, .starting:
                    if startingUp {
                        // Downloading / loading: show how far along it is.
                        content = fraction.map { MenuBarContent.starting($0) } ?? .starting(nil)
                    } else if let prefillFraction {
                        content = .prefill(prefillFraction)
                    } else if let tps {
                        content = .decoding(tps)
                    } else {
                        // Serving and idle.
                        content = .serving
                    }
                case .stopped, .crashed:
                    // A server is answering /status even though it is not our
                    // child (started externally or left over): show its activity.
                    if endpointAlive {
                        if let prefillFraction {
                            content = .prefill(prefillFraction)
                        } else if let tps {
                            content = .decoding(tps)
                        } else {
                            // The flyout calls any running server green, ready or not.
                            content = .serving
                        }
                    } else if case .crashed = state {
                        content = .crashed
                    } else {
                        content = .none
                    }
                }
                let model = modelFromStatus ?? readyModel
                let lastTokens = requests.last { !$0.isStarted }?.output
                return MenuBarRenderInput(content: content, mode: mode,
                                          model: model, lastTokens: lastTokens)
            }
            .removeDuplicates()
            .sink { [weak self] input in
                let status = MenuBarStatus.render(input.content, mode: input.mode,
                                                  model: input.model, lastTokens: input.lastTokens)
                self?.setStatusTitle(status.title, startingUp: status.startingUp)
            }
            .store(in: &cancellables)

        // Menu bar mark: solid once a model is serving, faint otherwise.
        Publishers.CombineLatest(store.$endpointReady, store.$endpointAlive)
            .map { ready, alive in ready && alive }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] serving in
                guard let self else { return }
                self.menuBarServing = serving
                self.updateMenuBarImage()
            }
            .store(in: &cancellables)

        // Tooltip: what splash is doing, plus the version of the splash
        // server (when one is serving).
        Publishers.CombineLatest4(
            store.$startupTitle, store.$startupDetail, store.$state, store.$serverVersion
        )
            .receive(on: RunLoop.main)
            .sink { [weak self] title, detail, _, version in
                guard let self else { return }
                var base: [String]
                if self.store.isStartingUp, let title {
                    base = [title, detail].compactMap { $0 }
                } else {
                    base = ["Splash"]
                }
                if let version { base.append("splash \(version)") }
                self.statusItem?.button?.toolTip = base.joined(separator: "\n")
            }
            .store(in: &cancellables)

        // Keep an open flyout sized to its content (the startup card comes
        // and goes, the crash card appears).
        store.objectWillChange
            .debounce(for: .milliseconds(100), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.resizePanelToFit() }
            .store(in: &cancellables)

        // The flyout's collapsible sections: the user's show/hide choice
        // persists on every change (app-only, like the pin state — no
        // server restart). dropFirst skips the startup values copied in
        // above, which equal the config's.
        for section in [store.$gaugesExpanded, store.$graphExpanded,
                        store.$lastRequestExpanded,
                        store.$loadExpanded, store.$todayExpanded,
                        store.$serverExpanded, store.$quickSettingsExpanded] {
            section
                .dropFirst()
                .sink { [weak self] _ in self?.persistSectionState() }
                .store(in: &cancellables)
        }

        // A server start is a natural moment to look for a splash release
        // that appeared while the app was out — and the moment a deferred
        // gated-flag re-evaluation stops being able to act.
        store.$state
            .removeDuplicates()
            .filter { $0 == .starting }
            .sink { [weak self] _ in
                guard let self else { return }
                self.serverLaunches += 1
                self.checkSplashUpdate()
            }
            .store(in: &cancellables)

        startPolling()
        setupNotifications()
        watchNotificationTriggers()
        checkSplashUpdate()
        refreshLaunchVersion()
        checkAppUpdate()

        // Start splash only if the user asked for it in Settings (off by
        // default). First, though, look for a splash that's already running
        // — on any port — and connect to it; with none, start ours (if asked
        // to) or show the tip to pick a model. A missing CLI is offered first.
        if !SplashInstaller.isSplashInstalled {
            promptInstall(thenStart: config.startServerOnLaunch)
        } else {
            connectOrSetUp(openFlyout: firstLaunch, startIfNone: config.startServerOnLaunch)
        }
        // First launch asks whether to check for updates automatically;
        // the answer becomes the Settings → App default.
        promptUpdateCheckConsentIfNeeded(firstLaunch: firstLaunch)
        // Afterwards, keep checking for a splash started outside the app.
        startDiscovery()

        // A pinned flyout comes back pinned, where the user left it.
        if config.panelPinned {
            store.panelPinned = true
            DispatchQueue.main.async { [weak self] in self?.restorePinnedPanel() }
        }

        // Keep the system's login item in step with the saved preference
        // (it drifts if the user toggles it in System Settings).
        _ = syncLaunchAtLogin(config.launchAtLogin)

        // While pinned and dragged, remember where the flyout sits — the
        // write is coalesced (one save after the last move), not one per
        // move event.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, self.store.panelPinned,
                  let w = note.object as? NSWindow, w === self.panel else { return }
            self.panelMoveWriter.event()
        }

        // Route every window close through windowWillClose — the Settings
        // scene's window has no delegate to assign, so the NSWindowDelegate
        // method alone would never see it.
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.windowWillClose(note)
        }

        // Identify the Settings window when it becomes key, by identity —
        // every other window kind is excluded in isSettingsWindow.
        NotificationCenter.default.addObserver(
            forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let self, let w = note.object as? NSWindow,
                  w !== self.settingsWindowRef, self.isSettingsWindow(w) else { return }
            self.settingsWindowRef = w
        }

        // Debug hook: SPLASHMB_AUTOSHOW=panel|settings|both opens the flyout,
        // the settings window (or both) shortly after launch.
        if let mode = ProcessInfo.processInfo.environment["SPLASHMB_AUTOSHOW"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                guard let self else { return }
                if mode == "settings" { self.openSettings() } else { self.togglePanel() }
                if mode == "both" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                        self?.openSettings()
                    }
                }
            }
        }

        // Debug hook: SPLASHMB_COLOR_PANEL=<gauge id> opens that gauge's
        // color panel shortly after launch.
        if let id = ProcessInfo.processInfo.environment["SPLASHMB_COLOR_PANEL"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.openGaugeColorPanel(id: id)
            }
        }

        // Debug hook: SPLASHMB_COLOR_SIMULATE=<gauge id>:#RRGGBB plays back
        // one panel edit through the same path a user pick takes.
        if let spec = ProcessInfo.processInfo.environment["SPLASHMB_COLOR_SIMULATE"],
           let sep = spec.firstIndex(of: ":") {
            let id = String(spec[..<sep])
            let hex = String(spec[spec.index(after: sep)...])
            DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in
                guard let self, let color = Color(hex: hex) else { return }
                self.gaugeColorPanel.bind(id: id)
                self.gaugeColorPanel.handleColor(NSColor(color))
            }
        }
    }

    /// Every quit — the flyout's ⏻, ⌘Q from a focused window — asks here.
    /// While the app owns a running server, the dialog offers stopping it
    /// (the default) or leaving it running; a forced terminate (the relaunch
    /// after an update or a language change) skips the dialog.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !forceTerminate else { return .terminateNow }
        if proc.ownsRunningChild {
            switch confirmQuitWithRunningServer() {
            case .cancel:
                return .terminateCancel
            case .quit(let stopServer):
                leaveServerRunningOnQuit = !stopServer
                return .terminateNow
            }
        }
        // Only claim an external server keeps running when one is:
        // `isExternalServer` is the live-endpoint fact, not a default.
        let info = store.isExternalServer
            ? String(localized: "A splash server started outside the app keeps running.")
            : ""
        return confirm(String(localized: "Quit Splash Menu Bar?"), info: info,
                       button: String(localized: "Quit"))
            ? .terminateNow : .terminateCancel
    }

    private enum QuitWithServerChoice {
        case cancel
        case quit(stopServer: Bool)
    }

    /// The quit confirmation while the app's own server is running: stop it
    /// (the default) or leave it running (reparented to launchd; the next
    /// start adopts it on the configured port). Three buttons rather than a
    /// checkbox: on current macOS, NSAlert injects its own "Do not show
    /// this message again" checkbox into the accessory area, which swallows
    /// a user-supplied accessory checkbox.
    private func confirmQuitWithRunningServer() -> QuitWithServerChoice {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Quit Splash Menu Bar?")
        alert.informativeText = String(localized: "The splash server this app started is still running.")
        alert.addButton(withTitle: String(localized: "Quit, Stop Server"))
        alert.addButton(withTitle: String(localized: "Quit, Leave Server Running"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertSecondButtonReturn: return .quit(stopServer: false)
        case .alertThirdButtonReturn: return .cancel
        default: return .quit(stopServer: true)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        persistPanelState()
        // The app is going away: a deferred restart decision must not fire
        // as part of the quit.
        cancelGatedFlagRecheck()

        // Quitting the app stops our child and its engine (waiting briefly so
        // nothing is orphaned) but leaves an externally started server alone
        // — unless the quit dialog's checkbox left the app's own server
        // running.
        if !leaveServerRunningOnQuit {
            proc.stopChildBeforeQuit()
        }
    }

    /// Redraws the menu bar mark, fading it in once a model is serving.
    private func updateMenuBarImage() {
        guard let button = statusItem?.button else { return }
        let image = SplashMark.menuBarImage(serving: menuBarServing)
        image.accessibilityDescription = "Splash"
        button.image = image
    }

    /// Sets the status item text; a "●" is drawn yellow while starting and
    /// green when serving — the flyout's status dot colors.
    private func setStatusTitle(_ title: String, startingUp: Bool) {
        guard let button = statusItem?.button else { return }
        let font = NSFont.menuBarFont(ofSize: 0)
        let attributed = NSMutableAttributedString(string: title, attributes: [.font: font])
        let dotColor = startingUp ? NSColor.systemYellow : NSColor.systemGreen
        let ns = title as NSString
        var search = NSRange(location: 0, length: ns.length)
        while true {
            let r = ns.range(of: "●", options: [], range: search)
            if r.location == NSNotFound { break }
            attributed.addAttributes([
                .foregroundColor: dotColor,
                // The glyph sits high in the menu bar font; shrink and center it.
                .font: NSFont.menuBarFont(ofSize: font.pointSize * 0.75),
                .baselineOffset: font.pointSize * 0.08,
            ], range: r)
            search = NSRange(location: r.upperBound, length: ns.length - r.upperBound)
        }
        button.attributedTitle = attributed
    }

    // MARK: - Panel

    @objc private func togglePanel() {
        guard let button = statusItem.button, let win = button.window else { return }
        if panelVisible {
            dismissPanel()
        } else {
            showPanel(anchor: button, anchorWindow: win, keepingTopLeft: savedPinnedTopLeft())
        }
    }

    /// Where the flyout sits when it isn't pinned and moved: just below the
    /// menu bar, under the status item, clamped into the screen.
    private func anchoredOrigin(for size: NSSize, anchor: NSButton, anchorWindow: NSWindow) -> NSPoint {
        let visible = (anchorWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 360, height: 640)
        let anchorFrame = anchorWindow.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        var x = anchorFrame.midX - size.width / 2
        x = min(max(x, visible.minX + 6), max(visible.minX + 6, visible.maxX - size.width - 6))
        return NSPoint(x: x, y: visible.maxY - size.height)
    }

    /// `keepingTopLeft`: rebuild at this top-left corner (a pinned flyout the
    /// user moved) instead of under the status item.
    private func showPanel(anchor: NSButton, anchorWindow: NSWindow, keepingTopLeft: NSPoint? = nil) {
        // Never stack panels: a stray showPanel must not leave behind an
        // orphaned flyout the app can no longer close.
        if panel != nil { closePanel() }
        let visible = (anchorWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 360, height: 640)

        // Measure the unclipped content first.
        let handler: (MenuAction) -> Void = { [weak self] in self?.handleAction($0) }
        let colorPanelHandler: (String) -> Void = { [weak self] id in
            self?.openGaugeColorPanel(id: id)
        }
        let plain = NSHostingView(rootView: MetricsView(
            store: store, config: config, settings: settingsModel,
            onAction: handler,
            onOpenGaugeColorPanel: colorPanelHandler))
        let fitting = plain.fittingSize
        let maxH = visible.height - 8
        let hosting: NSHostingView<MetricsView>
        if fitting.height > maxH {
            hosting = NSHostingView(rootView: MetricsView(
                store: store, config: config, settings: settingsModel,
                maxHeight: maxH,
                onAction: handler, onOpenGaugeColorPanel: colorPanelHandler))
        } else {
            hosting = plain
        }
        let size = hosting.fittingSize

        // Place the card just below the menu bar, under the status item,
        // clamped into the screen — never off the top or the sides.
        var origin = anchoredOrigin(for: size, anchor: anchor, anchorWindow: anchorWindow)
        if let topLeft = keepingTopLeft {
            // A pinned panel keeps its saved corner, clamped into the visible
            // frame — a monitor may have gone away or changed size since.
            let minX = visible.minX + 6
            let maxX = visible.maxX - size.width - 6
            let x = min(max(topLeft.x, minX), max(minX, maxX))
            var y = topLeft.y - size.height
            y = min(y, visible.maxY - size.height)
            y = max(y, visible.minY + 6)
            origin = NSPoint(x: x, y: y)
        }
        let x = origin.x, y = origin.y

        let p = MetricsPanel(
            contentRect: NSRect(x: x, y: y, width: size.width, height: size.height),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = store.panelPinned ? .floating : .popUpMenu
        p.onCancel = { [weak self] in self?.dismissPanel() }
        // Draggable only while pinned (see WindowDragArea in the view).
        p.isMovable = store.panelPinned
        p.hidesOnDeactivate = false
        // The flyout never activates the app; let hover text (.help) show anyway.
        p.allowsToolTipsWhenApplicationIsInactive = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.contentView = hosting

        panel = p
        panelHosting = hosting
        panelScrolls = hosting !== plain
        p.orderFront(nil)
        p.makeKey()
        panelVisible = true
        installMonitors()
    }

    /// Grow or shrink the open flyout to its content, keeping its top edge
    /// under the menu bar. Switches both ways between the plain and scrolling
    /// layouts — a flyout that shrinks back under the cap must not stay
    /// stuck in the scrolling layout.
    private func resizePanelToFit() {
        guard panelVisible, let p = panel else { return }
        let maxH = ((p.screen ?? NSScreen.main)?.visibleFrame.height ?? 640) - 8
        let handler: (MenuAction) -> Void = { [weak self] in self?.handleAction($0) }
        let colorPanelHandler: (String) -> Void = { [weak self] id in
            self?.openGaugeColorPanel(id: id)
        }
        let plain = NSHostingView(rootView: MetricsView(
            store: store, config: config, settings: settingsModel,
            onAction: handler, onOpenGaugeColorPanel: colorPanelHandler))
        let plainSize = plain.fittingSize
        let shouldScroll = plainSize.height > maxH
        if panelScrolls == shouldScroll {
            if !panelScrolls && abs(plainSize.height - p.frame.height) > 0.5 {
                var frame = p.frame
                frame.origin.y = frame.maxY - plainSize.height
                frame.size.height = plainSize.height
                p.setFrame(frame, display: true)
            }
            return
        }
        // The layout mode changed: rebuild the panel in the new mode. A
        // pinned panel keeps its corner (clamped into the screen).
        guard let button = statusItem.button, let win = button.window else { return }
        let topLeft = store.panelPinned ? NSPoint(x: p.frame.minX, y: p.frame.maxY) : nil
        closePanel()
        showPanel(anchor: button, anchorWindow: win, keepingTopLeft: topLeft)
    }

    /// Closes the flyout for a user gesture (click outside, Esc, status item,
    /// a flyout button) unless it is pinned.
    private func dismissPanel() {
        guard !store.panelPinned else { return }
        closePanel()
    }

    private func closePanel() {
        // A drag's coalesced write may still be pending; write the current
        // position now, while the panel is still around to report it.
        panelMoveWriter.flush()
        removeMonitors()
        panel?.orderOut(nil)
        panel = nil
        panelHosting = nil
        panelVisible = false
    }

    // Dismiss on any click or key outside the panel; the status item button
    // is handled by its own action (toggles the panel).
    private func installMonitors() {
        removeMonitors()
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self else { return event }
            if let w = event.window, w == self.statusItem.button?.window { return event }
            if self.panelVisible, let w = event.window, w != self.panel {
                self.dismissPanel()
            }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, self.panelVisible else { return }
            if event.type == .leftMouseDown || event.type == .rightMouseDown {
                // A click in the menu bar strip is the status item toggle.
                let mouse = NSEvent.mouseLocation
                if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
                   mouse.y >= screen.frame.maxY - 40 {
                    return
                }
            }
            self.dismissPanel()
        }
    }

    private func removeMonitors() {
        if let m = localMonitor { NSEvent.removeMonitor(m) }
        if let m = globalMonitor { NSEvent.removeMonitor(m) }
        localMonitor = nil
        globalMonitor = nil
    }

    // MARK: - Notifications

    private static let startActionID = "splash.start"
    private static let crashCategoryID = "splash.crash"
    /// Tags the "Request finished" banner so a click can reopen the flyout
    /// (it carries no action button).
    private static let requestFinishedCategoryID = "splash.requestFinished"
    /// Tags the "new app version" banner so a click can reopen the flyout
    /// (it carries no action button).
    private static let appUpdateCategoryID = "splash.appUpdate"
    /// The app release version the update banner was last posted for: the
    /// banner goes out once per version, across launches.
    /// Internal for tests: the stale-result test asserts the key stays
    /// unwritten when the check is off.
    static let appUpdateNotifiedKey = "AppUpdateNotifiedVersion"

    /// Crash notifications carry a "Start splash" action; requesting
    /// authorization once at launch surfaces the system prompt.
    private func setupNotifications() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let start = UNNotificationAction(identifier: Self.startActionID,
                                         title: "Start splash", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.crashCategoryID,
                                   actions: [start], intentIdentifiers: []),
            UNNotificationCategory(identifier: Self.appUpdateCategoryID,
                                   actions: [], intentIdentifiers: []),
        ])
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Posts the crash notification unless a splash we didn't start is
    /// serving the port: then the child died with "address in use" behind a
    /// healthy external server and there is no outage to announce. The port
    /// is re-probed rather than trusting `store.endpointAlive`, which can
    /// still reflect our own child from the last poll.
    private func postCrashNotificationIfNeeded(_ info: CrashInfo) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch await StatusClient.probe(port: self.config.port, timeout: 1,
                                            apiKey: self.apiKey) {
            case .splash:
                return   // healthy external server: no outage to announce
            case .authRequired:
                // A splash holding the port behind an API key: a server is
                // up, so there is no outage to announce; the flyout's key
                // card explains a 401 until the right key is set.
                self.store.apiKeyMismatch = true
                return
            case .other:
                // A non-splash service holds the port: the flyout's "port in
                // use" card explains; "the server is stopped" would lie.
                self.store.portOccupiedByOther = true
                return
            case .nothing:
                break
            }
            self.postCrashNotification(info)
        }
    }

    private func postCrashNotification(_ info: CrashInfo) {
        guard config.notificationsEnabled(.crash) else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "splash exited")
        content.body = String(localized: "\(info.description) — the server is stopped.")
        content.sound = .default
        content.categoryIdentifier = Self.crashCategoryID
        let request = UNNotificationRequest(identifier: Self.crashCategoryID,
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// Posts a plain banner (no actions), like the crash one. The title is
    /// the identifier by default, so a repeated banner replaces its
    /// predecessor; a caller that wants each one kept passes an identifier.
    private func postNotification(title: String, body: String,
                                  identifier: String? = nil,
                                  category: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category ?? ""
        let request = UNNotificationRequest(identifier: identifier ?? title,
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    /// The flyout isn't always in view: these states post a banner.
    private func watchNotificationTriggers() {
        // The model finished downloading: splash announces a fetch during
        // startup and later reports Ready; only then is it worth a ping.
        store.$readyModel
            .dropFirst()
            .filter { $0 != nil }
            .sink { [weak self] model in
                guard let self else { return }
                guard self.store.modelDownloadedThisStartup else { return }
                self.store.modelDownloadedThisStartup = false
                guard self.config.notificationsEnabled(.modelReady) else { return }
                self.postNotification(title: String(localized: "Model ready"),
                                      body: String(localized: "\(model ?? String(localized: "the model")) finished downloading, is loaded and serving."))
            }
            .store(in: &cancellables)

        // Thermal state crossed into the hot states (nominal/fair stay quiet).
        store.$thermalState
            .removeDuplicates()
            .sink { [weak self] state in
                guard let self, let state,
                      self.config.notificationsEnabled(.thermal) else { return }
                switch state {
                case "serious":
                    self.postNotification(title: String(localized: "Thermal: serious"),
                                          body: String(localized: "The Mac is running hot (thermal state \"serious\"): the CPU and GPU are being throttled, so generation slows down."))
                case "critical":
                    self.postNotification(title: String(localized: "Thermal: critical"),
                                          body: String(localized: "The Mac is overheating (thermal state \"critical\"): heavy throttling until it cools down."))
                default:
                    break
                }
            }
            .store(in: &cancellables)

        // A request made no progress for a minute: likely a hang.
        store.$requestStuck
            .removeDuplicates()
            .sink { [weak self] stuck in
                guard let self, stuck,
                      self.config.notificationsEnabled(.requestStuck) else { return }
                self.postNotification(title: String(localized: "Request appears stuck"),
                                      body: String(localized: "A request has made no progress for 1 minute. Restart usually clears it."))
            }
            .store(in: &cancellables)

        // A request long enough to mean the user is away finished: the
        // Done line carries its output count and speed. App-launched
        // servers only (an adopted server has no log to parse). Each
        // banner is kept (a unique identifier) so back-to-back finishes
        // don't replace one another; clicking one reopens the flyout.
        store.requestFinished
            .filter(\.worthNotifying)
            .sink { [weak self] r in
                guard let self,
                      self.config.notificationsEnabled(.requestFinished) else { return }
                self.postNotification(
                    title: String(localized: "Request finished"),
                    body: String(localized: "\(Fmt.int(r.output)) tok · \(Fmt.double(r.tokensPerSecond, 0)) t/s"),
                    identifier: UUID().uuidString,
                    category: Self.requestFinishedCategoryID)
            }
            .store(in: &cancellables)

        // The weights were released from memory after idleness.
        store.$weightsReleased
            .removeDuplicates()
            .sink { [weak self] released in
                guard let self, released,
                      self.config.notificationsEnabled(.weightsReleased) else { return }
                self.postNotification(title: String(localized: "splash released the model"),
                                      body: String(localized: "After idleness, splash freed the model weights and the prefix cache's memory to give the RAM back. The next request restores the weights and reads back what the SSD cache kept."))
            }
            .store(in: &cancellables)
    }

    // MARK: - Pinned flyout

    /// The flyout's chevron (expanded) choices back onto the config and to
    /// disk (app-only; the running server is untouched). The show/hide
    /// choices live only in the config (Settings is the only writer); an
    /// open Settings window can't clobber them, because a Save replaces the
    /// carried chevron copy with the live store state.
    private func persistSectionState() {
        guard config.gaugesExpanded != store.gaugesExpanded ||
              config.graphExpanded != store.graphExpanded ||
              config.lastRequestExpanded != store.lastRequestExpanded ||
              config.loadExpanded != store.loadExpanded ||
              config.todayExpanded != store.todayExpanded ||
              config.serverExpanded != store.serverExpanded ||
              config.quickSettingsExpanded != store.quickSettingsExpanded else { return }
        config.gaugesExpanded = store.gaugesExpanded
        config.graphExpanded = store.graphExpanded
        config.lastRequestExpanded = store.lastRequestExpanded
        config.loadExpanded = store.loadExpanded
        config.todayExpanded = store.todayExpanded
        config.serverExpanded = store.serverExpanded
        config.quickSettingsExpanded = store.quickSettingsExpanded
        config.save()
    }

    /// Persists the flyout's pin state and, while pinned, its top-left
    /// corner (the frame's minX/maxY — AppKit's origin is bottom-left), so a
    /// restart drops the flyout back where it was.
    private func persistPanelState() {
        config.panelPinned = store.panelPinned
        if store.panelPinned, let p = panel {
            config.pinnedPanelTopLeft = SplashConfig.PanelTopLeft(
                x: Double(p.frame.minX), y: Double(p.frame.maxY))
        } else {
            config.pinnedPanelTopLeft = nil
        }
        config.save()
    }

    /// The pinned flyout's saved corner (top-left), when that corner is
    /// still on a screen (a monitor may have gone away) — nil when
    /// unpinned, so the flyout anchors under the status item.
    private func savedPinnedTopLeft() -> NSPoint? {
        var topLeft = config.pinnedPanelTopLeft.map { NSPoint(x: $0.x, y: $0.y) }
        if let tl = topLeft,
           !NSScreen.screens.contains(where: { $0.frame.contains(tl) }) {
            topLeft = nil
        }
        return topLeft
    }

    /// Re-opens a previously pinned flyout, at its saved corner.
    private func restorePinnedPanel() {
        guard let button = statusItem.button, let win = button.window,
              !panelVisible else { return }
        showPanel(anchor: button, anchorWindow: win, keepingTopLeft: savedPinnedTopLeft())
    }

    // MARK: - Gauge colors

    /// A gauge color pick from the color panel: flyout and in-memory config
    /// update live; the file write is coalesced by GaugeColorPanel.
    private func applyGaugeColor(id: String, color: Color) {
        let hex = color.hexString
        store.gaugeColors[id] = hex
        config.gaugeColors[id] = hex
    }

    /// The shared system color panel for gauge picks.
    private lazy var gaugeColorPanel = GaugeColorPanel(
        onLive: { [weak self] id, color in
            self?.applyGaugeColor(id: id, color: color)
        },
        onCommit: { [weak self] in
            _ = self?.config.save()
        })

    // MARK: - Benchmark image

    /// Takes the Share button's check mark down again; a new copy restarts it.
    private var benchmarkCopiedReset: Task<Void, Never>?

    /// Takes the benchmark result row down again; a new run restarts it.
    private var benchmarkNoticeReset: Task<Void, Never>?

    @MainActor
    private func benchmarkPNG() -> Data? {
        var png: Data?
        if let snapshot = BenchmarkSnapshot.make(store: store, config: config) {
            png = BenchmarkShare.png(snapshot)
        }
        if png == nil {
            AppLog.shared.log(String(localized: "Could not create the benchmark image"), level: .error)
        }
        return png
    }

    private func copyBenchmarkImage() {
        Task { @MainActor in
            guard let png = benchmarkPNG(), BenchmarkShare.copy(png) else { return }
            AppLog.shared.log(String(localized: "Copied the benchmark image"))
            store.benchmarkCopied = true
            benchmarkCopiedReset?.cancel()
            benchmarkCopiedReset = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                guard !Task.isCancelled else { return }
                self?.store.benchmarkCopied = false
            }
        }
    }

    private func saveBenchmarkImage() {
        Task { @MainActor in
            // Rendered before the save panel, so it shows the figures the
            // user chose to share, not those of whenever they press Save.
            guard let png = benchmarkPNG() else { return }
            let panel = NSSavePanel()
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = BenchmarkShare.fileName
            NSApp.activate(ignoringOtherApps: true)
            panel.begin { response in
                guard response == .OK, let url = panel.url else { return }
                do {
                    try png.write(to: url, options: .atomic)
                } catch {
                    AppLog.shared.log(String(
                        format: String(localized: "Export failed: %@"),
                        error.localizedDescription), level: .error)
                }
            }
        }
    }

    private func openBenchmarkImage() {
        Task { @MainActor in
            // Rendered before opening, so the viewer shows the figures
            // the user chose to share, not those of whenever the viewer
            // gets around to reading the file.
            guard let png = benchmarkPNG() else { return }
            // A fresh file per open: the viewer may still hold the
            // previous one, and rewriting a file open in it would prompt.
            let url = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("splash-benchmark-\(Int(Date().timeIntervalSince1970)).png")
            do {
                try png.write(to: url, options: .atomic)
            } catch {
                AppLog.shared.log(String(
                    format: String(localized: "Export failed: %@"),
                    error.localizedDescription), level: .error)
                return
            }
            guard NSWorkspace.shared.open(url) else {
                AppLog.shared.log(String(localized: "Could not open the benchmark image"),
                                  level: .error)
                return
            }
            AppLog.shared.log(String(localized: "Opened the benchmark image"))
        }
    }

    // MARK: - Benchmark run

    /// Runs the fixed three-request benchmark — a short decode, a cold
    /// prefill and a cached-prefix TTFT — repeatedly for `duration`
    /// seconds against the watched server, and keeps the aggregate
    /// figures for the share card. Refused beside a request in flight
    /// (the menu is disabled then; this guards the race): the run needs
    /// the server to itself for comparable figures.
    private func runBenchmark(duration: TimeInterval) {
        guard !store.benchmarkRunning, store.effectiveRunning,
              !store.hasActiveRequests else { return }
        store.benchmarkRunning = true
        store.benchmarkError = nil
        store.benchmarkNotice = nil
        let port = store.serverPort ?? config.port
        let key = apiKey
        // Stamp the run with what it measured: the card shows the
        // figures only while the served model still matches, so a
        // switch or restart cannot put one model's numbers under
        // another's name.
        let model = store.modelFromStatus ?? store.readyModel ?? config.model
        let version = store.serverVersion
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let result = try await BenchmarkRunner.run(port: port, apiKey: key,
                                                           model: model,
                                                           splashVersion: version,
                                                           duration: duration)
                self.store.benchmarkResult = result
                // The run's figures where the user can see them: a row
                // in the flyout for a few seconds, then the share card.
                let summary = String(
                    format: String(localized: "Benchmark — %@ tok/s decode, %@ tok/s prefill, %@ first token"),
                    Fmt.double(result.decodeTps),
                    Fmt.double(result.prefillTps, 0),
                    Fmt.ms(result.cachedTTFTSeconds * 1000))
                AppLog.shared.log(summary)
                self.store.benchmarkNotice = summary
                benchmarkNoticeReset?.cancel()
                benchmarkNoticeReset = Task { @MainActor [weak self] in
                    try? await Task.sleep(nanoseconds: 8_000_000_000)
                    guard !Task.isCancelled else { return }
                    self?.store.benchmarkNotice = nil
                }
            } catch {
                let message = self.benchmarkFailureText(error)
                self.store.benchmarkError = message
                if case BenchmarkFailure.refused(let status, _) = error, status == 401 {
                    self.store.apiKeyMismatch = true
                }
                // The row clears itself a few seconds later — but only
                // while it still shows this failure: a newer run's error
                // must not be cleared by an older run's timer.
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                    guard let self, self.store.benchmarkError == message else { return }
                    self.store.benchmarkError = nil
                }
            }
            self.store.benchmarkRunning = false
        }
    }

    /// Why the benchmark run failed, in the flyout's words.
    private func benchmarkFailureText(_ error: Error) -> String {
        switch error {
        case BenchmarkFailure.serverTooOld:
            return String(localized: "Benchmark failed: the server doesn't report the timings the run reads — update splash")
        case BenchmarkFailure.refused(_, let message):
            if let message {
                return String(format: String(localized: "Benchmark failed: %@"), message)
            }
            return String(localized: "Benchmark failed: the server refused the request")
        default:
            return String(localized: "Benchmark failed: the server didn't answer")
        }
    }

    private func openGaugeColorPanel(id: String) {
        gaugeColorPanel.open(for: id, current: store.currentGaugeColor(id: id))
    }

    // MARK: - Login item

    /// Registers or unregisters the app as a login item so the system's
    /// state matches `enabled`; the error if the change failed.
    private func syncLaunchAtLogin(_ enabled: Bool) -> Error? {
        let service = SMAppService.mainApp
        do {
            if enabled {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled {
                try service.unregister()
            }
            return nil
        } catch {
            return error
        }
    }

    // MARK: - Polling

    /// The adaptive poll loop's slow rate: while nothing is in flight and
    /// the flyout is closed, /status is only needed this often (saving
    /// battery wakeups); the UI refresh rate applies otherwise.
    static let idlePollInterval: TimeInterval = 10

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                // Re-read each pass so a new Settings value applies at once.
                let interval = self?.config.refreshInterval ?? 2
                // Adaptive refresh: the UI refresh rate while a request is
                // in flight (or stuck), the server is starting, or the
                // flyout is open; the idle rate otherwise. With the setting
                // off the rate is fixed.
                let fast = !(self?.config.adaptivePolling ?? true)
                    || self?.store.isBusy == true
                    || self?.store.requestStuck == true
                    || self?.store.state == .starting
                    || self?.panelVisible == true
                let wait = fast ? interval : Self.idlePollInterval
                guard let self, !Task.isCancelled else { return }
                self.store.chipTemperatureC = self.thermalSensor?.celsius()
                self.store.system = self.systemMonitor.sample()
                self.store.lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
                self.updateSplashUINotice()
                // Retire the flyover notice once its text has been on
                // screen for 10 s in total.
                let noticeNow = Date()
                if store.serverHiddenFromSplashUI, !store.serverHiddenFromSplashUISeen,
                   self.panelVisible {
                    noticeSeenSeconds += noticeNow.timeIntervalSince(noticeTick)
                    if noticeSeenSeconds >= 10 {
                        store.serverHiddenFromSplashUISeen = true
                    }
                }
                noticeTick = noticeNow
                // The configured port, or a splash found running elsewhere.
                let port = self.store.serverPort ?? self.config.port
                // Time out well before a minute so a stalled server can't
                // freeze the flyout; the next poll tries again. The timeout
                // scales with the wait, so an idle poll (10 s) is allowed a
                // longer grace than a fast one.
                let timeout = min(max(wait * 2, 2), 10)
                let stopGen = stopGeneration
                // A probe rather than a fetch: a 401 — the port holds a
                // splash that wants an API key the app doesn't have, or
                // has wrong — must raise the flyout's key card, not read
                // as an ordinary poll failure.
                let answer = await StatusClient.probe(port: port, timeout: timeout,
                                                      apiKey: apiKey)
                // A Stop/Restart since the probe began, or a stop still
                // draining, makes this answer stale: drop it instead of
                // applying (which sets `endpointAlive`) or counting a
                // failure against a server that is already gone.
                let fresh = stopGen == stopGeneration
                    && Date() >= (pollSuppressUntil ?? .distantPast)
                if fresh {
                    switch answer {
                    case .splash(let doc):
                        self.store.apply(status: doc, sampling: fast)
                        // An adopted server that was still starting has answered.
                        // state tracks our child only, so it settles back to
                        // stopped; "running" for it is the live endpoint.
                        if self.store.state == .starting {
                            self.store.state = .stopped
                        }
                        // Feed the flyout's TODAY section: daily stats derive
                        // from the lifetime counters, so this works for adopted
                        // external servers too (which have no log to parse).
                        // The port is part of the baseline's identity, so a
                        // switch to a different server re-baselines.
                        StatsStore.shared.updateBaselines(
                            completed: self.store.completedCount,
                            output: self.store.totalOutputTokens,
                            serverPort: port
                        )
                    case .authRequired:
                        // Alive but locked: a splash behind a key answers,
                        // it just isn't serving. Counting it a poll failure
                        // would drop the dot after two strikes and let the
                        // discovery loop re-adopt in a cycle — and a server
                        // still starting must settle out of "starting" here
                        // too, or it would claim a start forever.
                        self.store.apiKeyMismatch = true
                        self.store.endpointAlive = true
                        if self.store.state == .starting {
                            self.store.state = .stopped
                        }
                    case .other, .nothing:
                        // The port no longer holds the locked splash the
                        // key card describes (the server is gone, or another
                        // service took the port): the card stands down.
                        self.store.apiKeyMismatch = false
                        self.store.markPollFailed()
                    }
                }
                // Sleep after the pass, not before: the first fetch runs
                // the moment polling starts (an adoption just learned the
                // server is there), not a full interval later.
                try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            }
        }
    }

    // MARK: - Actions

    private func handleAction(_ action: MenuAction) {
        switch action {
        case .start:
            AppLog.shared.log(String(localized: "Start requested"))
            store.showSetupTip = false
            dismissPanel()
            informAfterStartRequested = true
            startServer(replacingPanel: true)
        case .stop:
            dismissPanel()
            stopServer()
        case .restart:
            dismissPanel()
            informAfterStartRequested = true
            restartServer()
        case .settings:
            dismissPanel()
            openSettings()
        case .requests:
            dismissPanel()
            openRequestLog()
        case .logs:
            dismissPanel()
            openLogs()
        case .switchModel(let id):
            dismissPanel()
            switchModel(to: id)
        case .setEnergyMode(let percent):
            // Live: the panel stays open so the row can show the new
            // share (and a refusal's alert) where the user picked it.
            applyEnergyMode(percent)
        case .releaseMemory:
            releaseMemoryNow()
        case .copyBenchmark:
            copyBenchmarkImage()
        case .saveBenchmark:
            dismissPanel()
            saveBenchmarkImage()
        case .openBenchmark:
            dismissPanel()
            openBenchmarkImage()
        case .runBenchmark(let seconds):
            // The panel stays open: the button shows the run's progress,
            // and the card takes the figures when it finishes.
            runBenchmark(duration: TimeInterval(seconds))
        case .setLoopAdapter(let choice):
            dismissPanel()
            applyLoopAdapter(choice)
        case .setThinkingBudget(let choice):
            dismissPanel()
            applyThinkingBudget(choice)
        case .update:
            dismissPanel()
            updateSplash()
        case .updateApp:
            dismissPanel()
            updateApp()
        case .dismissSetupTip:
            store.showSetupTip = false
        case .togglePin:
            store.panelPinned.toggle()
            persistPanelState()
            guard let p = panel else { return }
            // Pinned, it floats below alerts and dialogs instead of over them,
            // and can be dragged anywhere.
            p.level = store.panelPinned ? .floating : .popUpMenu
            p.isMovable = store.panelPinned
            if !store.panelPinned, let button = statusItem.button, let win = button.window {
                // Unpinned: snap back under the status item.
                let origin = anchoredOrigin(for: p.frame.size, anchor: button, anchorWindow: win)
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.2
                    p.animator().setFrame(NSRect(origin: origin, size: p.frame.size), display: true)
                }
            }
        case .quit:
            // The dialog lives in applicationShouldTerminate, so this and
            // ⌘Q get the same confirmation.
            dismissPanel()
            NSApp.terminate(nil)
        }
    }

    /// The flyout's Stop: the same confirmation and graceful stop.
    private func stopServer() {
        guard confirm("Stop the splash server?",
                      info: String(localized: "In-flight requests finish within the stop grace (Settings), then the model is unloaded."),
                      button: String(localized: "Stop")) else { return }
        AppLog.shared.log(String(localized: "Stop requested"))
        // Invalidate in-flight starts and polls, and drop poll answers
        // until the drain (the stop grace) has run out.
        startGeneration += 1
        stopGeneration += 1
        pollSuppressUntil = Date().addingTimeInterval(config.stopGraceSeconds)
        store.resetForRestart()
        if !proc.ownsRunningChild {
            // An adopted server has no termination handler to report its
            // exit: settle the state now, else it keeps saying running.
            store.state = .stopped
        }
        // A pending gated-flag re-evaluation must not restart what the
        // user just stopped.
        cancelGatedFlagRecheck()
        proc.stop()
        // Cooldown: while the stopped server drains, its serve record
        // still names a live pid; discovery must not re-adopt it.
        stoppedPorts.append((store.serverPort ?? config.port, Date()))
    }

    /// The flyout's Restart.
    private func restartServer() {
        guard confirm(String(localized: "Restart the splash server?"),
                      info: "Requests in progress are cancelled and the model is reloaded with the current settings.",
                      button: String(localized: "Restart")) else { return }
        AppLog.shared.log(String(localized: "Restart requested"))
        startGeneration += 1
        stopGeneration += 1
        pollSuppressUntil = nil
        store.resetForRestart()
        store.serverPort = nil   // ours restarts on the configured port
        // The restart brings the server up with the current config: a
        // pending gated-flag re-evaluation is superseded by it.
        cancelGatedFlagRecheck()
        proc.restart(with: config)
    }

    /// The App log channel's record of our child's state transitions. An
    /// adopted server has no process to report, so its state settles in
    /// the store directly and its lifecycle is logged at the adopt and
    /// stop sites instead.
    /// The Splash app's GUI tracks only the server it spawned itself, so
    /// one this app started is invisible there. While that's the case the
    /// flyout says so; the App log records the transition once.
    private func updateSplashUINotice() {
        // The divergence is a property of the install, not of the GUI
        // being open right now: a Splash app on this machine never shows
        // a server started here, whether it is running or not.
        let splashInstalled = SplashInstaller.appBundle() != nil
        let hidden = (store.state == .running || store.state == .starting)
            && proc.ownsRunningChild && splashInstalled
        let changed = hidden != store.serverHiddenFromSplashUI
        store.serverHiddenFromSplashUI = hidden
        if changed && hidden {
            AppLog.shared.log(String(localized:
                "The Splash app's UI won't show this server: it only reflects servers launched from its own window."))
            // A fresh occurrence: the seen clock starts over.
            noticeSeenSeconds = 0
            store.serverHiddenFromSplashUISeen = false
        }
        // A start the user asked for gets its banner the moment the
        // divergence is true — including a Restart, where the flyover
        // flag never flips.
        if hidden, informAfterStartRequested {
            informAfterStartRequested = false
            postNotification(
                title: String(localized: "Splash Server UI won't show this server"),
                body: String(localized: "The server was started by Splash Menu Bar. The Splash app's UI only reflects servers launched from its own window — start it there, or stop it here."))
        }
    }

    private func logServerState(_ s: SplashState) {
        let port = store.serverPort ?? config.port
        switch s {
        case .starting:
            AppLog.shared.log(String(
                format: String(localized: "Starting splash server on port %lld"), port))
        case .running:
            AppLog.shared.log(String(
                format: String(localized: "splash server ready on port %lld"), port))
        case .stopped:
            AppLog.shared.log(String(localized: "splash server stopped"))
        case .crashed(let info):
            AppLog.shared.log(String(
                format: String(localized: "splash server failed: %@"), info.description),
                level: .error)
        }
    }

    /// Asks the user to confirm a disruptive action; true if they agree.
    /// Message, info and button arrive already localized (call sites use
    /// String(localized:)) because LSK→String has no public conversion.
    private func confirm(_ message: String, info: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: String(localized: "Cancel"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - splash installation

    /// Starts `splash serve`, or asks the user to install `splash` first.
    /// `replacingPanel`: the flyout asked for this start and dismissed
    /// itself first — the install prompt's window then brings the flyout
    /// back on close (a start from a notification or from launch doesn't).
    /// When a splash already serving the configured port (started outside
    /// the app) answers the probe, it is adopted: spawning a child would
    /// just die with "address in use".
    private func startServer(replacingPanel: Bool = false) {
        guard SplashInstaller.isSplashInstalled else {
            promptInstall(replacingPanel: replacingPanel)
            return
        }
        // A Stop (or a newer Start) during the probe must cancel this
        // attempt: without the generation check, the awaits below would
        // resume and spawn a server the user just stopped.
        startGeneration += 1
        pollSuppressUntil = nil
        let generation = startGeneration
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch await StatusClient.probe(port: self.config.port, timeout: 1.5,
                                            apiKey: self.apiKey) {
            case .splash:
                guard generation == self.startGeneration else { return }
                self.adopt(port: self.config.port)   // external splash on our port
            case .authRequired:
                guard generation == self.startGeneration else { return }
                // A 401 is splash's key gate — but another service can
                // answer 401 too. Adopt only a port splash's serve record
                // (1.7.4+) says is a live splash; without one it is "port
                // in use" like any other non-splash answer.
                let port = self.config.port
                let recordPID: pid_t? = await Task.detached(priority: .utility) {
                    SplashProcess.serveRecordPID(port: port)
                }.value
                guard generation == self.startGeneration else { return }
                if recordPID != nil {
                    // It is splash, behind a key: attach; the poll's 401
                    // raises the key card until the right key is set.
                    self.store.apiKeyMismatch = true
                    self.adopt(port: self.config.port)
                } else {
                    self.store.portOccupiedByOther = true
                    self.store.state = .crashed(CrashInfo(
                        code: 0, bySignal: false, note: "port in use"))
                }
            case .other:
                guard generation == self.startGeneration else { return }
                // Something that isn't splash holds the port: spawning a
                // child would just die with "address in use" — say so.
                self.store.portOccupiedByOther = true
                self.store.state = .crashed(CrashInfo(
                    code: 0, bySignal: false, note: "port in use"))
            case .nothing:
                let port = self.config.port
                let recordPID: pid_t? = await Task.detached(priority: .utility) {
                    SplashProcess.serveRecordPID(port: port)
                }.value
                guard generation == self.startGeneration else { return }
                if recordPID != nil {
                    // A splash for our port is starting (or is a leftover of
                    // a killed app): a new child would die on the serve
                    // record, so adopt it and let the poll loop pick it up
                    // when it's ready.
                    self.adopt(port: port, starting: true)
                } else {
                    // Our own server, on the configured port.
                    self.store.serverPort = nil
                    self.proc.externalPort = nil
                    self.proc.start(self.config)
                }
            }
        }
    }

    // MARK: - Finding a running splash

    /// A splash server that's already running, if any: the configured port
    /// first, then any port a splash process listens on (each confirmed
    /// with a /status probe), then any port whose serve record names a
    /// live splash — still starting, not listening yet. `starting`: the
    /// port isn't listening yet, only splash 1.7.4+'s serve record knew
    /// of it.
    private func findRunningServer(excluding stopped: Set<Int> = []) async
        -> (port: Int, starting: Bool)? {
        let configured = config.port
        if !stopped.contains(configured) {
            switch await StatusClient.probe(port: configured, timeout: 1.5,
                                            apiKey: apiKey) {
            case .splash:
                return (configured, false)
            case .authRequired:
                // A locked splash on the configured port — confirmed by
                // its serve record before attaching, as in startServer;
                // without one it may be the non-splash the scan below
                // looks for, and the case falls through.
                let recordPID: pid_t? = await Task.detached(priority: .utility) {
                    SplashProcess.serveRecordPID(port: configured)
                }.value
                if recordPID != nil {
                    return (configured, false)
                }
            case .other:
                break   // a non-splash holds the port; the record can't own it
            case .nothing:
                // splash 1.7.4+ refuses a second serve for a port whose serve
                // record has a live pid — even while the model is still loading
                // and the port isn't listening yet. Treat such a starting
                // server as running so we adopt it instead of racing it with a
                // doomed child.
                let recordPID: pid_t? = await Task.detached(priority: .utility) {
                    SplashProcess.serveRecordPID(port: configured)
                }.value
                if recordPID != nil {
                    return (configured, true)
                }
            }
        }
        let candidates = await Task.detached(priority: .utility) {
            SplashProcess.discoverServerPorts()
        }.value
        for port in candidates
        where port != configured && !stopped.contains(port) {
            switch await StatusClient.probe(port: port, timeout: 1.5, apiKey: apiKey) {
            case .splash, .authRequired:
                // A running splash — locked ones included: attaching is
                // the app's job, and the key card explains a 401.
                return (port, false)
            case .other, .nothing:
                continue
            }
        }
        // A splash still starting on another port — the Splash app's
        // server, warming its model on its own port before it listens —
        // is invisible to the listening scan; its serve record knows of
        // it. Adopt that instead of racing it with a second server. A
        // port the app just stopped is excluded: its record still names a
        // live pid while the server drains, but it is dying, not warming.
        let records = await Task.detached(priority: .utility) {
            SplashProcess.liveServeRecords()
        }.value
        for record in records
        where record.port != configured && !candidates.contains(record.port)
            && !stopped.contains(record.port) {
            return (record.port, true)
        }
        return nil
    }

    /// Watch the splash on `port` (the poll loop, Stop and Restart follow it).
    /// `starting`: the record knew of it before its port listened (splash
    /// 1.7.4+), so the state shows starting until the first /status answers
    /// (the poll loop settles it back — state tracks our child only).
    private func adopt(port: Int, starting: Bool = false) {
        AppLog.shared.log(String(
            format: String(localized: "Adopted splash server on port %lld"), port))
        let external = port == config.port ? nil : port
        store.serverPort = external
        proc.externalPort = external
        store.showSetupTip = false
        store.portOccupiedByOther = false
        if starting, !store.endpointReady {
            store.state = .starting
        } else if !starting, case .crashed = store.state {
            store.state = .stopped
        }
        if !starting {
            // The probe that found it just answered: it is alive now,
            // before the first poll's numbers land.
            store.endpointAlive = true
        }
        startPolling()   // poll it now rather than after the interval
    }

    /// Connects to a running splash if there is one; otherwise starts ours
    /// (`startIfNone`) or shows the "pick a model, then Start" tip — opening
    /// the flyout so it's seen when `openFlyout` (first launch).
    private func connectOrSetUp(openFlyout: Bool, startIfNone: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let found = await self.findRunningServer() {
                self.adopt(port: found.port, starting: found.starting)
                return
            }
            if startIfNone {
                self.startServer()
                return
            }
            self.store.showSetupTip = true
            if openFlyout, !self.panelVisible,
               let button = self.statusItem.button, let win = button.window {
                self.showPanel(anchor: button, anchorWindow: win)
            }
        }
    }

    /// Every few seconds while no server is connected (and the app isn't
    /// running or starting its own), look for a splash started elsewhere —
    /// e.g. `splash serve` in a terminal — and connect to it.
    private func startDiscovery() {
        discoveryTask?.cancel()
        discoveryTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(Self.discoveryInterval * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                // Re-evaluate while an adopted "starting" server has no
                // child of ours behind it: its record may have gone dead
                // (settle below) — but never over our own starting child.
                guard !self.store.effectiveRunning
                    || (self.store.state == .starting && !self.proc.ownsRunningChild),
                      SplashInstaller.isSplashInstalled
                else { continue }
                if let found = await self.findRunningServer(excluding: self.cooledPorts()),
                   !self.store.effectiveRunning {   // nothing else connected meanwhile
                    self.adopt(port: found.port, starting: found.starting)
                } else if self.store.state == .starting, !self.proc.ownsRunningChild {
                    // Nothing serving that port anymore (it died mid-start,
                    // or the app just stopped it): settle out of "starting"
                    // so the flyout stops claiming a start that isn't.
                    self.store.state = .stopped
                }
            }
        }
    }

    /// Ports stopped within `stopAdoptCooldown`, pruning older entries.
    private func cooledPorts() -> Set<Int> {
        let cutoff = Date().addingTimeInterval(-Self.stopAdoptCooldown)
        stoppedPorts.removeAll { $0.at < cutoff }
        return Set(stoppedPorts.map(\.port))
    }

    /// `thenStart`: start the server once installed (the user pressed Start
    /// or start-on-launch is on); otherwise show the setup tip instead.
    /// `replacingPanel`: the flow came from the flyout, which dismissed
    /// itself first — the install window's close then brings it back.
    /// The DMG path is offered alongside (or instead of) the Homebrew one
    /// when it qualifies for this machine; the choices are laid out
    /// explicitly rather than by button-index arithmetic.
    private func promptInstall(thenStart: Bool = true, replacingPanel: Bool = false) {
        if let w = installWindow {
            // Focusing the open window: its close brings the flyout back
            // only if this flow came from it.
            panelReplacedByWindow = replacingPanel
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let brew = SplashInstaller.brewPath
        let dmg = SplashInstaller.dmgEligible

        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "splash is not installed")
        if brew != nil && dmg {
            alert.informativeText = String(
                format: String(localized: "Splash Menu Bar needs splash to run the server.\n\nInstall it yourself with:\n    %@\n\nor let Splash Menu Bar install it another way: download the Splash app (DMG)."),
                SplashInstaller.installCommand)
            alert.addButton(withTitle: String(localized: "Install with Homebrew"))
            alert.addButton(withTitle: String(localized: "Install from DMG"))
            alert.addButton(withTitle: String(localized: "Not Now"))
        } else if brew != nil {
            alert.informativeText = String(localized: """
            Splash Menu Bar needs the `splash` command-line tool to run the server.

            Install it yourself with:
                \(SplashInstaller.installCommand)

            or let Splash Menu Bar run that command for you now.
            """)
            alert.addButton(withTitle: String(localized: "Install with Homebrew"))
            alert.addButton(withTitle: String(localized: "Copy Command"))
            alert.addButton(withTitle: String(localized: "Not Now"))
        } else if dmg {
            alert.informativeText = String(localized: "Splash Menu Bar needs splash to run the server, and Homebrew wasn't found to install it.\n\nLet Splash Menu Bar download the Splash app (DMG) for you, or install Homebrew from https://brew.sh, then run:\n    brew install incoai/tap/splash")
            alert.addButton(withTitle: String(localized: "Install from DMG"))
            alert.addButton(withTitle: String(localized: "Copy Command"))
            alert.addButton(withTitle: String(localized: "Not Now"))
        } else {
            alert.informativeText = String(localized: """
            Splash Menu Bar needs the `splash` command-line tool to run the server, \
            and Homebrew wasn't found to install it.

            Install Homebrew from https://brew.sh, then run:
                \(SplashInstaller.installCommand)

            Afterwards, press Start in the menu bar flyout.
            """)
            alert.addButton(withTitle: String(localized: "Copy Command"))
            alert.addButton(withTitle: String(localized: "Not Now"))
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        if let brew, dmg {
            switch response {
            case .alertFirstButtonReturn: runInstall(brew: brew, thenStart: thenStart,
                                                     replacingPanel: replacingPanel)
            case .alertSecondButtonReturn: runSplashDmgInstall(thenStart: thenStart,
                                                               replacingPanel: replacingPanel)
            default: break   // "Not Now" / closed: stay stopped; Start re-checks.
            }
        } else if let brew {
            switch response {
            case .alertFirstButtonReturn: runInstall(brew: brew, thenStart: thenStart,
                                                     replacingPanel: replacingPanel)
            case .alertSecondButtonReturn: copyCommand(SplashInstaller.installCommand)
            default: break
            }
        } else if dmg {
            switch response {
            case .alertFirstButtonReturn: runSplashDmgInstall(thenStart: thenStart,
                                                              replacingPanel: replacingPanel)
            case .alertSecondButtonReturn: copyCommand(SplashInstaller.installCommand)
            default: break
            }
        } else if response == .alertFirstButtonReturn {
            copyCommand(SplashInstaller.installCommand)
        }
        // "Not Now" / after copying: stay stopped; Start in the flyout re-checks.
    }

    // MARK: - Install/update window runner

    /// The shared skeleton of the install/update window flows: focus the
    /// window if one is already open, else build it — `title` for the
    /// title bar, `job` for what the model runs, `start` for launching
    /// the work, `completion` for when the user dismisses the result
    /// (the work's outcome). `replacingPanel`: the flow came from the
    /// flyout, which it dismissed first — the window's close then brings
    /// the flyout back (windowWillClose).
    private func runInstallWindow(title: String,
                                  job: InstallModel.Job,
                                  replacingPanel: Bool,
                                  start: @escaping (InstallModel) -> Void,
                                  completion: @escaping (Bool) -> Void) {
        panelReplacedByWindow = replacingPanel
        if let w = installWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let model = InstallModel()
        model.job = job
        let view = InstallView(model: model, onFinish: completion)
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = title
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        installModel = model
        installWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        start(model)
    }

    private func runInstall(brew: String, thenStart: Bool, replacingPanel: Bool) {
        runInstallWindow(
            title: String(localized: "Splash Menu Bar — Install splash"),
            job: .installSplash,
            replacingPanel: replacingPanel,
            start: { model in model.start(brew: brew) },
            completion: { [weak self] installed in
                guard let self else { return }
                self.closeInstallWindow()
                if installed {
                    self.checkSplashUpdate()
                    self.refreshLaunchVersion()
                    self.connectOrSetUp(openFlyout: !thenStart, startIfNone: thenStart)
                }
            })
    }

    /// The DMG install path: download the Splash app from its release and
    /// install it into /Applications (or ~/Applications), then start or
    /// set up as the brew path does.
    private func runSplashDmgInstall(thenStart: Bool, replacingPanel: Bool) {
        runInstallWindow(
            title: String(localized: "Splash Menu Bar — Install splash"),
            job: .installSplashDmg,
            replacingPanel: replacingPanel,
            start: { model in
                model.startDmg(InstallModel.DmgWork(
                    fetch: { await SplashInstaller.fetchLatestRelease() },
                    assetNames: ["Splash-@V.dmg", "Splash.dmg"],
                    payloadApp: "Splash.app",
                    destination: SplashInstaller.appInstallDestination(),
                    bundleID: "ai.inco.splash",
                    releasePage: SplashInstaller.releasePage))
            },
            completion: { [weak self] installed in
                guard let self else { return }
                self.closeInstallWindow()
                if installed {
                    self.checkSplashUpdate()
                    self.refreshLaunchVersion()
                    self.connectOrSetUp(openFlyout: !thenStart, startIfNone: thenStart)
                }
            })
    }

    private func closeInstallWindow() {
        let w = installWindow
        installWindow = nil
        installModel = nil
        w?.close()
    }

    // MARK: - splash updates

    /// Resolves `launchVersion` off the main thread (the CLI's version is a
    /// `splash --version` subprocess): at launch and after every in-app
    /// install or update — the moments the launch version can change. The
    /// flyout reads the same answer from the store, so the quick settings
    /// that need a version still show while no server runs, even with the
    /// update check off.
    private func refreshLaunchVersion() {
        Task { @MainActor [weak self] in
            let version = await Task.detached(priority: .utility) {
                SplashInstaller.installedVersion()
            }.value
            self?.launchVersion = version
            self?.store.installedVersion = version
        }
    }

    /// Compares the installed splash with the newest release and stores the
    /// answer — plus the install source and the release's DMG asset — in
    /// the flyout state; a newer release shows the update card. Runs on the
    /// main actor but never blocks (the `--version` probe is detached).
    private func checkSplashUpdate() {
        guard config.checkForUpdates else {
            // Off: no network check, and whatever a previous check found is
            // cleared so the card goes away.
            store.latestVersion = nil
            store.latestDmgAsset = nil
            return
        }
        Task { @MainActor [weak self] in
            let installed = await Task.detached(priority: .utility) {
                SplashInstaller.installedVersion()
            }.value
            let release = await SplashInstaller.fetchLatestRelease()
            guard let self else { return }
            self.applySplashUpdateCheck(installed: installed, release: release)
        }
    }

    /// Applies what a splash check's fetches returned to the flyout state.
    /// Internal for tests (the fetches hit the network): the Settings save
    /// can turn the check off while they are in flight, so the application
    /// rechecks the setting first — a stale result must not write the cards
    /// back over the ones the save cleared.
    func applySplashUpdateCheck(installed: String?, release: GitHubRelease?) {
        guard config.checkForUpdates else { return }
        store.installedVersion = installed
        store.latestVersion = release?.version
        store.latestDmgAsset = release?.asset(named: ["Splash-@V.dmg", "Splash.dmg"])
        store.splashInstall = SplashInstaller.installSource()
        if store.updateAvailable, !announcedSplashUpdate {
            announcedSplashUpdate = true
            AppLog.shared.log(String(
                format: String(localized: "splash %@ is available (installed %@)"),
                release?.version ?? "?", installed ?? "?"))
        }
    }

    /// The flyout's "Update Splash": branch on where the installed splash
    /// comes from — the PATH CLI upgrades through Homebrew, the Splash.app
    /// (DMG) bundle is replaced by downloading the new one — then offer a
    /// restart so the server picks up the new version.
    private func updateSplash() {
        guard store.updateAvailable else { return }
        let latest = store.latestVersion ?? "?"
        let current = store.installedVersion ?? "?"
        // Branch on the install source before requiring brew: a DMG-only
        // user must not see "Homebrew not found".
        if store.splashInstall == .app {
            updateSplashDmg(latest: latest, current: current)
            return
        }
        guard confirm(String(localized: "Update splash to \(latest)?"),
                      info: String(localized: "You have splash \(current). This runs:\n    brew upgrade \(SplashInstaller.formula)\nA progress window shows what Homebrew is doing."),
                      button: String(localized: "Update")) else { return }
        guard let brew = SplashInstaller.brewPath else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Homebrew not found")
            alert.informativeText = String(localized: "The update needs Homebrew to run:\n    brew upgrade \(SplashInstaller.formula)")
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
            return
        }
        runUpgrade(brew: brew)
    }

    /// The DMG update path for a Splash.app install: confirm, make sure the
    /// GUI app isn't running (replacing it mid-run leaves the old process
    /// alive), then download and replace; the running server keeps the
    /// brew path's restart flow.
    private func updateSplashDmg(latest: String, current: String) {
        guard confirm(String(localized: "Update splash to \(latest)?"),
                      info: String(format: String(localized: "You have splash %@ installed through the Splash app (DMG). This downloads the new Splash app and replaces it.\nThe Splash app can also update itself: Splash ▸ Check for Updates…"), current),
                      button: String(localized: "Update")) else { return }
        guard let dmg = store.latestDmgAsset else {
            alertNoDmgAsset(SplashInstaller.releasePage)
            return
        }
        if let running = NSRunningApplication
            .runningApplications(withBundleIdentifier: "ai.inco.splash").first {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "The Splash app is running")
            alert.informativeText = String(localized: "Replaced while it's running, the old copy keeps running until it quits.\n\nQuit the Splash app first (or update it there: Splash ▸ Check for Updates…), then run the update again.")
            alert.addButton(withTitle: String(localized: "Quit the Splash app"))
            alert.addButton(withTitle: String(localized: "Cancel"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() != .alertFirstButtonReturn { return }
            running.terminate()
        }
        runSplashDmgUpdate(dmg: dmg)
    }

    private func runSplashDmgUpdate(dmg: DmgAsset) {
        // Set when the swap stops a server the app started from the bundle,
        // so the restart offer below shows even though it is now down.
        var stoppedChild = false
        runInstallWindow(
            title: String(localized: "Splash Menu Bar — Update splash"),
            job: .updateSplashDmg,
            // The flyout's Update action dismissed the flyout first.
            replacingPanel: true,
            start: { model in
                model.startDmg(InstallModel.DmgWork(
                    fetch: { await SplashInstaller.fetchLatestRelease() },
                    assetNames: ["Splash-@V.dmg", "Splash.dmg"],
                    payloadApp: "Splash.app",
                    destination: SplashInstaller.appBundle()?.deletingLastPathComponent()
                        ?? SplashInstaller.appInstallDestination(),
                    bundleID: "ai.inco.splash",
                    releasePage: SplashInstaller.releasePage,
                    beforeSwap: { [weak self] in
                        guard let self, self.proc.ownsRunningChild else { return }
                        // Stop the server before the bundle it reads from is
                        // replaced, and wait out the drain so the swap can't race
                        // a lazy resource read. The swap replaces the install
                        // the deferred re-evaluation would probe, and its own
                        // restart offer supersedes it.
                        self.cancelGatedFlagRecheck()
                        self.proc.stop()
                        for _ in 0..<100 where self.proc.ownsRunningChild {
                            try? await Task.sleep(nanoseconds: 100_000_000)
                        }
                        stoppedChild = true
                    }))
            },
            completion: { [weak self] updated in
                guard let self else { return }
                self.closeInstallWindow()
                if updated {
                    AppLog.shared.log(String(
                        format: String(localized: "splash updated to %@"),
                        self.store.latestVersion ?? "?"))
                }
                self.checkSplashUpdate()
                self.refreshLaunchVersion()
                guard updated else { return }
                // The running server (if any) still uses the old install until
                // it restarts; a stopped server picks the new version up on
                // Start. A server the swap stopped gets the offer too.
                guard stoppedChild || self.store.effectiveRunning,
                      self.confirm(String(localized: "Restart the splash server?"),
                                   info: String(localized: "splash was updated, but the running server still uses the old version until it restarts. Requests in progress are cancelled."),
                                   button: String(localized: "Restart")) else { return }
                AppLog.shared.log(String(localized: "Restart requested"))
                self.store.resetForRestart()
                self.store.serverPort = nil   // ours restarts on the configured port
                self.proc.restart(with: self.config)
            })
    }

    /// The fallback when the newest release carries no DMG the app can
    /// install: point the user at the release page.
    private func alertNoDmgAsset(_ releasePage: URL) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Update Splash")
        alert.informativeText = String(localized: "This release has no DMG that Splash Menu Bar can install. Download it from the release page:")
            + "\n" + releasePage.absoluteString
        alert.addButton(withTitle: String(localized: "Open Download"))
        alert.addButton(withTitle: String(localized: "OK"))
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(releasePage)
        }
    }

    private func runUpgrade(brew: String) {
        runInstallWindow(
            title: String(localized: "Splash Menu Bar — Update splash"),
            job: .upgradeSplash,
            // The flyout's Update action dismissed the flyout first.
            replacingPanel: true,
            start: { model in model.start(brew: brew) },
            completion: { [weak self] updated in
                guard let self else { return }
                self.closeInstallWindow()
                if updated {
                    AppLog.shared.log(String(
                        format: String(localized: "splash updated to %@"),
                        self.store.latestVersion ?? "?"))
                }
                self.checkSplashUpdate()
                self.refreshLaunchVersion()
                guard updated else { return }
                // The running server (if any) still uses the old binary until it
                // restarts; a stopped server picks the new version up on Start.
                guard self.store.effectiveRunning,
                      self.confirm(String(localized: "Restart the splash server?"),
                                   info: String(localized: "splash was updated, but the running server still uses the old version until it restarts. Requests in progress are cancelled."),
                                   button: String(localized: "Restart")) else { return }
                AppLog.shared.log(String(localized: "Restart requested"))
                self.store.resetForRestart()
                self.store.serverPort = nil   // ours restarts on the configured port
                self.proc.restart(with: self.config)
            })
    }

    // MARK: - App updates

    /// Compares the running app with the newest GitHub release and stores
    /// the answer in the flyout state; a newer release shows the app
    /// update card (and, once per version, posts a banner). Runs at launch;
    /// the periodic re-check below keeps it — and the splash release check
    /// — up to date while the app runs.
    private func checkAppUpdate() {
        checkAppUpdateOnce()
        guard config.checkForUpdates else { return }
        scheduleUpdateRechecks()
    }

    private func checkAppUpdateOnce() {
        guard config.checkForUpdates else {
            // Off (toggled while running, or the 4-hour recheck fired
            // after a turn-off): clear what the last check found.
            store.appLatestVersion = nil
            store.appLatestDmg = nil
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let release = await AppUpdater.fetchLatestRelease()
            let isBrew = await Task.detached(priority: .utility) {
                guard let brew = SplashInstaller.brewPath else { return false }
                return AppUpdater.isInstalledViaHomebrew(brew: brew)
            }.value
            self.applyAppUpdateCheck(release: release, isBrewInstalled: isBrew)
        }
    }

    /// Applies what an app check's fetches returned to the flyout state.
    /// Internal for tests (the fetches hit the network): the Settings save
    /// can turn the check off while they are in flight, so the application
    /// rechecks the setting first — a stale result must not write the cards
    /// back over the ones the save cleared, nor post the update banner.
    func applyAppUpdateCheck(release: GitHubRelease?, isBrewInstalled: Bool) {
        guard config.checkForUpdates else { return }
        store.appInstalledVersion = AppUpdater.currentVersion
        store.appLatestVersion = release?.version
        store.appLatestDmg = release?.asset(named: AppUpdater.dmgAssetNames)
        store.appInstallIsBrew = isBrewInstalled
        if store.appUpdateAvailable, !announcedAppUpdate {
            announcedAppUpdate = true
            AppLog.shared.log(String(
                format: String(localized: "Splash Menu Bar %@ is available (running %@)"),
                release?.version ?? "?", AppUpdater.currentVersion))
        }
        postAppUpdateNotificationIfNeeded()
    }

    /// A long-running menu bar app should not wait for the next launch to
    /// notice a release: re-check every 4 hours — the app's own release and
    /// the splash release, one loop for both. Each check clears its store
    /// values when the setting is off, and the off-toggle cancels the loop.
    static let updateRecheckIntervalSeconds: TimeInterval = 4 * 3600
    private var updateRecheckTask: Task<Void, Never>?
    private func scheduleUpdateRechecks() {
        updateRecheckTask?.cancel()
        updateRecheckTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(
                    nanoseconds: UInt64(Self.updateRecheckIntervalSeconds
                                            * 1_000_000_000))
                guard let self, !Task.isCancelled else { return }
                self.checkAppUpdateOnce()
                self.checkSplashUpdate()
            }
        }
    }

    /// Posts the "new app version" banner once per release version (the
    /// version is remembered across launches); clicking it reopens the
    /// flyout, which carries the update card.
    private func postAppUpdateNotificationIfNeeded() {
        guard store.appUpdateAvailable,
              let latest = store.appLatestVersion,
              config.notificationsEnabled(.appUpdate) else { return }
        let defaults = UserDefaults.standard
        guard defaults.string(forKey: Self.appUpdateNotifiedKey) != latest else { return }
        defaults.set(latest, forKey: Self.appUpdateNotifiedKey)
        postNotification(
            title: String(format: String(localized: "Splash Menu Bar %@ is available"), latest),
            body: String(format: String(localized: "You have %@. Open the flyout to update."),
                         store.appInstalledVersion ?? "?"),
            identifier: Self.appUpdateCategoryID,
            category: Self.appUpdateCategoryID)
    }

    // MARK: - Update-check consent

    /// First launch asks whether to check for updates automatically; the
    /// answer becomes the Settings → App default. "Not Now" (or closing the
    /// alert) keeps the default (on) and is remembered so the question is
    /// not repeated.
    private static let updateConsentPromptedKey = "UpdateCheckPrompted"

    private func promptUpdateCheckConsentIfNeeded(firstLaunch: Bool) {
        guard firstLaunch,
              !UserDefaults.standard.bool(forKey: Self.updateConsentPromptedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.updateConsentPromptedKey)
        let alert = NSAlert()
        alert.messageText = String(localized: "Check for updates automatically?")
        alert.informativeText = String(localized: "Splash Menu Bar looks for newer Splash Menu Bar and splash releases at launch and every 4 hours, and shows an update card when one is available. Nothing is installed without your confirmation. You can change this anytime in Settings → App.")
        alert.addButton(withTitle: String(localized: "Check automatically"))
        alert.addButton(withTitle: String(localized: "Don't check"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: setUpdateCheckEnabled(true)
        case .alertSecondButtonReturn: setUpdateCheckEnabled(false)
        default: break   // "Not Now" / closed: the default (on) stays.
        }
    }

    private func setUpdateCheckEnabled(_ enabled: Bool) {
        var c = config
        c.checkForUpdates = enabled
        if !c.save() {
            // The answer applies for this session either way; a config that
            // can't be written is logged rather than blocking the prompt.
            AppLog.shared.log(String(localized: "Couldn't save the update-check setting."))
        }
        config = c
        // The launch checks ran, and the recheck loop started, under the
        // pre-answer default (on): "Check automatically" has nothing to
        // add, while "Don't check" must stop the loop and clear the cards.
        if !enabled {
            store.latestVersion = nil
            store.latestDmgAsset = nil
            store.appLatestVersion = nil
            store.appLatestDmg = nil
            updateRecheckTask?.cancel()
        }
    }

    /// The flyout's "Update App": branch on the install source — a Homebrew
    /// cask upgrade, or (for a DMG install in /Applications) a download and
    /// in-place replacement — then relaunch the app onto the new version.
    private func updateApp() {
        guard store.appUpdateAvailable else { return }
        let latest = store.appLatestVersion ?? "?"
        let current = store.appInstalledVersion ?? "?"
        let known = store.appInstallIsBrew
        Task { @MainActor [weak self] in
            guard let self else { return }
            // The install source: the launch check's answer, else a fresh
            // one (`brew list` blocks, so it runs detached). A DMG-only
            // user must not see "Homebrew not found".
            let isBrew: Bool
            if let known {
                isBrew = known
            } else {
                isBrew = await Task.detached(priority: .utility) {
                    guard let brew = SplashInstaller.brewPath else { return false }
                    return AppUpdater.isInstalledViaHomebrew(brew: brew)
                }.value
            }
            guard isBrew, let brew = SplashInstaller.brewPath else {
                self.updateAppDmg(latest: latest, current: current)
                return
            }
            let commands = AppUpdater.updateCommands
                .map { "    brew " + $0.joined(separator: " ") }
                .joined(separator: "\n")
            guard self.confirm(String(localized: "Update Splash Menu Bar to \(latest)?"),
                               info: String(localized: "You have \(current). This runs:\n\(commands)\nA progress window shows what Homebrew is doing; the app relaunches afterwards."),
                               button: String(localized: "Update")) else { return }
            self.runAppUpdate(brew: brew)
        }
    }

    /// The DMG update path for the app itself: when the running bundle is
    /// the canonical /Applications one, download and replace it in place;
    /// a copy elsewhere (or translocated, or a release without a DMG
    /// asset) gets the download offer instead. A DMG whose checksum only
    /// the release's SHA256SUMS manifest vouches for goes through the
    /// in-place path too: the install flow resolves the manifest digest
    /// itself, so requiring a per-asset digest here would refuse such
    /// releases outright.
    private func updateAppDmg(latest: String, current: String) {
        let bundleURL = Bundle.main.bundleURL
        let apps = URL(fileURLWithPath: "/Applications").standardizedFileURL
        let inApps = bundleURL.standardizedFileURL.resolvingSymlinksInPath()
            .deletingLastPathComponent().path == apps.path
        if !inApps {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Update Splash Menu Bar")
            alert.informativeText = String(localized: "This copy of Splash Menu Bar isn't in /Applications, so it can't be replaced in place.\nDownload the new release and drag SplashMenuBar.app into /Applications:")
                + "\n" + (store.appLatestDmg?.url.absoluteString
                          ?? AppUpdater.releasePage.absoluteString)
            alert.addButton(withTitle: String(localized: "Open Download"))
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(store.appLatestDmg?.url ?? AppUpdater.releasePage)
            }
            return
        }
        guard let dmg = store.appLatestDmg else {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Update Splash Menu Bar")
            alert.informativeText = String(localized: "This release has no DMG that Splash Menu Bar can install. Download it from the release page:")
                + "\n" + AppUpdater.releasePage.absoluteString
            alert.addButton(withTitle: String(localized: "Open Download"))
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.open(AppUpdater.releasePage)
            }
            return
        }
        guard confirm(String(localized: "Update Splash Menu Bar to \(latest)?"),
                      info: String(format: String(localized: "You have %1$@. This downloads SplashMenuBar-%2$@.dmg from GitHub and replaces the copy in /Applications; the app relaunches afterwards."), current, latest),
                      button: String(localized: "Update")) else { return }
        runAppUpdateDmg(dmg: dmg)
    }

    private func runAppUpdateDmg(dmg: DmgAsset) {
        runInstallWindow(
            title: String(localized: "Splash Menu Bar — Update app"),
            job: .updateAppDmg,
            // The flyout's Update App action dismissed the flyout first.
            replacingPanel: true,
            start: { model in
                model.startDmg(InstallModel.DmgWork(
                    fetch: { await AppUpdater.fetchLatestRelease() },
                    assetNames: AppUpdater.dmgAssetNames,
                    payloadApp: "SplashMenuBar.app",
                    destination: Bundle.main.bundleURL.deletingLastPathComponent(),
                    bundleID: (Bundle.main.infoDictionary?["CFBundleIdentifier"] as? String)
                        ?? "com.danastott.splashmenubar",
                    releasePage: AppUpdater.releasePage))
            },
            completion: { [weak self] updated in
                guard let self else { return }
                self.closeInstallWindow()
                self.store.appLatestVersion = nil
                guard updated else { return }
                guard self.confirm(String(localized: "Restart Splash Menu Bar?"),
                                   info: String(localized: "The new version starts now; anything in progress in this one is lost."),
                                   button: String(localized: "Restart")) else { return }
                AppLog.shared.log(String(localized: "Relaunching Splash Menu Bar"))
                self.relaunchApp()
            })
    }

    private func runAppUpdate(brew: String) {
        runInstallWindow(
            title: String(localized: "Splash Menu Bar — Update app"),
            job: .updateApp,
            // The flyout's Update App action dismissed the flyout first.
            replacingPanel: true,
            start: { model in model.start(brew: brew) },
            completion: { [weak self] updated in
                guard let self else { return }
                self.closeInstallWindow()
                self.store.appLatestVersion = nil
                guard updated else { return }
                guard self.confirm(String(localized: "Restart Splash Menu Bar?"),
                                   info: String(localized: "The new version starts now; anything in progress in this one is lost."),
                                   button: String(localized: "Restart")) else { return }
                AppLog.shared.log(String(localized: "Relaunching Splash Menu Bar"))
                self.relaunchApp()
            })
    }

    /// Relaunches the app (the updater and the language picker). A running
    /// splash server survives: it reparents to launchd and the new instance
    /// picks it up on the configured port.
    func relaunch() {
        relaunchApp()
    }

    /// brew replaced the bundle in place, so launching the same path runs
    /// the new version; terminate this instance once it is up.
    private func relaunchApp() {
        let url = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    let alert = NSAlert()
                    alert.messageText = String(localized: "Couldn't relaunch Splash Menu Bar")
                    alert.informativeText = error.localizedDescription
                    alert.runModal()
                    return
                }
                // No quit dialog, and the server survives: the new instance
                // picks it up on the configured port.
                self.forceTerminate = true
                self.leaveServerRunningOnQuit = true
                NSApp.terminate(nil)
            }
        }
    }

    // MARK: - Settings window

    /// Opens the standard Settings scene's window. The app is an
    /// accessory, so it must re-activate or the window comes back behind
    /// the frontmost app's windows.
    private func openSettings() {
        // Only the flyout's Settings action (and the debug hook) reaches
        // here — the app-menu Settings… item (⌘,) is wired by SwiftUI
        // itself — so this window replaced the flyout: its close brings
        // it back.
        panelReplacedByWindow = true
        NSApp.activate(ignoringOtherApps: true)
        // The flyout — even pinned — yields to the window it opened; the
        // window's close brings it back (windowWillClose → reopenPanel).
        DispatchQueue.main.async { [weak self] in self?.closePanel() }
        // The Settings scene installs a "Settings…" item (⌘,) in the app
        // menu whose action is SwiftUI's internal menuAction: — perform
        // the item itself rather than guessing a selector.
        if let appMenu = NSApp.mainMenu?.item(at: 0)?.submenu,
           let item = appMenu.items.first(where: {
               $0.keyEquivalent == ","
               && $0.keyEquivalentModifierMask == .command
               && $0.action != nil
           }) {
            NSApp.sendAction(item.action!, to: item.target, from: item)
            return
        }
        // Older systems wire the item to a real selector instead.
        for sel in [Selector(("showSettingsWindow:")), Selector(("showPreferencesWindow:"))]
        where NSApp.sendAction(sel, to: nil, from: nil) { break }
    }

    /// The standard Settings scene's window, captured by identity when it
    /// becomes key. A search over `NSApp.windows` can't distinguish it from
    /// transient windows — the flyout's `.help` tooltips are `TUINSWindow`s
    /// and their close must never be mistaken for the Settings window
    /// (that mistake reopens a second, orphaned flyout).
    private var settingsWindowRef: NSWindow?

    /// Whether `w` is the Settings scene's window: the only non-panel,
    /// non-status-bar window that isn't one of the app's own windows (the
    /// tabbed title is the current tab's name, so the window can't be found
    /// by its title either).
    private func isSettingsWindow(_ w: NSWindow) -> Bool {
        !(w is NSPanel)
        && !w.className.contains("StatusBar")
        && w !== installWindow
        && w !== modelManageWindow
        && w !== requestLogWindow
        && w !== logsWindow
    }

    /// Closes the settings window (Save and Cancel both end here; the
    /// title bar's close button goes through windowWillClose directly).
    func dismissSettings() {
        (settingsWindowRef ?? NSApp.keyWindow)?.performClose(nil)
    }

    // MARK: - Serve-option comparison

    /// `serveArguments` with the cache-derived `--revision` value dropped
    /// but the flag itself kept. "Pin model version" appends
    /// `--revision <commit>` — the commit read live from the Hugging Face
    /// cache — so two lists built moments apart can differ in the value
    /// alone when the cache gained or lost a commit in between, a change
    /// no user made. Keeping the flag (dropping only its value) leaves
    /// the pin toggle — the flag's presence or absence — reading as the
    /// real user change it is.
    static func serveArgumentsIgnoringRevisionValue(_ args: [String]) -> [String] {
        var stripped = args
        if let i = stripped.firstIndex(of: "--revision"), i + 1 < stripped.count {
            stripped.remove(at: i + 1)
        }
        return stripped
    }

    /// Whether two `serveArguments` lists differ in anything the user can
    /// edit: the cache-derived `--revision` value is excluded (see
    /// serveArgumentsIgnoringRevisionValue), so saving a theme or
    /// menu-bar-only change doesn't restart the server just because the
    /// Hugging Face cache moved; toggling "Pin model version" still does.
    static func serveArgumentsChangedBeyondRevision(_ new: [String],
                                                    _ current: [String]) -> Bool {
        serveArgumentsIgnoringRevisionValue(new)
            != serveArgumentsIgnoringRevisionValue(current)
    }

    /// Whether two configs differ in a version-gated option (splash 1.8.1's,
    /// 1.8.2's `--shutdown-timeout 0`, splash 1.9.0's `--decode-gap`
    /// and a `--max-concurrent-requests` above 8, and splash 1.9.1's
    /// `--kv-format q4_gs32_zpf16`, `--expert-file-cache` and
    /// `--draft-model`) — the fields whose
    /// arguments depend on the launch version. A change confined to them
    /// is exactly what the unresolved-version comparison can't see.
    static func gatedOptionsDiffer(_ a: SplashConfig, _ b: SplashConfig) -> Bool {
        a.strictThinkingMode != b.strictThinkingMode
            || a.pleFileCacheMode != b.pleFileCacheMode
            || a.kvFormat != b.kvFormat
            || a.expertFileCache != b.expertFileCache
            || a.draftModel != b.draftModel
            || a.gpuShare != b.gpuShare
            || a.lora != b.lora
            || a.shutdownTimeout != b.shutdownTimeout
            || a.decodeGap != b.decodeGap
            || a.maxConcurrentRequests != b.maxConcurrentRequests
            || a.thinkingTokenBudget != b.thinkingTokenBudget
    }

    /// Re-evaluates a Save's restart decision once the launch version
    /// resolves. While the version was unknown, applySettings' comparison
    /// omitted the version-gated flags on both sides, so a change confined
    /// to them read as "no change" — and the running or pending child kept
    /// the old settings. The probe runs off the main thread (the main-
    /// thread subprocess ban holds); the deferred decision fires only if
    /// nothing superseded it: a newer Save (the config moved on), a Stop,
    /// a Restart or a quit (the token), a newer launch (the launch counter
    /// — the newer child already reads the saved config), or a server that
    /// is no longer running or pending.
    private func scheduleGatedFlagRecheck(from old: SplashConfig,
                                          to new: SplashConfig,
                                          launches: Int) {
        let token = UUID()
        gatedRecheckToken = token
        Task { @MainActor [weak self] in
            let version = await Task.detached(priority: .utility) {
                SplashInstaller.installedVersion()
            }.value
            guard let self else { return }
            // The probe's answer stands whatever the guards below decide.
            self.launchVersion = version
            guard self.gatedRecheckToken == token else { return }
            self.gatedRecheckToken = nil
            guard self.config == new, self.serverLaunches == launches,
                  self.proc.state == .running || self.proc.state == .starting
            else { return }
            guard Self.serveArgumentsChangedBeyondRevision(
                new.serveArguments(launchVersion: version),
                old.serveArguments(launchVersion: version)) else { return }
            self.store.resetForRestart()
            self.store.serverPort = nil   // ours restarts on the configured port
            self.proc.restart(with: new)
        }
    }

    /// Cancels a pending gated-flag re-evaluation: a Stop, a Restart or a
    /// quit supersedes it — the server is gone, or comes back with the
    /// current config on its own.
    private func cancelGatedFlagRecheck() {
        gatedRecheckToken = nil
    }

    /// What Save does: persist the new config and restart splash if any
    /// serve option changed. Returns whether the config was written (or
    /// needed no write): the caller persists session-only choices, like
    /// the UI language, only on success.
    @discardableResult
    func applySettings(_ saved: SplashConfig) -> Bool {
        var new = saved
        // The flyout's live pin state and position win over the
        // form's copy (the panel may have been moved while open),
        // and its gauge colors win over the form's (a right-click
        // pick may have happened while the form was open) — unless
        // "Reset to defaults" cleared them.
        new.panelPinned = config.panelPinned
        new.pinnedPanelTopLeft = config.pinnedPanelTopLeft
        if !settingsModel.resetToDefaultsApplied {
            new.gaugeColors = store.gaugeColors
            // The flyout's chevron state lives with the flyout (it may have
            // moved while the form was open), so the form's default is
            // replaced by the live one. A reset stands, returning the
            // sections to the defaults (all expanded).
            new.gaugesExpanded = store.gaugesExpanded
            new.graphExpanded = store.graphExpanded
            new.lastRequestExpanded = store.lastRequestExpanded
            new.loadExpanded = store.loadExpanded
            new.todayExpanded = store.todayExpanded
            new.serverExpanded = store.serverExpanded
            new.quickSettingsExpanded = store.quickSettingsExpanded
        }
        // Saving Settings is the step the setup tip asks for.
        store.showSetupTip = false
        // The API key lives in the Keychain, not the config file: store
        // it with the rest, before the form reloads (which reads it
        // back). A key change never restarts the running server — it
        // was started with the key that was set then — and the app
        // sends the current key on every request, which a server
        // without a key ignores. The app's own child picks a new key
        // up at its next start.
        let previousKey = apiKey
        let typedKey = settingsModel.apiKey
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let newKey = typedKey.isEmpty ? nil : typedKey
        if newKey != previousKey, !APIKeyStore.save(newKey) {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Couldn't save settings")
            alert.informativeText = String(localized: "The API key couldn't be stored in the Keychain; the app keeps using the key as it was. The other settings still saved.")
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        } else if newKey != previousKey {
            apiKey = newKey
        }
        // A key change restarts the app's own child: it was started with
        // the key that was set then, and the app now sends the new one —
        // without the restart every poll would 401. An adopted (external)
        // server is never restarted; its key card explains a mismatch.
        let keyChanged = apiKey != previousKey
        var writeSucceeded = true
        if new != config {
            // Only splash options restart the server; the refresh
            // interval is the app's own and applies on the next poll. The
            // comparison ignores the cache-derived --revision value
            // ("Pin model version" reads it live from the Hugging Face
            // cache): a cache that gained or lost a commit in the meantime
            // is not a user change and must not restart the server. Both
            // lists gate the splash 1.8.1 flags on the same resolved
            // launch version, so the comparison never reads one version's
            // knowledge of a flag as an edit.
            let serverChanged = (keyChanged && proc.ownsRunningChild)
                || Self.serveArgumentsChangedBeyondRevision(
                    new.serveArguments(launchVersion: launchVersion),
                    config.serveArguments(launchVersion: launchVersion))
            let themeChanged = new.theme != config.theme
            // The pre-Save config: the running or pending child serves with
            // its arguments, and the deferred re-evaluation below compares
            // against it once the launch version resolves.
            let previous = config
            config = new
            // The menu bar's display choice applies live: the title
            // pipeline re-renders on the subject's value.
            menuBarMode.send(new.menuBarDisplay)
            store.gaugeColors = new.gaugeColors
            // The flyout's collapsible sections take the form's choices live
            // (after the config assignment, so the persist sinks see them as
            // already saved).
            store.gaugesExpanded = new.gaugesExpanded
            store.graphExpanded = new.graphExpanded
            store.lastRequestExpanded = new.lastRequestExpanded
            store.loadExpanded = new.loadExpanded
            store.todayExpanded = new.todayExpanded
            store.serverExpanded = new.serverExpanded
            store.quickSettingsExpanded = new.quickSettingsExpanded
            settingsModel.reload(from: new)
            // Turning the update check off clears what it last found and
            // stops the 4-hour recheck; turning it on checks now and
            // resumes the recheck (the task was cancelled when it went
            // off, or never ran).
            if !new.checkForUpdates {
                store.latestVersion = nil
                store.latestDmgAsset = nil
                store.appLatestVersion = nil
                store.appLatestDmg = nil
                updateRecheckTask?.cancel()
            } else if !previous.checkForUpdates {
                checkAppUpdateOnce()
                checkSplashUpdate()
                scheduleUpdateRechecks()
            }
            let saved = new.save()
            if !saved {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = String(localized: "Couldn't save settings")
                alert.informativeText = String(localized: "The changes apply for this session, but the config file couldn't be written: \(new.saveError ?? "unknown error"). They'll be lost when the app quits.")
                alert.addButton(withTitle: String(localized: "OK"))
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            } else if new.launchAtLogin != previous.launchAtLogin,
                      let error = syncLaunchAtLogin(new.launchAtLogin) {
                // The preference is persisted, and the login item only
                // follows a successful save — so a failed save can't
                // leave the system out of step with the file. A failed
                // sync is retried at next launch (applicationDidFinishLaunching
                // re-syncs), so it only needs reporting, not a return.
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = new.launchAtLogin
                    ? String(localized: "Couldn't enable launch at login")
                    : String(localized: "Couldn't turn off launch at login")
                alert.informativeText = error.localizedDescription
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
            writeSucceeded = saved
            if serverChanged {
                store.resetForRestart()
                store.serverPort = nil   // ours restarts on the configured port
                proc.restart(with: new)
            } else {
                // App-side options only: the running server keeps running,
                // but the next start (an auto-restart included) reads them.
                proc.updateConfig(new)
                // Wake the poll loop now instead of after the old interval.
                startPolling()
                // The launch version was unresolved, so the comparison
                // above omitted the version-gated flags on both sides: a
                // change confined to them read as "no change", and the
                // running or pending child would keep the old settings
                // until the next start. Re-evaluate the decision once the
                // version resolves.
                if launchVersion == nil,
                   proc.state == .running || proc.state == .starting,
                   Self.gatedOptionsDiffer(previous, new) {
                    scheduleGatedFlagRecheck(from: previous, to: new,
                                              launches: serverLaunches)
                }
            }
            // The flyout holds a copy of the config; a pinned one stays
            // open, so rebuild it with the new settings in place.
            rebuildPanelIfVisible()
            // An open logs window reads its theme at build time; like the
            // flyout it takes a changed theme on Save.
            if themeChanged, let w = logsWindow {
                w.contentViewController = NSHostingController(rootView: logsRoot())
            }
        } else {
            settingsModel.reload(from: config)
        }
        dismissSettings()
        return writeSucceeded
    }

    /// The flyout's Model menu: persist the new `--model`, and when a
    /// server is up, confirm and restart it with the new model (the same
    /// restart the Restart button does, with the model swapped in). With
    /// no server up the switch only updates what the next Start uses.
    private func switchModel(to id: String) {
        guard id != config.model else { return }
        var new = config
        // The draft, LoRA and extra arguments belong to the model being
        // left: store them under it, then take the new model's saved
        // values (blank when it has none) — a Muse Glimmer draft no
        // longer rides along to a model it wasn't made for.
        new.setModelOverride(SplashConfig.ModelOverride(draftModel: new.draftModel,
                                                        lora: new.lora,
                                                        extraArgs: new.extraArgs),
                             for: config.model)
        new.model = id
        let override = new.modelOverrides[id]
        new.draftModel = override?.draftModel
        new.lora = override?.lora
        new.extraArgs = override?.extraArgs
        let running = store.effectiveRunning
        if running {
            guard confirm(String(localized: "Switch the splash model to \(id)?"),
                          info: String(localized: "The server restarts with it; requests in progress are cancelled."),
                          button: String(localized: "Switch")) else { return }
        }
        applyRestartConfig(new, logMessage: String(format: String(localized: "Model switched to %@"), id),
                           running: running)
    }

    /// The tail every flyout change that restarts the server shares: take
    /// the new config, persist it (a failed write is reported, not
    /// swallowed — the change holds for this session only), point the
    /// settings form at it, and — when a server was up before the change —
    /// restart it with the new settings. `running` is read by the caller
    /// before its confirmation dialog, so the restart follows the state
    /// the user agreed to, not whatever the poll landed on meanwhile.
    private func applyRestartConfig(_ updated: SplashConfig, logMessage: String?,
                                    running: Bool) {
        var new = updated
        config = new
        if let logMessage {
            AppLog.shared.log(logMessage)
        }
        if !new.save() {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = String(localized: "Couldn't save settings")
            alert.informativeText = String(localized: "The changes apply for this session, but the config file couldn't be written: \(new.saveError ?? "unknown error"). They'll be lost when the app quits.")
            alert.addButton(withTitle: String(localized: "OK"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        // The settings form is created once and kept for the next open;
        // it must show the new value when that happens.
        settingsModel.reload(from: config)
        if running {
            store.resetForRestart()
            store.serverPort = nil   // ours restarts on the configured port
            proc.restart(with: new)
        }
    }

    /// The flyout's Energy mode menu: ask the running server to take the
    /// new share live (`POST /v1/gpu-share`) — no restart — and persist it
    /// so the next start keeps it. A refused change leaves the config
    /// alone and says so; a server that isn't up has nothing to ask, so
    /// the pick only changes what the next Start uses.
    private func applyEnergyMode(_ percent: Int) {
        let running = store.effectiveRunning
        guard !MetricsView.energyModeIsCurrent(percent, serverShare: store.gpuSharePercent,
                                               configShare: config.gpuShare, running: running)
        else { return }
        let port = store.serverPort ?? config.port
        let new = MetricsView.configWithEnergyMode(config, percent: percent)
        guard running else {
            applyRestartConfig(new, logMessage: nil, running: false)
            return
        }
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await StatusClient.setGpuShare(port: port, percent: percent,
                                                        apiKey: self.apiKey)
            guard result != .error else {
                self.warnEnergyModeRefused()
                return
            }
            // Applied, or taken once the engine's current command finishes:
            // both are accepted. Persist the share so the next start keeps
            // it, and show it before the next poll.
            self.applyRestartConfig(new, logMessage: nil, running: false)
            self.store.gpuSharePercent = percent
        }
    }

    /// The flyout's Loop adapter menu: persist the new `--loop-adapter`
    /// and, when a server is up, confirm and restart it with it. Only
    /// Qwen4-35B-A3B takes one, so the row that offered it is only there
    /// for that model.
    private func applyLoopAdapter(_ choice: SettingsModel.LoopAdapterChoice) {
        guard choice != SettingsModel.LoopAdapterChoice.derive(config.loopAdapter ?? "") else { return }
        let new = MetricsView.configWithLoopAdapter(config, choice: choice)
        let running = store.effectiveRunning
        if running {
            let label = loopAdapterMenuLabel(choice)
            guard confirm(String(format: String(localized: "Set the Loop adapter to %@?"), label),
                          info: String(localized: "The server restarts with it; requests in progress are cancelled."),
                          button: String(localized: "Switch")) else { return }
        }
        applyRestartConfig(new, logMessage: String(format: String(localized: "Loop adapter set to %@"),
                                                   loopAdapterMenuLabel(choice)),
                           running: running)
    }

    /// The flyout's Thinking budget menu: persist the new
    /// `--thinking-token-budget` and, when a server is up, confirm and
    /// restart it with it.
    private func applyThinkingBudget(_ choice: SettingsModel.ThinkingBudgetChoice) {
        guard choice != SettingsModel.ThinkingBudgetChoice.derive(config.thinkingTokenBudget)
        else { return }
        let new = MetricsView.configWithThinkingBudget(config, choice: choice)
        let running = store.effectiveRunning
        if running {
            let label = thinkingBudgetMenuLabel(choice)
            guard confirm(String(format: String(localized: "Set the Thinking budget to %@?"), label),
                          info: String(localized: "The server restarts with it; requests in progress are cancelled."),
                          button: String(localized: "Switch")) else { return }
        }
        applyRestartConfig(new, logMessage: String(format: String(localized: "Thinking budget set to %@"),
                                                   thinkingBudgetMenuLabel(choice)),
                           running: running)
    }

    /// A Loop adapter choice's menu label, for the restart confirmation
    /// and the log line.
    private func loopAdapterMenuLabel(_ choice: SettingsModel.LoopAdapterChoice) -> String {
        switch choice {
        case .off: return String(localized: "Off (default)")
        case .two: return String(localized: "Two passes")
        case .three: return String(localized: "Three passes")
        case .custom: return String(localized: "Custom…")
        }
    }

    /// A Thinking budget choice's menu label, for the restart
    /// confirmation and the log line.
    private func thinkingBudgetMenuLabel(_ choice: SettingsModel.ThinkingBudgetChoice) -> String {
        switch choice {
        case .noCap: return String(localized: "No cap (default)")
        case .custom: return String(localized: "Custom…")
        default: return SettingsModel.ThinkingBudgetChoice.label(of: choice)
        }
    }

    /// The flyout's "Free memory now" button: ask the server to release
    /// the model weights (and the prefix cache, splash 1.7.5+) from
    /// memory now. The outcome shows inline in the row for a few seconds;
    /// nothing about the config changes.
    private func releaseMemoryNow() {
        guard !store.releaseMemoryInFlight else { return }
        store.releaseMemoryInFlight = true
        let port = store.serverPort ?? config.port
        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await StatusClient.releaseMemory(port: port,
                                                          apiKey: self.apiKey)
            self.store.releaseMemoryInFlight = false
            self.store.releaseOutcome = MetricsView.releaseOutcomeText(result)
            // The row clears its own line a few seconds later; the flyout
            // may well have closed by then.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.store.releaseOutcome = nil
            }
        }
    }

    /// A warning alert for an Energy mode change the server refused, in
    /// the same style as the save-failure one.
    private func warnEnergyModeRefused() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Energy mode")
        alert.informativeText = String(localized: "The server refused the new Energy mode.")
        alert.addButton(withTitle: String(localized: "OK"))
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    // MARK: - Manage models window

    func openManageModels() {
        deferPanelReopen = true
        if let w = modelManageWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            return
        }
        let model = ModelManageModel()
        model.rescan()
        let view = ModelManageView(model: model) { [weak self] in
            self?.closeModelManageWindow()
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = String(localized: "Splash Menu Bar — Manage models")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        modelManageWindow = w
        modelManageModel = model
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in self?.closePanel() }
        w.makeKeyAndOrderFront(nil)
    }

    private func closeModelManageWindow() {
        // The in-window Close button; close() posts willCloseNotification
        // synchronously, where the bookkeeping and the flyout decision
        // live (with the title-bar close).
        modelManageWindow?.close()
    }

    // MARK: - Recent requests window

    private var requestLogWindow: NSWindow?

    /// Opens the log of finished requests (from the server's log — an
    /// adopted, externally started server has no log, so its window is
    /// empty by design). Reopening focuses the existing window. Either way
    /// the flyout — even pinned — yields to the window; its close brings
    /// the flyout back (windowWillClose → reopenPanel).
    func openRequestLog() {
        if let w = requestLogWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { [weak self] in self?.closePanel() }
            return
        }
        let view = RequestLogView(store: store)
        let w = NSWindow(contentViewController: NSHostingController(rootView: view))
        w.title = String(localized: "Splash Menu Bar — Recent requests")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        requestLogWindow = w
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in self?.closePanel() }
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: - Logs window

    private var logsWindow: NSWindow?

    /// The window's root: the log channels plus the same theme the flyout
    /// applies. `applySettings` rebuilds it when the theme changes.
    private func logsRoot() -> some View {
        LogsDialogView(store: store)
            .preferredColorScheme(config.theme.colorScheme)
    }

    /// Opens the Logs window (the app's and the server's log channels).
    /// Reopening focuses the existing window. Closing the window is
    /// otherwise side-effect-free: polling and the server keep running.
    /// Either way the flyout — even pinned — yields to the window; its
    /// close brings the flyout back (windowWillClose → reopenPanel).
    func openLogs() {
        if let w = logsWindow {
            NSApp.activate(ignoringOtherApps: true)
            w.makeKeyAndOrderFront(nil)
            DispatchQueue.main.async { [weak self] in self?.closePanel() }
            return
        }
        let w = NSWindow(contentViewController: NSHostingController(rootView: logsRoot()))
        w.title = String(localized: "Splash Menu Bar — Logs")
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.center()
        logsWindow = w
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async { [weak self] in self?.closePanel() }
        w.makeKeyAndOrderFront(nil)
    }

    /// Rebuilds an open flyout (e.g. after Settings changed), keeping a
    /// pinned flyout where the user put it.
    private func rebuildPanelIfVisible() {
        guard panelVisible, let p = panel,
              let button = statusItem.button, let win = button.window else { return }
        let topLeft = store.panelPinned ? NSPoint(x: p.frame.minX, y: p.frame.maxY) : nil
        closePanel()
        showPanel(anchor: button, anchorWindow: win, keepingTopLeft: topLeft)
    }

    private func reopenPanel() {
        guard let button = statusItem.button, let win = button.window, !panelVisible else { return }
        showPanel(anchor: button, anchorWindow: win, keepingTopLeft: savedPinnedTopLeft())
    }
}

extension AppDelegate {
    /// Every window close funnels here through the
    /// `NSWindow.willCloseNotification` observer installed in
    /// applicationDidFinishLaunching (the Settings scene's window has no
    /// delegate to assign). Each app window is matched by identity, and
    /// the flyout is only reopened for a window whose flow replaced it
    /// (`panelReplacedByWindow` — the flyout's own actions dismiss it
    /// first): windows opened without a flyout behind them (the app-menu
    /// Settings… item, the launch install prompt), unrelated windows, and
    /// third-party windows that reach this app (TUINSWindow from Arc in
    /// practice) never trigger a reopen.
    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NSWindow, NSApp.windows.contains(w) else { return }
        if w === installWindow {
            // Closed via the title bar: stop a running install.
            installModel?.cancel()
            installWindow = nil
            installModel = nil
            // Back to the flyout only when the flow that opened this
            // window came from it (the flyout dismissed itself first);
            // the launch install prompt — no flyout ever shown — leaves
            // it closed.
            if panelReplacedByWindow { reopenPanel() }
            panelReplacedByWindow = false
            return
        }
        if w === modelManageWindow {
            // Decide the flyout's fate before clearing the reference.
            let settingsOpen = settingsWindowRef != nil
            // Stop a running download so it isn't orphaned (the Close
            // button is disabled while one runs, but a title-bar close
            // isn't).
            modelManageModel?.cancelDownload()
            modelManageWindow = nil
            modelManageModel = nil
            // The cache may have changed; refresh the picker's list.
            settingsModel.rescan()
            deferPanelReopen = false
            // Manage was opened from Settings; only restore the flyout
            // once Settings is gone too, never over a still-open one.
            if !settingsOpen { reopenPanel() }
            return
        }
        if w === requestLogWindow {
            requestLogWindow = nil
            // It replaced the flyout (opened from it); back to the flyout.
            reopenPanel()
            return
        }
        if w === logsWindow {
            logsWindow = nil
            // It replaced the flyout (opened from it); back to the flyout.
            reopenPanel()
            return
        }
        // The standard Settings scene's window (tabbed — its title is the
        // current tab's name, not "<App> Settings"): close it and the
        // flyout it replaced. Match by the identity captured in
        // didBecomeKey — a window search can't tell Settings apart from
        // transient windows (the flyout's tooltip TUINSWindows in
        // practice), and those must never reopen the flyout.
        if w === settingsWindowRef {
            settingsWindowRef = nil
            settingsModel.reload(from: config)
            // The flyout comes back only for the window the flyout's
            // Settings action opened (openSettings set the flag); ⌘,
            // opens this window without ever touching the flyout.
            if !deferPanelReopen, panelReplacedByWindow { reopenPanel() }
            panelReplacedByWindow = false
            return
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    /// An accessory app never "activates"; present the banner and sound
    /// anyway so a crash is seen even with the flyout closed.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler:
                                @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler:
                                @escaping () -> Void) {
        defer { completionHandler() }
        if response.actionIdentifier == Self.startActionID {
            startServer()
            return
        }
        // A plain click on "Request finished" or "new app version": bring
        // the flyout back, since the point of the banner is to call the
        // user back to the app.
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let category = response.notification.request.content.categoryIdentifier
        guard category == Self.requestFinishedCategoryID
                || category == Self.appUpdateCategoryID else { return }
        DispatchQueue.main.async { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            self?.reopenPanel()
        }
    }
}
