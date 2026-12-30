import XCTest
@testable import SplashMenuBar

/// The app-side config fields (persistence round-trip and legacy files),
/// the download flag that gates the "model ready" notification, the
/// Hugging Face cache lookup the Finder links use, and SettingsModel's
/// "reset to defaults".
final class SplashConfigTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // The API key lives in the Keychain in production; these tests
        // build forms that read an empty in-memory one, never the
        // real store.
        APIKeyStore.override = .some(nil)
    }

    override func tearDown() {
        APIKeyStore.override = nil
        super.tearDown()
    }

    func testNewAppFieldsRoundTrip() throws {
        var c = SplashConfig.default
        c.launchAtLogin = true
        c.startServerOnLaunch = true
        c.pinModelVersion = true
        c.weights = "auto"
        c.shutdownTimeout = 10
        c.cacheHistorySpacing = "4K"
        c.loopAdapter = "owner/repo:mlx/default_t3"
        c.lora = "/tmp/lora"
        c.strictThinkingMode = .on
        c.pleFileCacheMode = .auto
        c.gpuShare = 75
        c.panelPinned = true
        c.pinnedPanelTopLeft = SplashConfig.PanelTopLeft(x: 123.5, y: 640.0)
        c.gaugesExpanded = false
        c.graphExpanded = false
        c.loadExpanded = false
        c.todayExpanded = false
        c.serverExpanded = false
        c.quickSettingsExpanded = false
        c.gaugesShown = false
        c.graphShown = false
        c.loadShown = false
        c.todayShown = false
        c.serverShown = false
        c.quickSettingsShown = false
        c.adaptivePolling = false
        c.menuBarDisplay = .lastTokens
        // Toggle away from the default so a field missing from the encoded
        // JSON would be caught (the decoder's default would restore it).
        c.notifications[NotificationKind.requestFinished.rawValue] = true
        let data = try JSONEncoder().encode(c)
        let d = try JSONDecoder().decode(SplashConfig.self, from: data)
        XCTAssertEqual(d, c)
    }

    /// A file from before the setting existed gets adaptive polling on
    /// (the default); the user can turn it off in Settings.
    func testAdaptivePollingDefaultsOnForOldFiles() throws {
        let legacy = """
        {"model": "owner/repo:V", "port": 9000, "refreshInterval": 0.5}
        """
        let c = try JSONDecoder().decode(SplashConfig.self, from: Data(legacy.utf8))
        XCTAssertTrue(c.adaptivePolling)
    }

    /// A file from before the setting existed — or a hand-edited one with
    /// a value the app doesn't know — shows the live speed (the default).
    func testMenuBarDisplayDefaultsForOldFiles() throws {
        let legacy = """
        {"model": "owner/repo:V", "port": 9000}
        """
        let c = try JSONDecoder().decode(SplashConfig.self, from: Data(legacy.utf8))
        XCTAssertEqual(c.menuBarDisplay, .speed)
        let garbage = """
        {"model": "owner/repo:V", "port": 9000, "menuBarDisplay": "warp-speed"}
        """
        let d = try JSONDecoder().decode(SplashConfig.self, from: Data(garbage.utf8))
        XCTAssertEqual(d.menuBarDisplay, .speed)
    }

    /// A pre-1.0.15 file's single "request finished" toggle is ignored
    /// (not migrated): the per-kind defaults apply, request-finished off,
    /// so an upgrade doesn't keep a banner the user had turned on.
    func testLegacyNotifyRequestFinishIgnored() throws {
        let legacy = """
        {
          "model": "owner/repo:V",
          "port": 9000,
          "notifyRequestFinish": true
        }
        """
        let c = try JSONDecoder().decode(SplashConfig.self, from: Data(legacy.utf8))
        XCTAssertFalse(c.notificationsEnabled(.requestFinished))
        for kind in NotificationKind.allCases where kind != .requestFinished {
            XCTAssertTrue(c.notificationsEnabled(kind), "\(kind)")
        }

        // An explicit `notifications` map still wins.
        let stored = """
        {"model":"m","port":1,
         "notifications":{"requestFinished":true,"crash":false}}
        """
        let c2 = try JSONDecoder().decode(SplashConfig.self, from: Data(stored.utf8))
        XCTAssertTrue(c2.notificationsEnabled(.requestFinished))
        XCTAssertFalse(c2.notificationsEnabled(.crash))
        XCTAssertTrue(c2.notificationsEnabled(.modelReady))
    }

    /// A config file written before these fields existed must still load,
    /// with the new fields at their defaults.
    func testLegacyConfigFileStillDecodes() throws {
        let legacy = """
        {
          "model": "owner/repo:V",
          "port": 9000,
          "refreshInterval": 1
        }
        """
        let c = try JSONDecoder().decode(SplashConfig.self, from: Data(legacy.utf8))
        XCTAssertEqual(c.model, "owner/repo:V")
        XCTAssertEqual(c.port, 9000)
        XCTAssertEqual(c.refreshInterval, 1)
        XCTAssertFalse(c.autoRestart)
        XCTAssertFalse(c.launchAtLogin)
        // Files from before the option existed load with it off.
        XCTAssertFalse(c.startServerOnLaunch)
        XCTAssertFalse(c.pinModelVersion)
        XCTAssertFalse(c.panelPinned)
        XCTAssertNil(c.pinnedPanelTopLeft)
        // Files from before the splash 1.7.x server flags load without them.
        XCTAssertNil(c.cacheHistorySpacing)
        XCTAssertNil(c.loopAdapter)
        // Files from before the splash 1.8.1 modes load with them off (the
        // legacy Bool keys are absent too), with no share or adapter.
        XCTAssertEqual(c.strictThinkingMode, .off)
        XCTAssertEqual(c.pleFileCacheMode, .off)
        XCTAssertNil(c.gpuShare)
        XCTAssertNil(c.lora)
        // Files from before the sections were collapsible load expanded.
        XCTAssertTrue(c.gaugesExpanded)
        XCTAssertTrue(c.graphExpanded)
        XCTAssertTrue(c.loadExpanded)
        XCTAssertTrue(c.todayExpanded)
        XCTAssertTrue(c.serverExpanded)
        XCTAssertTrue(c.quickSettingsExpanded)
        // No `notifications` map: the kind defaults apply (request-finished
        // off, the rest on).
        XCTAssertFalse(c.notificationsEnabled(.requestFinished))
        for kind in NotificationKind.allCases where kind != .requestFinished {
            XCTAssertTrue(c.notificationsEnabled(kind), "\(kind)")
        }
    }

    /// The unshipped single stats-flag build's key is ignored (no
    /// migration): a file with it decodes to the defaults (all sections
    /// shown and expanded).
    func testLegacyStatsFlagIgnored() throws {
        let legacy = """
        {"model":"m","port":1,"statsExpanded":false}
        """
        let c = try JSONDecoder().decode(SplashConfig.self,
                                         from: Data(legacy.utf8))
        XCTAssertTrue(c.gaugesShown)
        XCTAssertTrue(c.graphShown)
        XCTAssertTrue(c.loadShown)
        XCTAssertTrue(c.todayShown)
        XCTAssertTrue(c.serverShown)
        XCTAssertTrue(c.quickSettingsShown)
        XCTAssertTrue(c.gaugesExpanded)
        XCTAssertTrue(c.loadExpanded)
        XCTAssertTrue(c.todayExpanded)
        XCTAssertTrue(c.serverExpanded)
        XCTAssertTrue(c.quickSettingsExpanded)
    }

    /// Appearance and gauge colors persist, and a file written before they
    /// existed still decodes to their defaults.
    func testThemeAndGaugeColorsRoundTrip() throws {
        var c = SplashConfig.default
        c.theme = .dark
        c.gaugeColors = ["tok": "#FF0000", "graph": "#00FF00"]
        let d = try JSONDecoder().decode(SplashConfig.self,
                                         from: JSONEncoder().encode(c))
        XCTAssertEqual(d, c)
        let old = try JSONDecoder().decode(SplashConfig.self,
                                           from: Data(#"{"model":"m","port":1}"#.utf8))
        XCTAssertEqual(old.theme, .system)
        XCTAssertTrue(old.gaugeColors.isEmpty)
    }

    /// A corrupt config file is moved aside as .bak (not silently discarded)
    /// with a warning, and the defaults are used.
    func testLoadQuarantinesCorruptConfig() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        defer { SplashConfig.configURLOverride = nil }

        try "{ not json".write(to: SplashConfig.configURL, atomically: true, encoding: .utf8)
        let loaded = SplashConfig.load()
        XCTAssertEqual(loaded.config, .default)
        XCTAssertNotNil(loaded.warning)
        let bak = SplashConfig.configURL.deletingPathExtension()
            .appendingPathExtension("json.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bak.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: SplashConfig.configURL.path))
    }

    /// save() reports a failed write (instead of claiming success) and a
    /// successful one round-trips through load() — theme and colors included.
    func testSaveFailureAndRoundTrip() throws {
        SplashConfig.configURLOverride = URL(fileURLWithPath: "/nonexistent-splashmb-dir/x.json")
        defer { SplashConfig.configURLOverride = nil }
        var c = SplashConfig.default
        c.theme = .light
        c.gaugeColors = ["mem": "#0000FF"]
        XCTAssertFalse(c.save())
        XCTAssertNotNil(c.saveError)

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        XCTAssertTrue(c.save())
        let loaded = SplashConfig.load()
        XCTAssertNil(loaded.warning)
        XCTAssertEqual(loaded.config.theme, .light)
        XCTAssertEqual(loaded.config.gaugeColors, ["mem": "#0000FF"])
    }

    /// A repo that isn't in the Hugging Face cache has no storage folder.
    func testStorageURLNilForUnknownRepo() {
        XCTAssertNil(SplashModels.storageURL(for: "no-such-owner/no-such-repo:UD-Q4_K_M"))
    }

    /// The "model ready" notification must fire for a download: the flag is
    /// set by the fetch announcement (or the byte bar alone) and reset for
    /// the next startup.
    func testDownloadFlagLifecycle() {
        let store = MetricsStore()
        XCTAssertFalse(store.modelDownloadedThisStartup)

        store.handle(line: "Fetching 3 file(s), 16.50 GB, from owner/repo@abc123; using xet")
        XCTAssertTrue(store.modelDownloadedThisStartup)

        store.handle(line: "14:22:03 Ready \u{B7} owner/repo \u{B7} context 256K \u{B7} http://127.0.0.1:8081")
        XCTAssertEqual(store.readyModel, "owner/repo")

        store.resetForRestart()
        XCTAssertFalse(store.modelDownloadedThisStartup)
        XCTAssertNil(store.readyModel)
    }

    /// Some starts announce the download with the byte bar alone (no
    /// "Fetching …" line); the flag must still be set.
    func testDownloadFlagSetByByteBarAlone() {
        let store = MetricsStore()
        store.handle(line: "Reconstructing (xet):  42%|####    |  6.93GB / 16.5GB,  52.1MB/s")
        XCTAssertTrue(store.modelDownloadedThisStartup)
    }

    /// The MEM bar color must not flicker: an oscillating raw pressure
    /// (warning/normal/warning …) leaves the displayed value stable, while a
    /// sustained value takes over once confirmed on two consecutive polls.
    func testMemoryPressureOscillationDoesNotFlicker() {
        let store = MetricsStore()
        func apply(pressure: String) {
            let data = "{\"memory_pressure\":\"\(pressure)\"}".data(using: .utf8)!
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self, from: data))
        }
        apply(pressure: "normal")
        XCTAssertNil(store.memoryPressure)   // first sighting, not yet confirmed
        apply(pressure: "warning")
        XCTAssertNil(store.memoryPressure)   // one-poll blip, still not shown
        apply(pressure: "warning")
        XCTAssertEqual(store.memoryPressure, "warning")
        // Back to oscillating: the confirmed value holds.
        apply(pressure: "normal")
        XCTAssertEqual(store.memoryPressure, "warning")
        apply(pressure: "normal")
        XCTAssertEqual(store.memoryPressure, "normal")
    }

    /// "Reset to defaults" puts every form field back to SplashConfig.default
    /// (appearance included) and clears the flyout gauge colors on Save.
    func testResetToDefaults() {
        var c = SplashConfig.default
        c.port = 9000
        c.maxMemory = "28G"
        c.autoRestart = true
        c.launchAtLogin = true
        c.startServerOnLaunch = true
        c.notifications[NotificationKind.requestFinished.rawValue] = true
        c.theme = .dark
        c.temperatureUnit = .fahrenheit
        c.gaugeColors = ["tok": "#123456"]
        c.gaugesExpanded = false
        c.gaugesShown = false
        let m = SettingsModel(config: c)
        // Before a reset, a Save carries the form's gauge colors through.
        XCTAssertEqual(m.asConfig.gaugeColors, ["tok": "#123456"])
        // The show/hide toggles open with the saved values. The chevron
        // state isn't a form field: the form leaves it at the default, and
        // applySettings applies the flyout's live state on a normal Save.
        XCTAssertFalse(m.asConfig.gaugesShown)
        XCTAssertTrue(m.asConfig.serverShown)
        XCTAssertTrue(m.asConfig.quickSettingsShown)
        XCTAssertTrue(m.asConfig.gaugesExpanded)
        m.model = "custom/model:V"
        m.customModel = true
        m.port = "9999"
        m.maxMemory = "32G"
        m.pinModelVersion = true
        m.autoRestart = false
        m.launchAtLogin = false
        m.refreshInterval = 10
        m.graphMinutes = 30

        m.resetToDefaults()

        let d = SplashConfig.default
        XCTAssertEqual(m.model, d.model)
        XCTAssertFalse(m.customModel)
        XCTAssertEqual(m.port, String(d.port))
        XCTAssertEqual(m.maxMemory, "")
        XCTAssertFalse(m.pinModelVersion)
        XCTAssertFalse(m.autoRestart)
        XCTAssertFalse(m.launchAtLogin)
        XCTAssertFalse(m.startServerOnLaunch)
        XCTAssertFalse(m.notifyRequestFinished)
        XCTAssertTrue(m.notifyCrash)
        XCTAssertEqual(m.refreshInterval, d.refreshInterval)
        XCTAssertEqual(m.graphMinutes, d.graphMinutes)
        // The reset form is valid and maps to the defaults on Save.
        XCTAssertTrue(m.isValid)
        XCTAssertEqual(m.asConfig.model, d.model)
        XCTAssertEqual(m.asConfig.port, d.port)
        XCTAssertNil(m.asConfig.maxMemory)
        XCTAssertEqual(m.asConfig.weights, d.weights)
        XCTAssertEqual(m.asConfig.shutdownTimeout, d.shutdownTimeout)
        XCTAssertFalse(m.asConfig.notificationsEnabled(.requestFinished))
        XCTAssertTrue(m.asConfig.notificationsEnabled(.crash))
        XCTAssertEqual(m.theme, d.theme)
        XCTAssertEqual(m.temperatureUnit, d.temperatureUnit)
        // A reset clears the gauge colors a following Save would carry.
        XCTAssertTrue(m.resetToDefaultsApplied)
        XCTAssertTrue(m.asConfig.gaugeColors.isEmpty)
        // ...and the reset form returns the sections to the defaults
        // (all shown and all expanded).
        XCTAssertTrue(m.asConfig.gaugesShown)
        XCTAssertTrue(m.asConfig.graphShown)
        XCTAssertTrue(m.asConfig.loadShown)
        XCTAssertTrue(m.asConfig.todayShown)
        XCTAssertTrue(m.asConfig.serverShown)
        XCTAssertTrue(m.asConfig.quickSettingsShown)
        XCTAssertTrue(m.asConfig.gaugesExpanded)
        XCTAssertTrue(m.asConfig.graphExpanded)
        XCTAssertTrue(m.asConfig.loadExpanded)
        XCTAssertTrue(m.asConfig.todayExpanded)
        XCTAssertTrue(m.asConfig.serverExpanded)
        XCTAssertTrue(m.asConfig.quickSettingsExpanded)

        // Reloading from a saved config clears resetToDefaultsApplied and discards unsaved edits.
        m.reload(from: c)
        XCTAssertFalse(m.resetToDefaultsApplied)
        XCTAssertEqual(m.port, "9000")
        XCTAssertEqual(m.temperatureUnit, .fahrenheit)
        XCTAssertEqual(m.asConfig.gaugeColors, ["tok": "#123456"])
    }

    /// Starting the server on launch is opt-in, and the form carries it
    /// through to Save.
    func testStartServerOnLaunchDefaultsOffAndSaves() {
        XCTAssertFalse(SplashConfig.default.startServerOnLaunch)
        let m = SettingsModel(config: .default)
        XCTAssertFalse(m.startServerOnLaunch)
        m.startServerOnLaunch = true
        XCTAssertTrue(m.asConfig.startServerOnLaunch)
        // An app-only setting: toggling it never changes the splash command.
        XCTAssertEqual(m.asConfig.serveArguments(launchVersion: "1.8.1"),
                       SplashConfig.default.serveArguments(launchVersion: "1.8.1"))
    }

    /// The settings form is built before applicationDidFinishLaunching
    /// (the Settings scene installs it during launch), so it must show the
    /// saved values — not the defaults, which a Save would write back over
    /// the file.
    func testSettingsModelBuiltFromSavedConfig() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        defer { SplashConfig.configURLOverride = nil }
        var c = SplashConfig.default
        c.port = 8081
        try JSONEncoder().encode(c).write(to: SplashConfig.configURL)
        XCTAssertEqual(AppDelegate().settingsModel.port, "8081")
    }

    /// Discovery and Stop only treat real splash command lines as splash.
    func testSplashCommandLineMatching() {
        XCTAssertTrue(SplashProcess.isSplashCommandLine(
            "/opt/homebrew/Cellar/splash/1.5.0/libexec/python/bin/python3 -u -P -m server.server /x --model a/b:C"))
        XCTAssertTrue(SplashProcess.isSplashCommandLine(
            "/opt/homebrew/Cellar/splash/1.5.0/libexec/engine/splash serve-native /x 98304 auto"))
        XCTAssertTrue(SplashProcess.isSplashCommandLine("splash serve --model a/b:C --port 8081"))
        XCTAssertFalse(SplashProcess.isSplashCommandLine(
            "/usr/bin/java -splash:/Applications/Data Admin.app/Contents/Resources/icon.gif -jar x.jar"))
        XCTAssertFalse(SplashProcess.isSplashCommandLine(
            "/Users/me/projects/splashmenubar/SplashMenuBar.app/Contents/MacOS/SplashMenuBar"))
        XCTAssertFalse(SplashProcess.isSplashCommandLine("python3 -m http.server 8000"))
    }

    /// Run `block` with HF_HUB_CACHE pointed at a fresh temp directory,
    /// restoring the environment afterwards.
    private func withHubCache(_ block: (URL) throws -> Void) throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("splashmenubar-hf-\(UUID().uuidString)")
        let previous = ProcessInfo.processInfo.environment["HF_HUB_CACHE"]
        defer {
            try? FileManager.default.removeItem(at: dir)
            if let previous {
                setenv("HF_HUB_CACHE", previous, 1)
            } else {
                unsetenv("HF_HUB_CACHE")
            }
        }
        try FileManager.default.createDirectory(at: dir,
            withIntermediateDirectories: true)
        setenv("HF_HUB_CACHE", dir.path, 1)
        try block(dir)
    }

    /// A snapshot folder holding `file` in the cache under `repo`.
    private func makeSnapshot(_ cache: URL, repo: String, commit: String,
                              file: String) throws {
        let snap = cache
            .appendingPathComponent(
                "models--" + repo.replacingOccurrences(of: "/", with: "--"))
            .appendingPathComponent("snapshots")
            .appendingPathComponent(commit)
        let fileURL = snap.appendingPathComponent(file)
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        try Data([0x01]).write(to: fileURL)
    }

    /// Pinning passes --revision only once the model is fully in the cache:
    /// with an empty cache the first start downloads as usual, with a
    /// complete snapshot restarts pin its commit, and an incomplete
    /// snapshot (missing split part) pins nothing.
    func testServeArgumentsPinModelVersion() throws {
        let commit = "0123456789abcdef0123456789abcdef01234567"
        try withHubCache { cache in
            var c = SplashConfig.default
            c.model = "owner/repo:UD-Q4_K_M"

            // Unpinned never passes --revision.
            XCTAssertFalse(c.serveArguments(launchVersion: nil).contains("--revision"))

            c.pinModelVersion = true
            // Nothing cached: no commit to pin, so no --revision.
            XCTAssertFalse(c.serveArguments(launchVersion: nil).contains("--revision"))

            // A complete snapshot: restarts pin its commit.
            try makeSnapshot(cache, repo: "owner/repo", commit: commit,
                file: "Qwen3.8-27B-UD-Q4_K_M.gguf")
            XCTAssertEqual(c.serveArguments(launchVersion: nil), [
                "splash", "serve", "--model", "owner/repo:UD-Q4_K_M",
                "--port", "8000", "--revision", commit,
            ])

            // An incomplete variant pins nothing: only part 1 of 3.
            c.model = "owner2/repo2:UD-Q4_K_XL"
            try makeSnapshot(cache, repo: "owner2/repo2", commit: commit,
                file: "UD-Q4_K_XL/model-00001-of-00003.gguf")
            XCTAssertFalse(c.serveArguments(launchVersion: nil).contains("--revision"))

            // The splash 1.8.1 flags don't move --revision off the end.
            c.model = "owner/repo:UD-Q4_K_M"
            c.strictThinkingMode = .on
            c.pleFileCacheMode = .on
            c.gpuShare = 75
            c.lora = "/tmp/lora"
            let pinned = c.serveArguments(launchVersion: "1.8.1")
            XCTAssertEqual(pinned.suffix(2), ["--revision", commit])
        }
    }

    /// The splash 1.7.x flags: each non-default value becomes its flag,
    /// one --sampling-default per pair, and none of them when the config
    /// is at the defaults (blank = splash's own default).
    func testServeArgumentsNewFlags() {
        var c = SplashConfig.default
        c.maxConcurrentRequests = 8
        c.samplingDefaults = "temperature=0.7 top_p=0.9"
        c.activations = "bf16"
        c.verifyRows = "all"
        c.cachedStates = "exact"
        c.recalibrateANE = true
        c.weights = "auto"
        c.shutdownTimeout = 10
        c.cacheHistorySpacing = "4K"
        c.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"  // the loop adapter's model
        c.loopAdapter = "owner/repo:mlx/default_t3"
        c.thinkingTokenBudget = 8192
        c.strictThinkingMode = .on
        // 1.8.0: bare --strict-thinking (on) passes, the off modes'
        // 1.8.1 values don't — the 1.7.x list below stands alone.
        XCTAssertEqual(c.serveArguments(launchVersion: "1.8.0"), [
            "splash", "serve",
            "--model", "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M",
            "--port", "8000",
            "--cache-history-spacing", "4K",
            "--loop-adapter", "owner/repo:mlx/default_t3",
            "--thinking-token-budget", "8192",
            "--strict-thinking",
            "--max-concurrent-requests", "8",
            "--sampling-default", "temperature=0.7",
            "--sampling-default", "top_p=0.9",
            "--activations", "bf16",
            "--verify-rows", "all",
            "--cached-states", "exact",
            "--weights", "auto",
            "--recalibrate-ane",
            "--shutdown-timeout", "10",
        ])

        // Default config passes none of the new flags — and on an unknown
        // version, none of the version-gated 1.8.1 ones either.
        let a = SplashConfig.default.serveArguments(launchVersion: nil)
        for flag in ["--max-concurrent-requests", "--sampling-default",
                     "--activations", "--verify-rows", "--cached-states",
                     "--weights", "--recalibrate-ane", "--shutdown-timeout",
                     "--cache-history-spacing", "--loop-adapter",
                     "--strict-thinking", "--gpu-share", "--lora",
                     "--ple-file-cache", "--thinking-token-budget"] {
            XCTAssertFalse(a.contains(flag), "unexpected \(flag)")
        }

        // A whitespace-only value is the blank default: no flag.
        var w = SplashConfig.default
        w.cacheHistorySpacing = "  "
        XCTAssertFalse(w.serveArguments(launchVersion: nil).contains("--cache-history-spacing"))
        w.loopAdapter = "  "
        XCTAssertFalse(w.serveArguments(launchVersion: nil).contains("--loop-adapter"))
        w.lora = "  "
        XCTAssertFalse(w.serveArguments(launchVersion: "1.8.1").contains("--lora"))

        // splash refuses the pair: --recalibrate-ane needs the Neural Engine,
        // so with --disable-ane on the app drops it rather than break the start.
        var d = SplashConfig.default
        d.recalibrateANE = true
        d.disableANE = true
        XCTAssertTrue(d.serveArguments(launchVersion: nil).contains("--disable-ane"))
        XCTAssertFalse(d.serveArguments(launchVersion: nil).contains("--recalibrate-ane"))
    }

    /// --loop-adapter is Qwen4-35B-A3B's alone and splash refuses another
    /// model's start with it ("a loop adapter runs on a Qwen4 target
    /// alone"), so a saved adapter must not follow a switch to another
    /// model onto its command line. It stays in the config: back on Qwen4
    /// the same adapter passes again.
    func testServeArgumentsLoopAdapterIsQwen4Only() {
        var c = SplashConfig.default
        c.loopAdapter = "owner/repo:mlx/default_t3"
        for model in ["unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF:UD-IQ2_XXS",
                      "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M"] {
            c.model = model
            let args = c.serveArguments(launchVersion: "1.9.3")
            XCTAssertFalse(args.contains("--loop-adapter"), model)
            XCTAssertFalse(args.contains("owner/repo:mlx/default_t3"), model)
        }
        for model in ["unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M",
                      "mlx-community/Qwen4-35B-A3B-4bit"] {
            c.model = model
            let args = c.serveArguments(launchVersion: "1.9.3")
            let i = args.firstIndex(of: "--loop-adapter")
            XCTAssertEqual(i.map { args[$0 + 1] }, "owner/repo:mlx/default_t3", model)
        }
    }

    /// The splash 1.8.0 additions: nvfp4 rides along only on a
    /// Qwen4-35B-A3B build — splash refuses a start with it on any other
    /// model, so the app leaves the flag off there — and --ple-file-cache
    /// on turns the MLX PLE table's file cache on.
    func testServeArgumentsNVFP4AndPLEFileCache() {
        // nvfp4 passes on a Qwen4-35B-A3B build, GGUF or MLX.
        var q = SplashConfig.default
        q.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
        q.kvFormat = "nvfp4"
        XCTAssertTrue(q.serveArguments(launchVersion: nil).contains("--kv-format"))
        XCTAssertTrue(q.serveArguments(launchVersion: nil).contains("nvfp4"))
        q.model = "mlx-community/Qwen4-35B-A3B-4bit"
        XCTAssertTrue(q.serveArguments(launchVersion: nil).contains("nvfp4"))

        // … and is left off for every other model, which starts on int8.
        var o = SplashConfig.default
        o.kvFormat = "nvfp4"
        XCTAssertFalse(o.serveArguments(launchVersion: nil).contains("--kv-format"))

        // int8's and bf16's pass on any model.
        var b = SplashConfig.default
        b.kvFormat = "bf16"
        XCTAssertTrue(b.serveArguments(launchVersion: nil).contains("bf16"))

        // --ple-file-cache on passes its value; the off default passes
        // nothing on a version that can't tell it apart from its own.
        var p = SplashConfig.default
        p.pleFileCacheMode = .on
        let a = p.serveArguments(launchVersion: "1.8.1")
        XCTAssertTrue(a.contains("--ple-file-cache"))
        XCTAssertEqual(a[a.firstIndex(of: "--ple-file-cache")! + 1], "on")
        XCTAssertFalse(SplashConfig.default
            .serveArguments(launchVersion: nil).contains("--ple-file-cache"))
    }

    /// The pre-1.8.1 Bool keys migrate: true → on, false or absent → off.
    /// A malformed legacy value reads as off rather than quarantining the
    /// file.
    func testLegacyBoolModesMigrate() throws {
        func decode(_ json: String) throws -> SplashConfig {
            try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
        }
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"strictThinking":true}"#)
            .strictThinkingMode, .on)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"strictThinking":false}"#)
            .strictThinkingMode, .off)
        XCTAssertEqual(try decode(#"{"model":"m","port":1}"#).strictThinkingMode, .off)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"pleFileCache":true}"#)
            .pleFileCacheMode, .on)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"pleFileCache":false}"#)
            .pleFileCacheMode, .off)
        XCTAssertEqual(try decode(#"{"model":"m","port":1}"#).pleFileCacheMode, .off)
        // A malformed legacy value: off, and the file still loads.
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"strictThinking":"yes"}"#)
            .strictThinkingMode, .off)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"pleFileCache":3}"#)
            .pleFileCacheMode, .off)
    }

    /// The new mode keys win over the legacy Bools even when their value
    /// is unrecognised or of the wrong JSON type — the legacy key never
    /// gets a say, and the file never quarantines.
    func testModeKeysWinOverLegacyBools() throws {
        func decode(_ json: String) throws -> SplashConfig {
            try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
        }
        // A valid new key wins over a conflicting legacy true.
        let auto = try decode("""
        {"model":"m","port":1,"strictThinkingMode":"auto","strictThinking":true}
        """)
        XCTAssertEqual(auto.strictThinkingMode, .auto)
        // An unknown string: off (the default), not the legacy true.
        let bogus = try decode("""
        {"model":"m","port":1,"strictThinkingMode":"warp-speed","strictThinking":true}
        """)
        XCTAssertEqual(bogus.strictThinkingMode, .off)
        // A wrong JSON type: off, not the legacy true.
        let wrongType = try decode("""
        {"model":"m","port":1,"pleFileCacheMode":5,"pleFileCache":true}
        """)
        XCTAssertEqual(wrongType.pleFileCacheMode, .off)
        // A present-but-null new key: the legacy key is out of the way.
        let nullMode = try decode(#"{"model":"m","port":1,"strictThinkingMode":null}"#)
        XCTAssertEqual(nullMode.strictThinkingMode, .off)
    }

    /// A round-trip writes the new keys only — the legacy Bool keys are
    /// read-only and never come back.
    func testModeRoundTripWritesNewKeysOnly() throws {
        var c = SplashConfig.default
        c.strictThinkingMode = .auto
        c.pleFileCacheMode = .on
        c.gpuShare = 75
        c.lora = "/tmp/lora"
        let data = try JSONEncoder().encode(c)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"strictThinkingMode\""))
        XCTAssertTrue(json.contains("\"pleFileCacheMode\""))
        XCTAssertTrue(json.contains("\"gpuShare\""))
        XCTAssertTrue(json.contains("\"lora\""))
        XCTAssertFalse(json.contains("\"strictThinking\""))
        XCTAssertFalse(json.contains("\"pleFileCache\""))
        let d = try JSONDecoder().decode(SplashConfig.self, from: data)
        XCTAssertEqual(d, c)
    }

    /// A hand-edited file's GPU share and LoRA directory normalize safely:
    /// a share outside splash's 50–100 (or of the wrong JSON type) is nil —
    /// the server's default, never clamped (49 stays 49 → nil, not 50); a
    /// blank or wrong-typed LoRA is nil; a padded path is trimmed.
    func testInvalidGpuShareAndLoraNormalize() throws {
        func decode(_ json: String) throws -> SplashConfig {
            try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
        }
        // In range: kept as-is.
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"gpuShare":50}"#).gpuShare, 50)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"gpuShare":100}"#).gpuShare, 100)
        // Out of range: nil, not clamped.
        XCTAssertNil(try decode(#"{"model":"m","port":1,"gpuShare":49}"#).gpuShare)
        XCTAssertNil(try decode(#"{"model":"m","port":1,"gpuShare":101}"#).gpuShare)
        XCTAssertNil(try decode(#"{"model":"m","port":1,"gpuShare":0}"#).gpuShare)
        // Wrong JSON type: nil, and the file still loads.
        XCTAssertNil(try decode(#"{"model":"m","port":1,"gpuShare":"75"}"#).gpuShare)
        // LoRA: trimmed; blank or wrong type: nil.
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"lora":"  /tmp/lora  "}"#).lora,
                       "/tmp/lora")
        XCTAssertNil(try decode(#"{"model":"m","port":1,"lora":"   "}"#).lora)
        XCTAssertNil(try decode(#"{"model":"m","port":1,"lora":""}"#).lora)
        XCTAssertNil(try decode(#"{"model":"m","port":1,"lora":5}"#).lora)
    }

    /// splash 1.8.0+ keeps a shared n-gram table beside a split GGUF
    /// (`ngram/` in ISTA-DASLab's repositories, `engram/` in unsloth's);
    /// those files are not model quantizations and name no variant.
    func testGGUFVariantIgnoresNgramTables() {
        XCTAssertNil(SplashModels.ggufVariant(
            "repo/snapshots/c/ngram/Qwen4-35B-A3B-ngram-BF16.gguf"))
        XCTAssertNil(SplashModels.ggufVariant(
            "repo/snapshots/c/engram/Qwen4-35B-A3B-engram-BF16.gguf"))
        XCTAssertEqual(
            SplashModels.ggufVariant(
                "repo/snapshots/c/UD-Q4_K_M/Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002.gguf"),
            "UD-Q4_K_M")
    }

    /// A hand-edited config file can carry an out-of-range concurrency:
    /// load clamps it into splash 1.9.0's 1–64 instead of failing the
    /// start.
    func testLoadClampsConcurrency() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        defer { SplashConfig.configURLOverride = nil }
        var c = SplashConfig.default
        c.maxConcurrentRequests = 100
        try JSONEncoder().encode(c).write(to: SplashConfig.configURL)
        XCTAssertEqual(SplashConfig.load().config.maxConcurrentRequests, 64)
        c.maxConcurrentRequests = 0
        try JSONEncoder().encode(c).write(to: SplashConfig.configURL)
        XCTAssertEqual(SplashConfig.load().config.maxConcurrentRequests, 1)
        // Within the 1.9.0 range it stays as-is (16 used to clamp to 8).
        c.maxConcurrentRequests = 16
        try JSONEncoder().encode(c).write(to: SplashConfig.configURL)
        XCTAssertEqual(SplashConfig.load().config.maxConcurrentRequests, 16)
        // An older file without the field decodes as nil (= splash's default):
        // encodeIfPresent omits nil optionals, so this is exactly that file.
        var old = SplashConfig.default
        old.maxConcurrentRequests = nil
        try JSONEncoder().encode(old).write(to: SplashConfig.configURL)
        XCTAssertNil(SplashConfig.load().config.maxConcurrentRequests)
    }

    /// A hand-edited config file can carry an out-of-range stop grace:
    /// load clamps it into splash's 0–15 instead of failing the start.
    func testLoadClampsShutdownTimeout() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        defer { SplashConfig.configURLOverride = nil }
        var c = SplashConfig.default
        c.shutdownTimeout = 99
        try JSONEncoder().encode(c).write(to: SplashConfig.configURL)
        XCTAssertEqual(SplashConfig.load().config.shutdownTimeout, 15)
        c.shutdownTimeout = -3
        try JSONEncoder().encode(c).write(to: SplashConfig.configURL)
        XCTAssertEqual(SplashConfig.load().config.shutdownTimeout, 0)
        // An older file without the field decodes as nil (= splash's 5 s).
        var old = SplashConfig.default
        old.shutdownTimeout = nil
        try JSONEncoder().encode(old).write(to: SplashConfig.configURL)
        XCTAssertNil(SplashConfig.load().config.shutdownTimeout)
    }

    /// A Stop SIGKILLs survivors only after splash's own --shutdown-timeout
    /// drain has had a chance to finish in-flight requests (splash 1.7.4+;
    /// 5 s default, 15 at most, 0 for the old instant stop).
    func testStopGraceCoversShutdownTimeout() {
        var c = SplashConfig.default
        XCTAssertEqual(c.stopGraceSeconds, 7)   // 5 s default drain + 2
        c.shutdownTimeout = 0
        // 0 is left out before splash 1.8.2, where the server drains 5 s.
        XCTAssertEqual(c.stopGraceSeconds, 7)
        c.shutdownTimeout = 15
        XCTAssertEqual(c.stopGraceSeconds, 17)  // the longest drain
    }

    /// --shutdown-timeout 0 failed a start before splash 1.8.2: older and
    /// unknown versions leave it out; other values pass on any version.
    func testShutdownTimeoutZeroNeedsSplash182() {
        var c = SplashConfig.default
        c.shutdownTimeout = 0
        XCTAssertEqual(Array(c.serveArguments(launchVersion: "1.8.2").suffix(2)),
                       ["--shutdown-timeout", "0"])
        XCTAssertEqual(Array(c.serveArguments(launchVersion: "1.8.10").suffix(2)),
                       ["--shutdown-timeout", "0"])
        XCTAssertFalse(c.serveArguments(launchVersion: "1.8.1").contains("--shutdown-timeout"))
        XCTAssertFalse(c.serveArguments(launchVersion: nil).contains("--shutdown-timeout"))
        c.shutdownTimeout = 10
        XCTAssertTrue(c.serveArguments(launchVersion: "1.8.1").contains("--shutdown-timeout"))
        XCTAssertTrue(c.serveArguments(launchVersion: nil).contains("--shutdown-timeout"))
    }

    /// A hand-edited file's prompt step time normalizes as safely as the
    /// GPU share's: anything outside splash 1.9.0's whole 1–30000 ms (or
    /// of the wrong JSON type) is nil — the server's 500 ms default —
    /// never quarantining the file.
    func testInvalidDecodeGapNormalizes() throws {
        func decode(_ json: String) throws -> SplashConfig {
            try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
        }
        // In range: kept as-is.
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"decodeGap":1}"#).decodeGap, 1)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"decodeGap":30000}"#).decodeGap, 30000)
        // Out of range: nil, not clamped.
        XCTAssertNil(try decode(#"{"model":"m","port":1,"decodeGap":0}"#).decodeGap)
        XCTAssertNil(try decode(#"{"model":"m","port":1,"decodeGap":30001}"#).decodeGap)
        XCTAssertNil(try decode(#"{"model":"m","port":1,"decodeGap":-5}"#).decodeGap)
        // Wrong JSON type: nil, and the file still loads.
        XCTAssertNil(try decode(#"{"model":"m","port":1,"decodeGap":"250"}"#).decodeGap)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"decodeGap":"250"}"#).model, "m")
    }

    /// A hand-edited file's thinking budget normalizes as safely as the step
    /// time's: a positive token count is kept, and 0, a negative or a wrong
    /// JSON type reads as nil — the server's own default, no cap — never
    /// quarantining the file.
    func testInvalidThinkingTokenBudgetNormalizes() throws {
        func decode(_ json: String) throws -> SplashConfig {
            try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
        }
        // Positive: kept as-is.
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"thinkingTokenBudget":1}"#)
                           .thinkingTokenBudget, 1)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"thinkingTokenBudget":16384}"#)
                           .thinkingTokenBudget, 16384)
        // 0 and a negative mean no cap, which nil already says.
        XCTAssertNil(try decode(#"{"model":"m","port":1,"thinkingTokenBudget":0}"#)
                         .thinkingTokenBudget)
        XCTAssertNil(try decode(#"{"model":"m","port":1,"thinkingTokenBudget":-5}"#)
                         .thinkingTokenBudget)
        // Wrong JSON type: nil, and the file still loads.
        XCTAssertNil(try decode(#"{"model":"m","port":1,"thinkingTokenBudget":"8192"}"#)
                         .thinkingTokenBudget)
        XCTAssertEqual(try decode(#"{"model":"m","port":1,"thinkingTokenBudget":"8192"}"#).model,
                       "m")
        // Absent: the default, no cap.
        XCTAssertNil(SplashConfig.default.thinkingTokenBudget)
    }

    /// The thinking budget round-trips through the config file under its own
    /// key, and a config from before it existed loads without one.
    func testThinkingTokenBudgetRoundTrip() throws {
        var c = SplashConfig.default
        c.thinkingTokenBudget = 4096
        let data = try JSONEncoder().encode(c)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains("\"thinkingTokenBudget\""))
        let d = try JSONDecoder().decode(SplashConfig.self, from: data)
        XCTAssertEqual(d.thinkingTokenBudget, 4096)
        XCTAssertEqual(d, c)
        // A file that predates the field: no cap.
        let old = try JSONDecoder().decode(SplashConfig.self,
                                           from: Data(#"{"model":"m","port":1}"#.utf8))
        XCTAssertNil(old.thinkingTokenBudget)
    }

    /// --thinking-token-budget passes on splash 1.7.2+ and only there: an
    /// older or unknown version keeps its own default (no cap), as do 0, a
    /// negative and nil.
    func testThinkingTokenBudgetNeedsSplash172() {
        var c = SplashConfig.default
        c.thinkingTokenBudget = 8192
        for version in ["1.7.2", "1.7.3", "1.9.3", "1.10.0"] {
            let args = c.serveArguments(launchVersion: version)
            guard let i = args.firstIndex(of: "--thinking-token-budget") else {
                return XCTFail("no --thinking-token-budget on \(version)")
            }
            XCTAssertEqual(args[i + 1], "8192", version)
        }
        for version in [String?.none, "1.7.1", "1.6.2"] {
            XCTAssertFalse(c.serveArguments(launchVersion: version)
                               .contains("--thinking-token-budget"),
                           "\(version ?? "unknown")")
        }
        // Only a positive count passes, even on 1.7.2+.
        c.thinkingTokenBudget = 0
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.3").contains("--thinking-token-budget"))
        c.thinkingTokenBudget = -1
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.3").contains("--thinking-token-budget"))
        c.thinkingTokenBudget = nil
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.3").contains("--thinking-token-budget"))
    }

    /// splash 1.9.0's --decode-gap passes only there, and so does a
    /// --max-concurrent-requests above 8: older and unknown versions keep
    /// the 500 ms default and the 8-lane cap those versions allow.
    func testDecodeGapAndConcurrencyCapNeedSplash190() {
        var c = SplashConfig.default
        c.decodeGap = 250
        for version in ["1.9.0", "1.10.0"] {
            XCTAssertEqual(Array(c.serveArguments(launchVersion: version).suffix(2)),
                           ["--decode-gap", "250"], version)
        }
        for version in [String?.none, "1.8.2", "1.8.1"] {
            XCTAssertFalse(c.serveArguments(launchVersion: version).contains("--decode-gap"),
                           "\(version ?? "unknown")")
        }
        // Out-of-range values never pass, even on 1.9.0+.
        c.decodeGap = 0
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.0").contains("--decode-gap"))
        c.decodeGap = 30001
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.0").contains("--decode-gap"))

        var n = SplashConfig.default
        n.maxConcurrentRequests = 6
        // Up to 8 passes unchanged on any version.
        XCTAssertEqual(Array(n.serveArguments(launchVersion: "1.8.2").suffix(2)),
                       ["--max-concurrent-requests", "6"])
        XCTAssertEqual(Array(n.serveArguments(launchVersion: nil).suffix(2)),
                       ["--max-concurrent-requests", "6"])
        n.maxConcurrentRequests = 32
        // Above 8 only on splash 1.9.0+; older and unknown get the 8 cap.
        XCTAssertEqual(Array(n.serveArguments(launchVersion: "1.9.0").suffix(2)),
                       ["--max-concurrent-requests", "32"])
        XCTAssertEqual(Array(n.serveArguments(launchVersion: "1.10.0").suffix(2)),
                       ["--max-concurrent-requests", "32"])
        XCTAssertEqual(Array(n.serveArguments(launchVersion: "1.8.2").suffix(2)),
                       ["--max-concurrent-requests", "8"])
        XCTAssertEqual(Array(n.serveArguments(launchVersion: nil).suffix(2)),
                       ["--max-concurrent-requests", "8"])
        n.maxConcurrentRequests = 64
        XCTAssertEqual(Array(n.serveArguments(launchVersion: "1.9.0").suffix(2)),
                       ["--max-concurrent-requests", "64"])
    }

    /// splash 1.9.1's 4-bit KV is Muse Glimmer 1.5's: it passes only on a
    /// Muse build and only on 1.9.1+, since older and unknown versions
    /// don't know the value and other models refuse it.
    func testQ4KVNeedsMuseGlimmerAndSplash191() {
        var c = SplashConfig.default
        c.model = "meta-models/Muse-Glimmer-1.5-30B-GGUF:INT4-Q4_K"
        c.kvFormat = "q4_gs32_zpf16"
        for version in ["1.9.1", "1.10.0"] {
            let a = c.serveArguments(launchVersion: version)
            XCTAssertEqual(a[a.firstIndex(of: "--kv-format")! + 1], "q4_gs32_zpf16", version)
        }
        c.model = "mlx-community/Muse-Glimmer-1.5-30B-MLX-4bit"
        XCTAssertTrue(c.serveArguments(launchVersion: "1.9.1").contains("q4_gs32_zpf16"))
        for version in [String?.none, "1.9.0"] {
            XCTAssertFalse(c.serveArguments(launchVersion: version).contains("--kv-format"),
                           "\(version ?? "unknown")")
        }
        // Another model starts on int8 even on 1.9.1.
        c.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.1").contains("--kv-format"))
        // nvfp4 is still Qwen4's alone.
        c.kvFormat = "nvfp4"
        XCTAssertTrue(c.serveArguments(launchVersion: "1.9.1").contains("nvfp4"))
        c.model = "meta-models/Muse-Glimmer-1.5-30B"
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.1").contains("--kv-format"))
    }

    /// --expert-file-cache on and --draft-model pass only on splash 1.9.1+;
    /// the off default and a blank draft pass nothing.
    func testExpertFileCacheAndDraftModelNeedSplash191() {
        var c = SplashConfig.default
        c.expertFileCache = true
        c.draftModel = "  meta-models/Muse-Glimmer-1.5-30B-INT4-assistant "
        let a = c.serveArguments(launchVersion: "1.9.1")
        XCTAssertEqual(a[a.firstIndex(of: "--expert-file-cache")! + 1], "on")
        XCTAssertEqual(a[a.firstIndex(of: "--draft-model")! + 1],
                       "meta-models/Muse-Glimmer-1.5-30B-INT4-assistant")
        for version in [String?.none, "1.9.0"] {
            let old = c.serveArguments(launchVersion: version)
            XCTAssertFalse(old.contains("--expert-file-cache"), "\(version ?? "unknown")")
            XCTAssertFalse(old.contains("--draft-model"), "\(version ?? "unknown")")
        }
        let d = SplashConfig.default.serveArguments(launchVersion: "1.9.1")
        XCTAssertFalse(d.contains("--expert-file-cache"))
        XCTAssertFalse(d.contains("--draft-model"))
        c.draftModel = "   "
        XCTAssertFalse(c.serveArguments(launchVersion: "1.9.1").contains("--draft-model"))
    }

    /// The new keys round-trip through JSON and an older file without them
    /// loads at the defaults; a wrong type falls back instead of failing.
    func testExpertFileCacheAndDraftModelCodable() throws {
        var c = SplashConfig.default
        c.expertFileCache = true
        c.draftModel = "owner/draft"
        let back = try JSONDecoder().decode(SplashConfig.self,
                                            from: JSONEncoder().encode(c))
        XCTAssertTrue(back.expertFileCache)
        XCTAssertEqual(back.draftModel, "owner/draft")
        let old = try JSONDecoder().decode(SplashConfig.self,
                                           from: Data(#"{"model":"m","port":1}"#.utf8))
        XCTAssertFalse(old.expertFileCache)
        XCTAssertNil(old.draftModel)
        let bad = try JSONDecoder().decode(
            SplashConfig.self,
            from: Data(#"{"model":"m","port":1,"expertFileCache":"yes","draftModel":5}"#.utf8))
        XCTAssertFalse(bad.expertFileCache)
        XCTAssertNil(bad.draftModel)
    }

    /// One wrong-typed optional setting reads as its default instead of
    /// failing the whole decode (which load() would quarantine, discarding
    /// every other setting with it); the settings around it survive.
    func testWrongTypedOptionalFieldKeepsTheRestOfTheConfig() throws {
        let json = #"{"model":"m","port":9,"maxMemory":4,"autoRestart":"yes","#
            + #""refreshInterval":"fast","graphMinutes":10,"gaugeColors":[1],"#
            + #""notifications":"all","theme":"dark"}"#
        let c = try JSONDecoder().decode(SplashConfig.self, from: Data(json.utf8))
        XCTAssertNil(c.maxMemory)
        XCTAssertFalse(c.autoRestart)
        XCTAssertEqual(c.refreshInterval, 2)
        XCTAssertTrue(c.gaugeColors.isEmpty)
        XCTAssertTrue(c.notifications.isEmpty)
        XCTAssertEqual(c.graphMinutes, 10)
        XCTAssertEqual(c.theme, .dark)
        // model and port stay required: without them there is no config.
        XCTAssertThrowsError(try JSONDecoder().decode(
            SplashConfig.self, from: Data(#"{"model":7,"port":9}"#.utf8)))
    }

    /// The graph window must be computable for any stored interval — the
    /// memberwise init and direct assignment skip load()'s sanitizing, and a
    /// zero interval used to trap in `Int(+inf)`.
    func testGraphSampleWindowIsTotal() {
        var c = SplashConfig.default
        c.graphMinutes = 5
        c.refreshInterval = 0
        XCTAssertEqual(c.graphSampleWindow, 600)        // clamped to 0.5 s
        c.refreshInterval = -1
        XCTAssertEqual(c.graphSampleWindow, 600)
        c.refreshInterval = .infinity
        XCTAssertEqual(c.graphSampleWindow, 30)         // clamped to 10 s
        c.refreshInterval = .nan
        XCTAssertEqual(c.graphSampleWindow, 150)        // the 2 s default
        c.refreshInterval = 2
        c.graphMinutes = Int.max
        XCTAssertEqual(c.graphSampleWindow, 900)        // clamped to 30 min
        c.graphMinutes = 0
        XCTAssertEqual(c.graphSampleWindow, 30)         // clamped to 1 min
    }

    /// A hand-edited concurrency or drain is clamped when the arguments are
    /// built, not only at load: the in-memory config can hold any number.
    func testServeArgumentsClampConcurrencyAndShutdownTimeout() {
        var c = SplashConfig.default
        c.maxConcurrentRequests = 500
        c.shutdownTimeout = 99
        let args = c.serveArguments(launchVersion: "1.9.1")
        XCTAssertEqual(args[args.firstIndex(of: "--max-concurrent-requests")! + 1], "64")
        XCTAssertEqual(args[args.firstIndex(of: "--shutdown-timeout")! + 1], "15")
        XCTAssertEqual(c.stopGraceSeconds, 17)
        c.maxConcurrentRequests = 0
        let low = c.serveArguments(launchVersion: "1.9.1")
        XCTAssertEqual(low[low.firstIndex(of: "--max-concurrent-requests")! + 1], "1")
        let old = c.serveArguments(launchVersion: "1.8.2")
        XCTAssertEqual(old[old.firstIndex(of: "--max-concurrent-requests")! + 1], "1")
        c.maxConcurrentRequests = 500
        let older = c.serveArguments(launchVersion: "1.8.2")
        XCTAssertEqual(older[older.firstIndex(of: "--max-concurrent-requests")! + 1], "8")
    }

    /// saveError is transient: a save after a failed one must not write the
    /// earlier failure's message into the file.
    func testSaveDoesNotPersistSaveError() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        SplashConfig.configURLOverride = URL(fileURLWithPath: "/nonexistent-splashmb-dir/x.json")
        defer { SplashConfig.configURLOverride = nil }
        var c = SplashConfig.default
        XCTAssertFalse(c.save())
        XCTAssertNotNil(c.saveError)

        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        XCTAssertNotNil(c.saveError)
        XCTAssertTrue(c.save())
        XCTAssertNil(c.saveError)
        let text = try String(contentsOf: SplashConfig.configURL, encoding: .utf8)
        XCTAssertFalse(text.contains("saveError"))
    }

    /// No file is a first launch (no warning); a file that exists but can't
    /// be read is not — the user is told, and the file is set aside.
    func testLoadDistinguishesMissingFromUnreadable() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        defer { SplashConfig.configURLOverride = nil }

        XCTAssertNil(SplashConfig.load().warning)

        var c = SplashConfig.default
        c.port = 8123
        try JSONEncoder().encode(c).write(to: SplashConfig.configURL)
        try FileManager.default.setAttributes([.posixPermissions: 0],
                                              ofItemAtPath: SplashConfig.configURL.path)
        let loaded = SplashConfig.load()
        XCTAssertEqual(loaded.config, .default)
        XCTAssertNotNil(loaded.warning)
        let bak = SplashConfig.configURL.deletingPathExtension()
            .appendingPathExtension("json.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: bak.path))
    }

    /// The warning must not claim the file was moved when the move failed.
    func testLoadWarningIsTruthfulWhenQuarantineFails() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755],
                                                   ofItemAtPath: dir.path)
            try? FileManager.default.removeItem(at: dir)
        }
        SplashConfig.configURLOverride = dir.appendingPathComponent(".splashmenubar.json")
        defer { SplashConfig.configURLOverride = nil }
        try "{ not json".write(to: SplashConfig.configURL, atomically: true, encoding: .utf8)
        // A read-only directory: the file stays readable but can't be moved.
        try FileManager.default.setAttributes([.posixPermissions: 0o500],
                                              ofItemAtPath: dir.path)
        let warning = try XCTUnwrap(SplashConfig.load().warning)
        XCTAssertFalse(warning.contains("was moved"), warning)
        XCTAssertTrue(FileManager.default.fileExists(atPath: SplashConfig.configURL.path))
    }

    /// The flyout's QUICK SETTINGS section has its own show/hide and chevron
    /// flags: they round-trip, a config saved before they existed opens with
    /// the section shown and expanded, and the Settings form carries the
    /// visibility both ways.
    func testQuickSettingsSectionFlagsRoundTripAndReachTheSettingsForm() throws {
        var c = SplashConfig.default
        XCTAssertTrue(c.quickSettingsShown)
        XCTAssertTrue(c.quickSettingsExpanded)
        c.quickSettingsShown = false
        c.quickSettingsExpanded = false
        let data = try JSONEncoder().encode(c)
        let back = try JSONDecoder().decode(SplashConfig.self, from: data)
        XCTAssertFalse(back.quickSettingsShown)
        XCTAssertFalse(back.quickSettingsExpanded)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "quickSettingsShown")
        json.removeValue(forKey: "quickSettingsExpanded")
        let older = try JSONDecoder().decode(
            SplashConfig.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(older.quickSettingsShown)
        XCTAssertTrue(older.quickSettingsExpanded)

        let form = SettingsModel(config: back)
        XCTAssertFalse(form.quickSettingsShown)
        XCTAssertFalse(form.asConfig.quickSettingsShown)
        form.quickSettingsShown = true
        XCTAssertTrue(form.asConfig.quickSettingsShown)
    }

    // MARK: - Extra arguments, LAN access, per-model overrides

    func testParseExtraArguments() {
        XCTAssertEqual(SplashConfig.parseExtraArguments(nil), [])
        XCTAssertEqual(SplashConfig.parseExtraArguments("   "), [])
        XCTAssertEqual(SplashConfig.parseExtraArguments("--offline --no-webui"),
                       ["--offline", "--no-webui"])
        XCTAssertEqual(SplashConfig.parseExtraArguments("  --offline   --no-webui  "),
                       ["--offline", "--no-webui"])
        // Quotes group a value with spaces; the other quote character
        // passes through inside.
        XCTAssertEqual(SplashConfig.parseExtraArguments("--chat-template-file \"my file.txt\""),
                       ["--chat-template-file", "my file.txt"])
        XCTAssertEqual(SplashConfig.parseExtraArguments("--tag 'a b\"c'"),
                       ["--tag", "a b\"c"])
        // An unterminated quote runs to the end.
        XCTAssertEqual(SplashConfig.parseExtraArguments("--offline \"unclosed"),
                       ["--offline", "unclosed"])
        // A quoted run keeps its inner whitespace.
        XCTAssertEqual(SplashConfig.parseExtraArguments("--msg \"a  b\" --offline"),
                       ["--msg", "a  b", "--offline"])
    }

    func testOwnedArgumentFlags() {
        for owned in ["--model", "--port", "--api-key", "--host",
                      "--model=x", "--port=1", "--host=0.0.0.0"] {
            XCTAssertTrue(SplashConfig.isOwnedArgumentFlag(owned), owned)
        }
        // --model-dir and --hostname are not the app's flags: the
        // comparison is exact, not a prefix.
        for free in ["--offline", "--no-webui", "--queue-size", "64",
                     "--hostname", "--hostx", "--model-dir", ""] {
            XCTAssertFalse(SplashConfig.isOwnedArgumentFlag(free), free)
        }
    }

    func testAllowedHostNames() {
        XCTAssertEqual(SplashConfig.allowedHostNames(nil), [])
        XCTAssertEqual(SplashConfig.allowedHostNames(""), [])
        XCTAssertEqual(SplashConfig.allowedHostNames("  "), [])
        XCTAssertEqual(SplashConfig.allowedHostNames("a.local,b.local"),
                       ["a.local", "b.local"])
        XCTAssertEqual(SplashConfig.allowedHostNames(" a.local , b.local "),
                       ["a.local", "b.local"])
        XCTAssertEqual(SplashConfig.allowedHostNames("a.local b.local"),
                       ["a.local", "b.local"])
        XCTAssertEqual(SplashConfig.allowedHostNames("a.local,,b.local,"),
                       ["a.local", "b.local"])
    }

    func testServeArgumentsLANAndAllowedHosts() throws {
        var c = SplashConfig.default
        let plain = c.serveArguments(launchVersion: "1.9.3")
        XCTAssertFalse(plain.contains("--host"))
        XCTAssertFalse(plain.contains("--allowed-host"))
        c.lanAccess = true
        c.allowedHosts = "mymac.local, other.local"
        let args = c.serveArguments(launchVersion: "1.9.3")
        let hostIdx = try XCTUnwrap(args.firstIndex(of: "--host"))
        XCTAssertEqual(args[hostIdx + 1], "0.0.0.0")
        let allowed = args.enumerated()
            .filter { $0.element == "--allowed-host" }
            .map { args[$0.offset + 1] }
        XCTAssertEqual(allowed, ["mymac.local", "other.local"])
        // The network options travel with the port.
        let portIdx = try XCTUnwrap(args.firstIndex(of: "--port"))
        XCTAssertEqual(args[portIdx + 2], "--host")
    }

    func testServeArgumentsExtraArgsAppendAndDropOwnedFlags() throws {
        var c = SplashConfig.default
        c.extraArgs = ("--model EVIL --port 9999 --api-key KKEY --host HH.HH.HH.HH "
                       + "--offline --queue-size 64")
        let args = c.serveArguments(launchVersion: "1.9.3")
        // The owned flags never pass from the field, in any spelling…
        XCTAssertEqual(args.filter { $0 == "--model" }.count, 1)
        XCTAssertEqual(args.filter { $0 == "--port" }.count, 1)
        XCTAssertFalse(args.contains("--api-key"))
        XCTAssertFalse(args.contains("--host"))
        // …and neither do their values: a value left standing would be
        // a stray positional argument splash refuses.
        for stray in ["EVIL", "9999", "KKEY", "HH.HH.HH.HH"] {
            XCTAssertFalse(args.contains(stray), stray)
        }
        // The `--flag=value` spelling carries its own value, and a free
        // flag after an owned one is not eaten with it.
        var v = SplashConfig.default
        v.extraArgs = "--model=EVIL2 --offline"
        let args2 = v.serveArguments(launchVersion: "1.9.3")
        XCTAssertFalse(args2.contains("EVIL2"))
        XCTAssertEqual(Array(args2.suffix(1)), ["--offline"])
        // …the free ones do, last and in order.
        XCTAssertEqual(Array(args.suffix(3)), ["--offline", "--queue-size", "64"])
    }

    func testLegacyFileMovesItsValuesUnderTheModel() throws {
        let json: [String: Any] = [
            "model": "owner/repo:V", "port": 8000,
            "draftModel": "draft-x", "lora": "/tmp/lora-x",
            "extraArgs": "--offline",
        ]
        // The decode stays faithful; the migration is load()'s step.
        let decoded = try JSONDecoder().decode(SplashConfig.self,
                                               from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(decoded.modelOverrides.isEmpty)
        let c = SplashConfig.migrateModelOverrides(decoded)
        // The effective values stand where they always were…
        XCTAssertEqual(c.draftModel, "draft-x")
        XCTAssertEqual(c.lora, "/tmp/lora-x")
        XCTAssertEqual(c.extraArgs, "--offline")
        // …and a copy now sits under the model they belong to, so a
        // switch away from it and back keeps them.
        let moved = try XCTUnwrap(c.modelOverrides["owner/repo:V"])
        XCTAssertEqual(moved.draftModel, "draft-x")
        XCTAssertEqual(moved.lora, "/tmp/lora-x")
        XCTAssertEqual(moved.extraArgs, "--offline")
        // A file that already carries the dict is not migrated over.
        let migrated = SplashConfig.migrateModelOverrides(c)
        XCTAssertEqual(migrated, c)
    }

    func testSavedOverridesStaySaved() throws {
        let json: [String: Any] = [
            "model": "a", "port": 8000,
            "draftModel": "draft-a",
            "modelOverrides": [
                "a": ["draftModel": "draft-a"],
                "b": ["lora": "/tmp/lora-b"],
            ],
        ]
        let c = try JSONDecoder().decode(SplashConfig.self,
                                         from: JSONSerialization.data(withJSONObject: json))
        // A file that already carries the dict is not migrated over.
        XCTAssertEqual(c.modelOverrides.count, 2)
        XCTAssertEqual(c.modelOverrides["a"]?.draftModel, "draft-a")
        XCTAssertEqual(c.modelOverrides["b"]?.lora, "/tmp/lora-b")
        XCTAssertNil(c.modelOverrides["b"]?.draftModel)
    }

    func testNewFieldsRoundTrip() throws {
        var c = SplashConfig.default
        c.extraArgs = "--offline"
        c.lanAccess = true
        c.allowedHosts = "a.local,b.local"
        c.modelOverrides["owner/repo:V"] = SplashConfig.ModelOverride(draftModel: "d",
                                                                      lora: "/l",
                                                                      extraArgs: "--offline")
        let back = try JSONDecoder().decode(SplashConfig.self,
                                            from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
    }

    func testWrongTypedNewFieldsReadAsDefaults() throws {
        let json: [String: Any] = [
            "model": "m", "port": 8000,
            "extraArgs": 5,               // Wrong type: none.
            "lanAccess": "yes",           // Not a bool: off.
            "allowedHosts": ["a"],        // Not a string: none.
            "modelOverrides": ["x": 5],   // A bad entry: the dict reads as empty.
        ]
        let c = try JSONDecoder().decode(SplashConfig.self,
                                         from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(c.extraArgs)
        XCTAssertFalse(c.lanAccess)
        XCTAssertNil(c.allowedHosts)
        XCTAssertEqual(c.modelOverrides, [:])
    }

    func testSetModelOverrideStoresAndDrops() {
        var c = SplashConfig.default
        c.setModelOverride(SplashConfig.ModelOverride(draftModel: "d"), for: "m1")
        XCTAssertEqual(c.modelOverrides["m1"]?.draftModel, "d")
        // An all-blank override is dropped, not stored.
        c.setModelOverride(SplashConfig.ModelOverride(), for: "m1")
        XCTAssertNil(c.modelOverrides["m1"])
        c.setModelOverride(nil, for: "m2")
        XCTAssertNil(c.modelOverrides["m2"])
    }
}
