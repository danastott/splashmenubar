import AppKit
import XCTest
@testable import SplashMenuBar

/// The Settings Save serve-option comparison: the cache-derived
/// `--revision` value ("Pin model version" reads it live from the Hugging
/// Face cache) must not read as a user change, while the pin toggle — the
/// flag's presence or absence — must. Plus the deferred re-evaluation of
/// a Save made while the launch version is still unresolved, and the
/// update-check seams: a result fetched while the check is on must not
/// land after the user turned it off.
final class AppDelegateServeArgsTests: XCTestCase {
    func testIdenticalListsAreUnchanged() {
        let args = ["splash", "serve", "--model", "o/r:V", "--port", "8080"]
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(args, args))
    }

    func testCacheDriftAloneIsNotAChange() {
        // The cache gained (or lost) a commit between the two reads: the
        // revision value differs, nothing the user edited does. Saving a
        // theme-only change must not restart the server over this.
        let current = ["splash", "serve", "--model", "o/r:V", "--revision", "aaaa1111"]
        let saved = ["splash", "serve", "--model", "o/r:V", "--revision", "bbbb2222"]
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(saved, current))
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(current, saved))
    }

    func testPinToggleIsAChange() {
        // The flag's presence still counts: toggling "Pin model version"
        // is a real serve-option change.
        let pinned = ["splash", "serve", "--model", "m", "--revision", "aaaa1111"]
        let unpinned = ["splash", "serve", "--model", "m"]
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(pinned, unpinned))
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(unpinned, pinned))
    }

    func testUserEditsStillCount() {
        let a = ["splash", "serve", "--max-memory", "8"]
        let b = ["splash", "serve", "--max-memory", "16"]
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(b, a))
        // An edit alongside cache drift: still a change.
        let drifted = ["splash", "serve", "--max-memory", "16", "--revision", "cccc3333"]
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(drifted, a))
    }

    func testStrippingKeepsEverythingElse() {
        XCTAssertEqual(
            AppDelegate.serveArgumentsIgnoringRevisionValue(
                ["splash", "serve", "--model", "m", "--revision", "abc"]),
            ["splash", "serve", "--model", "m", "--revision"])
        // No pair: untouched.
        XCTAssertEqual(
            AppDelegate.serveArgumentsIgnoringRevisionValue(["splash", "serve"]),
            ["splash", "serve"])
        // A flag without a value (serveArguments never produces one):
        // untouched rather than out of range.
        XCTAssertEqual(
            AppDelegate.serveArgumentsIgnoringRevisionValue(["serve", "--revision"]),
            ["serve", "--revision"])
    }

    /// A Save made while the launch version is unresolved compares the
    /// serve arguments without the version-gated flags, so a change
    /// confined to one of them reads as "no change" — unless
    /// `gatedOptionsDiffer` names it for the deferred re-check. Each row is
    /// a flag that is invisible without a version and passed on a current
    /// splash; every one must be named.
    func testGatedOptionsDifferNamesEveryFlagTheUnresolvedVersionHides() {
        let rows: [(String, (inout SplashConfig) -> Void)] = [
            ("strictThinkingMode", { $0.strictThinkingMode = .auto }),
            ("pleFileCacheMode", { $0.pleFileCacheMode = .auto }),
            ("expertFileCache", { $0.expertFileCache = true }),
            ("draftModel", { $0.draftModel = "owner/draft" }),
            ("gpuShare", { $0.gpuShare = 80 }),
            ("lora", { $0.lora = "/tmp/adapter" }),
            ("shutdownTimeout", { $0.shutdownTimeout = 0 }),
            ("decodeGap", { $0.decodeGap = 600 }),
            ("thinkingTokenBudget", { $0.thinkingTokenBudget = 4096 })
        ]
        func expectNamed(_ name: String, _ from: SplashConfig, _ to: SplashConfig) {
            XCTAssertEqual(from.serveArguments(launchVersion: nil),
                           to.serveArguments(launchVersion: nil),
                           "\(name) should be invisible without a version")
            XCTAssertNotEqual(from.serveArguments(launchVersion: "1.9.3"),
                              to.serveArguments(launchVersion: "1.9.3"),
                              "\(name) should be passed on 1.9.3")
            XCTAssertTrue(AppDelegate.gatedOptionsDiffer(from, to), name)
        }
        let base = SplashConfig.default
        for (name, change) in rows {
            var changed = base
            change(&changed)
            expectNamed(name, base, changed)
        }
        // Two flags hide a change only from a non-default starting point:
        // the concurrency cap is 8 until 1.9.0, so 12 → 20 reads the same
        // without a version, and the q4 KV format passes only for a Muse
        // Glimmer model on 1.9.1+.
        var twelve = base
        twelve.maxConcurrentRequests = 12
        var twenty = base
        twenty.maxConcurrentRequests = 20
        expectNamed("maxConcurrentRequests", twelve, twenty)
        var glimmer = base
        glimmer.model = "owner/Muse-Glimmer-1.5-GGUF:Q4"
        XCTAssertTrue(SplashModels.takesQ4KV(glimmer.model))
        var q4 = glimmer
        q4.kvFormat = "q4_gs32_zpf16"
        expectNamed("kvFormat", glimmer, q4)
        XCTAssertFalse(AppDelegate.gatedOptionsDiffer(base, base))
    }

    /// The splash 1.8.1 flags join the comparison on the versions that
    /// know them: a mode change passes a new flag there, so it reads as a
    /// change — and a setting the launch version doesn't support passes
    /// nothing on either side, so it never reads as a spurious one.
    func testGatedFlagsParticipateInComparison() {
        let base = SplashConfig.default
        var off = base
        off.strictThinkingMode = .off
        var auto = base
        auto.strictThinkingMode = .auto
        var on = base
        on.strictThinkingMode = .on

        // On 1.8.1 the mode passes its value: a change reads as a change.
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(
            auto.serveArguments(launchVersion: "1.8.1"),
            off.serveArguments(launchVersion: "1.8.1")))
        // On 1.8.0 — or an unknown version — neither passes the flag: no
        // spurious change.
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            auto.serveArguments(launchVersion: "1.8.0"),
            off.serveArguments(launchVersion: "1.8.0")))
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            auto.serveArguments(launchVersion: nil),
            off.serveArguments(launchVersion: nil)))
        // Bare --strict-thinking (on) passes on every version, so toggling
        // it is a change even where the version is unknown.
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(
            on.serveArguments(launchVersion: nil),
            off.serveArguments(launchVersion: nil)))
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(
            on.serveArguments(launchVersion: "1.7.8"),
            off.serveArguments(launchVersion: "1.7.8")))

        // --gpu-share: 100 (the server's default) never passes; a share
        // below it does, on 1.8.1+ only.
        var full = base
        full.gpuShare = 100
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            full.serveArguments(launchVersion: "1.8.1"),
            base.serveArguments(launchVersion: "1.8.1")))
        var balanced = base
        balanced.gpuShare = 75
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(
            balanced.serveArguments(launchVersion: "1.8.1"),
            base.serveArguments(launchVersion: "1.8.1")))
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            balanced.serveArguments(launchVersion: "1.8.0"),
            base.serveArguments(launchVersion: "1.8.0")))

        // --lora: 1.8.1+ only.
        var lora = base
        lora.lora = "/tmp/lora"
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(
            lora.serveArguments(launchVersion: "1.8.1"),
            base.serveArguments(launchVersion: "1.8.1")))
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            lora.serveArguments(launchVersion: "1.8.0"),
            base.serveArguments(launchVersion: "1.8.0")))
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            lora.serveArguments(launchVersion: nil),
            base.serveArguments(launchVersion: nil)))

        // --thinking-token-budget (splash 1.7.2+): the flag only passes on
        // the versions that know it, so a change reads as one there and as
        // nothing on an older or unknown version.
        var budget = base
        budget.thinkingTokenBudget = 8192
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(
            budget.serveArguments(launchVersion: "1.7.2"),
            base.serveArguments(launchVersion: "1.7.2")))
        XCTAssertTrue(AppDelegate.serveArgumentsChangedBeyondRevision(
            budget.serveArguments(launchVersion: "1.9.3"),
            base.serveArguments(launchVersion: "1.9.3")))
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            budget.serveArguments(launchVersion: "1.7.1"),
            base.serveArguments(launchVersion: "1.7.1")))
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            budget.serveArguments(launchVersion: nil),
            base.serveArguments(launchVersion: nil)))
        // 0 and a negative mean no cap, which nil already says: no flag, so
        // no change either.
        var zero = base
        zero.thinkingTokenBudget = 0
        XCTAssertFalse(AppDelegate.serveArgumentsChangedBeyondRevision(
            zero.serveArguments(launchVersion: "1.9.3"),
            base.serveArguments(launchVersion: "1.9.3")))
    }

    // MARK: - Deferred gated-flag re-evaluation

    /// A fake DMG-install Splash.app — no CLI on the search path, so the
    /// machine's real splash can never be launched: its "python", the child
    /// `serveLaunch` runs, appends its pid and command line to `argsLog`
    /// and execs into a long sleep. The bundle reports 1.8.1, so every
    /// resolved launch passes the 1.8.1 flags its config asks for. The
    /// app's config file holds an unused high port: the restart's port
    /// scans never come near a real server.
    private var root: URL!
    private var argsLog: URL!

    override func setUpWithError() throws {
        // The API key lives in the Keychain in production; these tests
        // build delegates and forms that read an empty in-memory one,
        // never the real store.
        APIKeyStore.override = .some(nil)
        // applySettings ends in dismissSettings, which reads NSApp.keyWindow:
        // the bare test host has no NSApplication until one is instantiated.
        _ = NSApplication.shared
        root = URL(fileURLWithPath: NSTemporaryDirectory()
            + "splashmenubar-recheck-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        argsLog = root.appendingPathComponent("args.log")
        let contents = root.appendingPathComponent("Splash.app/Contents")
        let stack = contents.appendingPathComponent("Resources/splash")
        try FileManager.default.createDirectory(
            at: stack.appendingPathComponent("install"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: stack.appendingPathComponent("python/bin"), withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "ai.inco.splash",
                               "CFBundleShortVersionString": "1.8.1"],
            format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        try #"{"version": "1.8.1"}"#.write(
            to: stack.appendingPathComponent("release.json"),
            atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(to: stack.appendingPathComponent("install/launcher.py"),
                                atomically: true, encoding: .utf8)
        let python = stack.appendingPathComponent("python/bin/python3")
        try """
        #!/bin/sh
        echo "$$ $*" >> "\(argsLog.path)"
        exec sleep 60
        """.write(to: python, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: python.path)
        SplashInstaller.appBundleRoots = [root]
        // An empty PATH directory: no CLI — the launch runs the bundle's
        // own interpreter, and `installedVersion()` reads the bundle's
        // release.json (no subprocess).
        let empty = root.appendingPathComponent("empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        SplashInstaller.searchPathOverride = [empty.path]
        let cfg = root.appendingPathComponent("cfg")
        try FileManager.default.createDirectory(at: cfg, withIntermediateDirectories: true)
        SplashConfig.configURLOverride = cfg.appendingPathComponent(".splashmenubar.json")
        try JSONSerialization.data(
            withJSONObject: ["model": "owner/repo:V", "port": 45_991]
        ).write(to: SplashConfig.configURL)
    }

    override func tearDown() {
        // The recorded children: the wrapper exec'd into sleep, so the
        // recorded pid is the whole child.
        if let log = try? String(contentsOf: argsLog, encoding: .utf8) {
            for line in log.split(separator: "\n") {
                let head = String(line.split(separator: " ").first ?? "")
                if let pid = Int(head) {
                    kill(pid_t(pid), SIGKILL)
                }
            }
        }
        SplashInstaller.appBundleRoots = nil
        SplashInstaller.searchPathOverride = nil
        APIKeyStore.override = nil
        SplashConfig.configURLOverride = nil
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    /// Keeps the main run loop running: the test thread IS the main
    /// thread, and without this the queued main-queue work — the launch and
    /// restart hops, the deferred decision — never runs.
    private func runLoopFor(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default,
                             before: min(deadline, Date().addingTimeInterval(0.05)))
        }
    }

    /// Spins the run loop until `block` returns true; false on timeout.
    @discardableResult
    private func spinUntil(timeout: TimeInterval = 15, _ block: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if block() { return true }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return block()
    }

    /// The command lines the fake children were launched with, one per
    /// line: "<pid> <arguments>".
    private var launchedArgs: [String] {
        (try? String(contentsOf: argsLog, encoding: .utf8))?
            .split(separator: "\n").map(String.init) ?? []
    }

    /// The config the base file loads, plus a serve change the version
    /// can't gate: applying it starts the child immediately.
    private func startingConfig() -> SplashConfig {
        var c = SplashConfig.default
        c.model = "owner/repo:V"
        c.port = 45_991
        c.maxMemory = "8G"
        return c
    }

    /// A gated-only Save made while the launch version is unresolved (the
    /// delegate never ran its initial lookup) defers its restart decision:
    /// once the version resolves — the bundle's 1.8.1 — the comparison
    /// runs against it, the gated flags now differ, and the child
    /// restarts with them.
    func testGatedSaveRestartsOnceVersionResolves() throws {
        let delegate = AppDelegate()
        var first = startingConfig()
        delegate.applySettings(first)
        XCTAssertTrue(spinUntil { self.launchedArgs.count >= 1 },
                      "the first child never launched")

        var gated = first
        gated.gpuShare = 75
        delegate.applySettings(gated)
        XCTAssertTrue(spinUntil {
            self.launchedArgs.contains { $0.contains("--gpu-share 75") }
        }, "the deferred re-evaluation never restarted the child with "
            + "the resolved version's flags")
        XCTAssertEqual(self.launchedArgs.count, 2,
                       "exactly one deferred restart should have happened")
    }

    /// …and the deferred decision doesn't fire spuriously: gpuShare 100 is
    /// the server's default — the flag never passes — so the resolved-
    /// version comparison still finds no change, and the running child is
    /// left alone.
    func testGatedSaveWithoutFlagChangeDoesNotRestart() throws {
        let delegate = AppDelegate()
        var first = startingConfig()
        delegate.applySettings(first)
        XCTAssertTrue(spinUntil { self.launchedArgs.count >= 1 },
                      "the first child never launched")
        let childPID = Int(String(self.launchedArgs[0].split(separator: " ").first ?? ""))

        var gated = first
        gated.gpuShare = 100
        delegate.applySettings(gated)
        // The probe is a local file read: a (wrongly) deferred restart
        // would show up well within this window.
        runLoopFor(4)
        XCTAssertEqual(self.launchedArgs.count, 1,
                       "the deferred decision restarted the child over a "
                       + "setting that passes no flag")
        if let childPID {
            XCTAssertEqual(kill(pid_t(childPID), 0), 0,
                           "the original child must still be running")
        }
    }

    /// A deferred decision can't fire on state it didn't account for: a
    /// newer Save supersedes it — the config moved on — even when the
    /// newer Save's own immediate restart happens first.
    func testSupersedingSaveCancelsTheDeferredRestart() throws {
        let delegate = AppDelegate()
        var first = startingConfig()
        delegate.applySettings(first)
        XCTAssertTrue(spinUntil { self.launchedArgs.count >= 1 },
                      "the first child never launched")

        // A gated-only Save defers its decision (the version is
        // unresolved)…
        var gated = first
        gated.gpuShare = 75
        delegate.applySettings(gated)
        // …but a newer Save lands before the deferred decision can run:
        // it changes the model — a serve change the version can't gate —
        // and restarts immediately.
        var newer = first
        newer.model = "owner2/repo2:V2"
        delegate.applySettings(newer)
        XCTAssertTrue(spinUntil {
            self.launchedArgs.count >= 2
                && self.launchedArgs[1].contains("owner2/repo2:V2")
        }, "the superseding Save never restarted the child")
        // Any late fire of the superseded decision would restart here.
        runLoopFor(2)
        XCTAssertEqual(self.launchedArgs.count, 2,
                       "the superseded deferred decision fired anyway")
        XCTAssertFalse(self.launchedArgs[1].contains("--gpu-share"),
                       "the superseded gated change leaked into the restart")
    }

    // MARK: - Update-check seams

    /// A fetched release 99.9.9 — newer than any plausible host version,
    /// so the store reads it as an update everywhere — with the DMG asset
    /// `dmgName` stands for.
    private func fetchedRelease(dmgName: String) -> GitHubRelease {
        GitHubRelease(
            version: "99.9.9",
            assets: [DmgAsset(name: dmgName,
                              url: URL(string: "https://example.com/x.dmg")!,
                              size: 1, sha256: nil)],
            checksumsURL: nil)
    }

    /// Turning the check off while a splash fetch is in flight: the
    /// Settings save clears the cards, and the seam — which rechecks the
    /// setting after the fetches — must not write the stale result back.
    func testSplashUpdateSeamStaysClearWhenCheckOff() throws {
        try #"{"model":"m","port":1,"checkForUpdates":false}"#
            .write(to: SplashConfig.configURL, atomically: true, encoding: .utf8)
        let delegate = AppDelegate()
        delegate.applySplashUpdateCheck(
            installed: "1.8.0",
            release: fetchedRelease(dmgName: "Splash-99.9.9.dmg"))
        XCTAssertNil(delegate.store.latestVersion, "the card must stay cleared")
        XCTAssertNil(delegate.store.latestDmgAsset)
        XCTAssertNil(delegate.store.installedVersion)
    }

    /// …and the positive path: with the check on, the fetched release
    /// lands in the store.
    func testSplashUpdateSeamStoresWhenCheckOn() throws {
        // setUp's config file carries no checkForUpdates: the default, on.
        let delegate = AppDelegate()
        delegate.applySplashUpdateCheck(
            installed: "1.8.0",
            release: fetchedRelease(dmgName: "Splash-99.9.9.dmg"))
        XCTAssertEqual(delegate.store.installedVersion, "1.8.0")
        XCTAssertEqual(delegate.store.latestVersion, "99.9.9")
        XCTAssertEqual(delegate.store.latestDmgAsset?.name, "Splash-99.9.9.dmg")
    }

    /// Turning the check off while an app fetch is in flight: the stale
    /// result must not write the cards back — and must not post the update
    /// banner either. The notified-version key is written just before the
    /// banner posts, so it stays unwritten; with the check on it would be
    /// written for a release newer than the running version.
    func testAppUpdateSeamStaysClearAndQuietWhenCheckOff() throws {
        try #"{"model":"m","port":1,"checkForUpdates":false}"#
            .write(to: SplashConfig.configURL, atomically: true, encoding: .utf8)
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: AppDelegate.appUpdateNotifiedKey)
        defer { defaults.removeObject(forKey: AppDelegate.appUpdateNotifiedKey) }
        let delegate = AppDelegate()
        delegate.applyAppUpdateCheck(
            release: fetchedRelease(dmgName: "SplashMenuBar-99.9.9.dmg"),
            isBrewInstalled: false)
        XCTAssertNil(delegate.store.appLatestVersion, "the card must stay cleared")
        XCTAssertNil(delegate.store.appLatestDmg)
        XCTAssertNil(delegate.store.appInstalledVersion)
        XCTAssertNil(delegate.store.appInstallIsBrew)
        XCTAssertNil(defaults.string(forKey: AppDelegate.appUpdateNotifiedKey),
                     "a stale result must not notify")
    }

    /// …and the positive path: with the check on, the fetched release
    /// lands in the store. This version is pre-marked as notified, so the
    /// banner the seam would post stays suppressed.
    func testAppUpdateSeamStoresWhenCheckOn() throws {
        let defaults = UserDefaults.standard
        defaults.set("99.9.9", forKey: AppDelegate.appUpdateNotifiedKey)
        defer { defaults.removeObject(forKey: AppDelegate.appUpdateNotifiedKey) }
        let delegate = AppDelegate()
        delegate.applyAppUpdateCheck(
            release: fetchedRelease(dmgName: "SplashMenuBar-99.9.9.dmg"),
            isBrewInstalled: true)
        XCTAssertEqual(delegate.store.appLatestVersion, "99.9.9")
        XCTAssertEqual(delegate.store.appLatestDmg?.name, "SplashMenuBar-99.9.9.dmg")
        XCTAssertEqual(delegate.store.appInstallIsBrew, true)
        XCTAssertEqual(delegate.store.appInstalledVersion, AppUpdater.currentVersion)
    }
}
