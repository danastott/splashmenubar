import XCTest
@testable import SplashMenuBar

final class SplashProcessTests: XCTestCase {
    /// LAN access without a key would serve plain HTTP unauthenticated
    /// on the network: the launch guard drops the `--host` pair rather
    /// than start unprotected.
    func testDroppingLANWithoutKey() {
        let args = ["splash", "serve", "--model", "m", "--port", "8000",
                    "--host", "0.0.0.0", "--offline"]
        // A key present: the exposure stands.
        XCTAssertEqual(SplashProcess.droppingLANWithoutKey(args, lanAccess: true,
                                                           hasKey: true), args)
        // No LAN access: nothing to drop.
        XCTAssertEqual(SplashProcess.droppingLANWithoutKey(args, lanAccess: false,
                                                           hasKey: false), args)
        // LAN without a key: the --host pair goes, the rest stays.
        XCTAssertEqual(SplashProcess.droppingLANWithoutKey(args, lanAccess: true,
                                                           hasKey: false),
                       ["splash", "serve", "--model", "m", "--port", "8000",
                        "--offline"])
        // No --host to drop: unchanged.
        XCTAssertEqual(SplashProcess.droppingLANWithoutKey(["splash", "serve"],
                                                           lanAccess: true,
                                                           hasKey: false),
                       ["splash", "serve"])
    }
    /// A fake splash install: `bin/splash` answers `--version`, and a real
    /// long-running executable sits deep inside the install, where splash's
    /// server process runs from (a Cellar's bundled python, a venv, …).
    private var prefix: String!
    private var serverExecutable: String!
    private var serverProc: Process?
    /// A long-running process whose command line matches splash's server
    /// (…/engine/splash with a --port), for the serve-record tests.
    private var engineSplashProc: Process?
    private var engineExecutable: String!

    override func setUpWithError() throws {
        // The API key lives in the Keychain in production; these tests
        // read an empty in-memory one, never the real store.
        APIKeyStore.override = .some(nil)
        prefix = NSTemporaryDirectory()
            + "splashmenubar-test-\(UUID().uuidString)"
        try FileManager.default.createDirectory(
            atPath: (prefix as NSString).appendingPathComponent("bin"),
            withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            atPath: (prefix as NSString).appendingPathComponent("libexec/python/bin"),
            withIntermediateDirectories: true)
        let script = "#!/bin/sh\necho \"Splash 9.9.9\"\n"
        try script.write(
            toFile: (prefix as NSString).appendingPathComponent("bin/splash"),
            atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: (prefix as NSString).appendingPathComponent("bin/splash"))
        // A real executable, so a launched process's recorded path lives
        // inside the fake install (the server's python, in splash's case).
        serverExecutable = (prefix as NSString)
            .appendingPathComponent("libexec/python/bin/python3")
        try FileManager.default.copyItem(
            atPath: "/bin/sleep", toPath: serverExecutable)
        // The copy still carries /bin/sleep's signature (whose launch
        // constraint makes AMFI SIGKILL it, sometimes after launch already
        // succeeded) and its com.apple.provenance xattr, which — combined
        // with a foreign signature — makes syspolicyd Gatekeeper-scan the
        // modified "system-derived" binary asynchronously and kill it when
        // the scan fails (e.g. the file is unlinked mid-scan). An ad-hoc
        // re-sign plus a clean xattr set turns it into plain local code.
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", serverExecutable]
        sign.standardOutput = FileHandle.nullDevice
        sign.standardError = FileHandle.nullDevice
        try? sign.run()
        sign.waitUntilExit()
        // Strip the xattrs copied from /bin/sleep (com.apple.provenance).
        let clean = Process()
        clean.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
        clean.arguments = ["-c", serverExecutable]
        clean.standardOutput = FileHandle.nullDevice
        clean.standardError = FileHandle.nullDevice
        try? clean.run()
        clean.waitUntilExit()

        let p = Process()
        p.executableURL = URL(fileURLWithPath: serverExecutable)
        p.arguments = ["300"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        serverProc = p
        try FileManager.default.createDirectory(
            atPath: (prefix as NSString).appendingPathComponent("libexec/engine"),
            withIntermediateDirectories: true)
        // A script, not a copied binary: renamed copies of Apple's signed
        // /bin/sleep are SIGKILL'd (AMFI launch constraint), sometimes
        // after the launch already succeeded. ps shows the script's path
        // as a token ending in /splash, like the real engine binary; the
        // --port argument stands in for the real server's.
        engineExecutable = (prefix as NSString)
            .appendingPathComponent("libexec/engine/splash")
        try "#!/bin/sh\nsleep 300\n".write(
            toFile: engineExecutable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: engineExecutable)
        let e = Process()
        e.executableURL = URL(fileURLWithPath: engineExecutable)
        e.arguments = ["--port", "8123", "300"]
        e.standardOutput = FileHandle.nullDevice
        e.standardError = FileHandle.nullDevice
        try e.run()
        engineSplashProc = e
    }

    override func tearDownWithError() throws {
        APIKeyStore.override = nil
        serverProc?.terminate()
        serverProc = nil
        if let e = engineSplashProc {
            // The script's sleep child: sh doesn't forward the terminate.
            if let kids = SplashProcess.runCapture(
                "/usr/bin/pgrep", ["-P", "\(e.processIdentifier)"]) {
                for kid in kids.split(separator: "\n") {
                    if let k = Int(kid) { kill(pid_t(k), SIGTERM) }
                }
            }
            e.terminate()
        }
        engineSplashProc = nil
        try? FileManager.default.removeItem(atPath: prefix)
    }

    private var serverPID: pid_t {
        pid_t(serverProc!.processIdentifier)
    }

    /// Builds the fake DMG-install Splash.app the crash tests launch from:
    /// everything `appBundle()` validates is present, and the CLI path stays
    /// off (an empty search path), so the machine's real splash can never be
    /// launched. The bundled "python" — the wrapper `serveLaunch` runs as the
    /// child — runs `pythonScript`.
    private func makeFakeSplashBundle(pythonScript: String) throws {
        let empty = (prefix as NSString).appendingPathComponent("empty")
        try FileManager.default.createDirectory(atPath: empty,
                                                withIntermediateDirectories: true)
        SplashInstaller.searchPathOverride = [empty]

        let contents = (prefix as NSString).appendingPathComponent("Splash.app/Contents")
        try FileManager.default.createDirectory(atPath: contents,
                                                withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleIdentifier": "ai.inco.splash",
                               "CFBundleShortVersionString": "1.7.6"],
            format: .xml, options: 0)
        try plist.write(to: URL(fileURLWithPath: contents)
            .appendingPathComponent("Info.plist"))
        let stack = contents + "/Resources/splash"
        try FileManager.default.createDirectory(
            atPath: stack + "/install", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            atPath: stack + "/python/bin", withIntermediateDirectories: true)
        try "{}".write(toFile: stack + "/release.json",
                       atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(toFile: stack + "/install/launcher.py",
                                atomically: true, encoding: .utf8)
        let python = stack + "/python/bin/python3"
        try pythonScript.write(toFile: python,
                               atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: python)
        SplashInstaller.appBundleRoots = [URL(fileURLWithPath: prefix)]
    }

    /// A fake DMG-install Splash.app whose bundled python exits 7:
    /// `serveLaunch` runs it as the child, and its unexpected exit is the
    /// crash under test.
    private func useCrashingFakeInstall() throws {
        try makeFakeSplashBundle(pythonScript: "#!/bin/sh\nexit 7\n")
    }

    /// A fake DMG-install Splash.app whose wrapper records its own pid and
    /// its engine child's pid, spawns the engine (the engineExecutable
    /// fixture, a splash command line), then waits — alive until the test
    /// kills it. The unexpected-exit orphan scenario: the engine outlives
    /// the wrapper and is reparented to launchd.
    private func useOrphaningFakeInstall() throws {
        // `prefix` and `engineExecutable` are implicitly-unwrapped optionals:
        // interpolating one directly embeds `Optional("…")` in the script
        // instead of the path, so unwrap them into plain Strings first.
        let wrapperPIDFile = (prefix as NSString).appendingPathComponent("wrapper.pid")
        let enginePIDFile = (prefix as NSString).appendingPathComponent("engine.pid")
        let engine = engineExecutable!
        let script = "#!/bin/sh\n"
            + "echo $$ > \"\(wrapperPIDFile)\"\n"
            + "\"\(engine)\" --port 8123 300 &\n"
            + "echo $! > \"\(enginePIDFile)\"\n"
            + "wait\n"
        try makeFakeSplashBundle(pythonScript: script)
    }

    /// A fake DMG-install Splash.app whose wrapper spawns a wide tree of
    /// leaf children and then waits: gives the stop test a child with a
    /// known, non-trivial descendant tree to sweep.
    private func useWideTreeFakeInstall() throws {
        // Unwrap the implicitly-unwrapped `prefix` (see useOrphaningFakeInstall).
        let wrapperPIDFile = (prefix as NSString).appendingPathComponent("wrapper.pid")
        let script = "#!/bin/sh\n"
            + "echo $$ > \"\(wrapperPIDFile)\"\n"
            + "i=0\n"
            + "while [ $i -lt 20 ]; do\n"
            + "    sleep 300 &\n"
            + "    i=$((i+1))\n"
            + "done\n"
            + "wait\n"
        try makeFakeSplashBundle(pythonScript: script)
    }

    /// Waits for the fake install's wrapper to write a pid file, and returns
    /// the pid it names. Polls on the main run loop — start()'s spawn runs
    /// there (it resolves the launch version off the main thread first),
    /// and the test thread IS the main thread — so the test never races the
    /// wrapper's startup.
    private func waitForPIDFile(_ name: String,
                                timeout: TimeInterval = 10) throws -> pid_t {
        let path = (prefix as NSString).appendingPathComponent(name)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let s = try? String(contentsOfFile: path, encoding: .utf8),
               let pid = pid_t(s.trimmingCharacters(in: .whitespacesAndNewlines)) {
                return pid
            }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        throw NSError(domain: "SplashProcessTests", code: 1,
                      userInfo: [NSLocalizedDescriptionKey:
                          "the fake install's wrapper never wrote \(name)"])
    }

    /// The direct children of `pid` (best effort; used for test cleanup).
    private func childPIDs(of pid: pid_t) -> [pid_t] {
        guard let out = SplashProcess.runCapture("/usr/bin/pgrep", ["-P", "\(pid)"])
        else { return [] }
        return out.split(separator: "\n").compactMap {
            pid_t($0.trimmingCharacters(in: .whitespaces))
        }
    }

    /// Waits until `pid` has at least `count` direct children, so a test can
    /// rely on the tree it is about to measure being fully built. Returns
    /// the children found (fewer than `count` if the timeout hit first).
    private func waitForChildCount(of pid: pid_t, count: Int,
                                   timeout: TimeInterval = 10) -> [pid_t] {
        let deadline = Date().addingTimeInterval(timeout)
        var kids: [pid_t] = []
        while Date() < deadline {
            kids = childPIDs(of: pid)
            if kids.count >= count { return kids }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return kids
    }

    /// The crash banner (AppDelegate.onState) checks `autoRestartScheduled`
    /// as `.crashed` is delivered — setState fires onState synchronously.
    /// The restart token must be set BEFORE `setState(.crashed)`, or every
    /// crash falsely notifies "the server is stopped" seconds before
    /// auto-restart brings it back. (The guard was dead code: the token was
    /// set after the notification had already fired.)
    func testAutoRestartTokenSetBeforeCrashState() throws {
        try useCrashingFakeInstall()
        defer {
            SplashInstaller.searchPathOverride = nil
            SplashInstaller.appBundleRoots = nil
        }
        var config = SplashConfig.default
        config.autoRestart = true
        config.port = 45_987        // unused: the restart's port probe finds nothing

        let proc = SplashProcess()
        var scheduledAtCrash: Bool?
        let crashed = expectation(description: ".crashed delivered")
        proc.onState = { state in
            if case .crashed = state {
                scheduledAtCrash = proc.autoRestartScheduled
                crashed.fulfill()
            }
        }
        proc.start(config)
        wait(for: [crashed], timeout: 10)
        // Cancel the pending 2 s restart before it fires.
        proc.stop()
        XCTAssertEqual(scheduledAtCrash, true,
                       ("auto-restart must be scheduled before .crashed is "
                        + "delivered, or the crash banner fires for a server "
                        + "that is about to restart"))
    }

    /// …and the flip side: with auto-restart off nothing is scheduled, so
    /// the crash banner is right to fire.
    func testNoAutoRestartScheduledWhenDisabled() throws {
        try useCrashingFakeInstall()
        defer {
            SplashInstaller.searchPathOverride = nil
            SplashInstaller.appBundleRoots = nil
        }
        var config = SplashConfig.default
        config.autoRestart = false
        config.port = 45_986

        let proc = SplashProcess()
        var scheduledAtCrash: Bool?
        let crashed = expectation(description: ".crashed delivered")
        proc.onState = { state in
            if case .crashed = state {
                scheduledAtCrash = proc.autoRestartScheduled
                crashed.fulfill()
            }
        }
        proc.start(config)
        wait(for: [crashed], timeout: 10)
        XCTAssertEqual(scheduledAtCrash, false,
                       ("nothing may be scheduled when auto-restart is off — "
                        + "the crash banner is the user's only signal then"))
        // No token, no pending restart, and the child is already gone:
        // nothing to clean up.
    }

    /// M1: an unexpected wrapper exit must not orphan the engine. The
    /// periodic sweep records the engine while the wrapper still owns it;
    /// when the wrapper then dies unexpectedly, the engine — reparented to
    /// launchd, invisible to `pgrep -P`, the port probe, and the serve
    /// record alike — is killed from that snapshot, before anything spawns
    /// a replacement behind it (which would double GPU/RAM).
    func testUnexpectedExitKillsRecordedEngineTree() throws {
        try useOrphaningFakeInstall()
        defer {
            SplashInstaller.searchPathOverride = nil
            SplashInstaller.appBundleRoots = nil
        }
        var config = SplashConfig.default
        config.autoRestart = false   // isolate the orphan kill from the restart path
        config.port = 45_985         // nothing listens here

        let proc = SplashProcess()
        let crashed = expectation(description: ".crashed delivered")
        proc.onState = { state in
            if case .crashed = state { crashed.fulfill() }
        }
        proc.start(config)

        let wrapperPID = try waitForPIDFile("wrapper.pid")
        var capturedEnginePID: pid_t?
        var engineKids: [pid_t] = []
        defer {
            // Best effort: the wrapper (if the test failed before the
            // crash), the engine (if the kill never landed), and the
            // engine's `sleep` grandchildren — orphaned once it dies and
            // not splash processes, so nothing else reaps them.
            kill(wrapperPID, SIGKILL)
            if let e = capturedEnginePID {
                kill(e, SIGTERM)
                for kid in engineKids { kill(kid, SIGTERM) }
            }
        }
        capturedEnginePID = try waitForPIDFile("engine.pid")
        let enginePID = capturedEnginePID!

        // What the 25 s timer does in production: record the engine while
        // the wrapper still owns it.
        proc.sweepEngineTree()
        XCTAssertTrue(proc.recordedEngineTree.contains(enginePID),
                      "the sweep must record the engine while the wrapper is alive")
        // Capture the engine's children now that it is definitely up.
        engineKids = childPIDs(of: enginePID)

        // The wrapper dies unexpectedly (SIGKILL — the crash the finding
        // describes). Its engine is reparented to launchd: pgrep -P can no
        // longer find it, and neither the port probe nor the serve record
        // sees it either.
        XCTAssertEqual(kill(wrapperPID, SIGKILL), 0)
        wait(for: [crashed], timeout: 10)

        // The unexpected-exit path kills the recorded tree: the engine is
        // gone even though nothing could find it after the reparent.
        var engineGone = false
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if kill(enginePID, 0) != 0 { engineGone = true; break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(engineGone,
                      "the recorded engine must be killed on the unexpected exit")
    }

    /// M2: stop() must not block the calling thread on the tree sweep. The
    /// sweep (a pgrep fork per level) runs on a utility queue and the
    /// SIGTERM only follows it there, so stop() returns while the child is
    /// still running — the menu's Stop/Restart stay responsive.
    func testStopSweepsTreeOffTheCallingThread() throws {
        try useWideTreeFakeInstall()
        defer {
            SplashInstaller.searchPathOverride = nil
            SplashInstaller.appBundleRoots = nil
        }
        var config = SplashConfig.default
        config.autoRestart = false
        config.port = 45_984         // nothing listens here

        let proc = SplashProcess()
        let stopped = expectation(description: ".stopped delivered")
        proc.onState = { state in
            if state == .stopped { stopped.fulfill() }
        }
        proc.start(config)

        let wrapperPID = try waitForPIDFile("wrapper.pid")
        // Wait for the wide tree to be fully built, so the sweep has a
        // known, non-trivial amount of work to do.
        let kids = waitForChildCount(of: wrapperPID, count: 20)
        defer {
            kill(wrapperPID, SIGKILL)
            for kid in kids { kill(kid, SIGTERM) }
        }

        // stop() returns without the tree sweep on the calling thread.
        let t0 = Date()
        proc.stop()
        let elapsed = Date().timeIntervalSince(t0)
        XCTAssertLessThan(elapsed, 0.5,
                          "stop() must not block on the tree sweep")
        // Immediately after stop() returns the sweep has not signalled the
        // child yet: the SIGTERM is queued behind the sweep on the utility
        // queue. (Margin: a microsecond-scale check against a sweep of 21
        // pgrep forks.)
        XCTAssertEqual(kill(wrapperPID, 0), 0,
                       "the child must not be signalled before the sweep runs")

        // The stop still completes: the child is terminated and reaped.
        wait(for: [stopped], timeout: 20)
        var gone = false
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if kill(wrapperPID, 0) != 0 { gone = true; break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(gone, "the stopped child must be reaped")
    }

    /// A Stop (or app-side cancel) while a crashed server waits to
    /// auto-restart and a Restart is also pending must leave nothing
    /// behind: both tokens are cancelled, so no server starts afterwards.
    /// (Restart cleared neither token, and Stop's early return for the
    /// auto-restart left the external one live — it then spawned a server
    /// the user had just stopped.)
    func testStopCancelsPendingExternalRestartAfterCrash() throws {
        try useCrashingFakeInstall()
        defer {
            SplashInstaller.searchPathOverride = nil
            SplashInstaller.appBundleRoots = nil
        }
        var config = SplashConfig.default
        config.autoRestart = true
        config.port = 45_983        // nothing listens here

        let proc = SplashProcess()
        var states: [SplashState] = []
        let crashed = expectation(description: ".crashed delivered")
        proc.onState = { state in
            states.append(state)
            if case .crashed = state { crashed.fulfill() }
        }
        proc.start(config)
        wait(for: [crashed], timeout: 10)
        XCTAssertTrue(proc.autoRestartScheduled)

        // Restart with no child of ours takes the external path (the port
        // is unused, so there is nothing to stop); the user then Stops.
        proc.restart(with: config)
        proc.stop()
        XCTAssertFalse(proc.autoRestartScheduled)
        XCTAssertEqual(proc.state, .stopped)
        let count = states.count

        // Outlast the restart's lsof probes and the auto-restart's 2 s delay.
        let deadline = Date().addingTimeInterval(3.5)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        XCTAssertEqual(states.count, count, "nothing may start after a Stop: \(states)")
        XCTAssertEqual(proc.state, .stopped)
    }

    /// A Stop whose wrapper exits must still reach the engine it left
    /// behind: the termination handler kills the recorded tree at once
    /// instead of leaving it to the 5 s+ escalation (or, when the wrapper
    /// exits during the stop's own sweep, to nothing at all).
    func testIntentionalStopKillsRecordedEngineAfterWrapperExit() throws {
        try useOrphaningFakeInstall()
        defer {
            SplashInstaller.searchPathOverride = nil
            SplashInstaller.appBundleRoots = nil
        }
        var config = SplashConfig.default
        config.autoRestart = false
        config.port = 45_982         // nothing listens here

        let proc = SplashProcess()
        let stopped = expectation(description: ".stopped delivered")
        proc.onState = { state in
            if state == .stopped { stopped.fulfill() }
        }
        proc.start(config)

        let wrapperPID = try waitForPIDFile("wrapper.pid")
        var capturedEnginePID: pid_t?
        var engineKids: [pid_t] = []
        defer {
            kill(wrapperPID, SIGKILL)
            if let e = capturedEnginePID {
                kill(e, SIGTERM)
                for kid in engineKids { kill(kid, SIGTERM) }
            }
        }
        capturedEnginePID = try waitForPIDFile("engine.pid")
        let enginePID = capturedEnginePID!
        proc.sweepEngineTree()
        XCTAssertTrue(proc.recordedEngineTree.contains(enginePID))
        engineKids = childPIDs(of: enginePID)

        // The wrapper dies on the stop's SIGTERM and the engine is
        // reparented; well inside the SIGKILL grace, the handler must have
        // terminated it.
        proc.stop()
        wait(for: [stopped], timeout: 20)
        var engineGone = false
        let deadline = Date().addingTimeInterval(4)
        while Date() < deadline {
            if kill(enginePID, 0) != 0 { engineGone = true; break }
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertTrue(engineGone, "the orphaned engine must be killed after the stop")
    }

    /// runCapture drains the pipe while the child runs: a reply larger
    /// than the 64 KiB pipe buffer must not stall the child.
    func testRunCaptureDrainsLargeOutput() {
        let out = SplashProcess.runCapture(
            "/bin/sh", ["-c", "head -c 400000 /dev/zero | tr '\\0' x"])
        XCTAssertEqual(out?.count, 400_000)
    }

    /// A child that never exits is killed at the timeout and reports nil,
    /// so a stuck lsof/ps can't hang discovery or a Stop.
    func testRunCaptureTimesOutAStuckChild() {
        let t0 = Date()
        XCTAssertNil(SplashProcess.runCapture("/bin/sleep", ["60"], timeout: 0.5))
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
    }

    /// A grandchild that keeps the pipe open after the child exited must
    /// not hold the caller until it exits too: the child's output comes back.
    func testRunCaptureDoesNotWaitOnALingeringGrandchild() {
        let t0 = Date()
        let out = SplashProcess.runCapture("/bin/sh", ["-c", "sleep 5 & echo hi"])
        XCTAssertEqual(out, "hi\n")
        XCTAssertLessThan(Date().timeIntervalSince(t0), 4)
    }

    func testServerVersionFromPrefix() {
        XCTAssertEqual(SplashProcess.serverVersion(pid: serverPID), "9.9.9")
    }

    func testServerVersionAfterBinaryRemoved() throws {
        // A brew upgrade removes the old install's files; the process keeps
        // running and ps still knows its launch command.
        // Give any in-flight security-policy scan of the freshly launched
        // binary time to finish before the unlink, else the scan fails on
        // the missing file and syspolicyd kills the (already running)
        // process mid-test.
        Thread.sleep(forTimeInterval: 1)
        try? FileManager.default.removeItem(atPath: serverExecutable)
        // Some test hosts (sandboxed runners) can't read the launch command
        // of a process whose binary is unlinked; the production app context
        // can (verified against a real upgraded splash server).
        guard SplashProcess.executablePath(of: serverPID) != nil else {
            throw XCTSkip("this test host can't read the launch command of a process whose binary was removed")
        }
        XCTAssertEqual(SplashProcess.serverVersion(pid: serverPID), "9.9.9")
    }

    func testServerVersionFallsBackToPathSplash() throws {
        // No install around the process: the PATH's splash answers.
        guard let splash = SplashInstaller.locate("splash") else {
            throw XCTSkip("splash isn't installed on this machine")
        }
        let path = SplashProcess.versionString(
            SplashProcess.runCapture(splash, ["--version"]))
        XCTAssertNotNil(path)
        // A pid nobody's: nothing to read from the process, the fallback is
        // the only answer.
        XCTAssertEqual(SplashProcess.serverVersion(pid: 99999999), path)
    }

    func testExecutablePathOfLiveProcess() {
        // The kernel reports the /private/var form of /var paths.
        guard let recorded = SplashProcess.executablePath(of: serverPID) else {
            return XCTFail("no executable path")
        }
        let canonical = recorded.replacingOccurrences(of: "/private/var/", with: "/var/")
        XCTAssertEqual(canonical, serverExecutable)
    }

    /// The serve record (splash 1.7.4+) is how the app knows a splash owns
    /// a port while it's still starting, before the port listens: the
    /// recorded pid must be alive and a splash process.
    func testServeRecordPID() throws {
        let base = URL(fileURLWithPath: (prefix as NSString)
            .appendingPathComponent("runtime"))
        try FileManager.default.createDirectory(
            at: base, withIntermediateDirectories: true)
        let record = base.appendingPathComponent("serve-8123.json")
        // No record: nothing.
        XCTAssertNil(SplashProcess.serveRecordPID(port: 8123, base: base))
        // Malformed record: nothing.
        try "not json".write(to: record, atomically: true, encoding: .utf8)
        XCTAssertNil(SplashProcess.serveRecordPID(port: 8123, base: base))
        // A record whose pid is gone is stale: nothing.
        let dead = Process()
        dead.executableURL = URL(fileURLWithPath: "/bin/echo")
        dead.standardOutput = FileHandle.nullDevice
        dead.standardError = FileHandle.nullDevice
        try dead.run()
        dead.waitUntilExit()
        let deadPID = pid_t(dead.processIdentifier)
        try #"{"pid":\#(deadPID),"phase":"ready"}"#.write(
            to: record, atomically: true, encoding: .utf8)
        XCTAssertNil(SplashProcess.serveRecordPID(port: 8123, base: base))
        // A live pid with a splash command line for this port is honored.
        let live = pid_t(engineSplashProc!.processIdentifier)
        try #"{"pid":\#(live),"phase":"loading"}"#.write(
            to: record, atomically: true, encoding: .utf8)
        XCTAssertEqual(SplashProcess.serveRecordPID(port: 8123, base: base), live)
        // A live splash for another port does not own this port.
        let other = Process()
        other.executableURL = URL(fileURLWithPath: engineExecutable)
        other.arguments = ["--port", "9999", "300"]
        other.standardOutput = FileHandle.nullDevice
        other.standardError = FileHandle.nullDevice
        try other.run()
        defer {
            if let kids = SplashProcess.runCapture(
                "/usr/bin/pgrep", ["-P", "\(other.processIdentifier)"]) {
                for kid in kids.split(separator: "\n") {
                    if let k = Int(kid) { kill(pid_t(k), SIGTERM) }
                }
            }
            other.terminate()
        }
        let otherPID = pid_t(other.processIdentifier)
        try #"{"pid":\#(otherPID),"phase":"loading"}"#.write(
            to: record, atomically: true, encoding: .utf8)
        XCTAssertNil(SplashProcess.serveRecordPID(port: 8123, base: base))
        // An out-of-range pid is malformed, not a crash.
        try #"{"pid":2147483648,"phase":"ready"}"#.write(
            to: record, atomically: true, encoding: .utf8)
        XCTAssertNil(SplashProcess.serveRecordPID(port: 8123, base: base))

        // --port N as the final argument (trailing newline from `ps`) still matches.
        let trailing = Process()
        trailing.executableURL = URL(fileURLWithPath: engineExecutable)
        trailing.arguments = ["--port", "8124"]
        trailing.standardOutput = FileHandle.nullDevice
        trailing.standardError = FileHandle.nullDevice
        try trailing.run()
        defer {
            if let kids = SplashProcess.runCapture(
                "/usr/bin/pgrep", ["-P", "\(trailing.processIdentifier)"]) {
                for kid in kids.split(separator: "\n") {
                    if let k = Int(kid) { kill(pid_t(k), SIGTERM) }
                }
            }
            trailing.terminate()
        }
        let trailingPID = pid_t(trailing.processIdentifier)
        let trailingRec = base.appendingPathComponent("serve-8124.json")
        try #"{"pid":\#(trailingPID),"phase":"loading"}"#.write(
            to: trailingRec, atomically: true, encoding: .utf8)
        XCTAssertEqual(SplashProcess.serveRecordPID(port: 8124, base: base), trailingPID)
    }

    /// Every port a live splash serve record names — the starting servers
    /// the listening scan can't see — is reported, sorted; stale records,
    /// malformed files, and misnamed files are skipped.
    func testLiveServeRecords() throws {
        let base = URL(fileURLWithPath: (prefix as NSString)
            .appendingPathComponent("runtime"))
        try FileManager.default.createDirectory(
            at: base, withIntermediateDirectories: true)
        // No records yet: nothing.
        XCTAssertEqual(SplashProcess.liveServeRecords(base: base).count, 0)
        // A dead pid's record is stale, and malformed or misnamed files are
        // skipped.
        let dead = Process()
        dead.executableURL = URL(fileURLWithPath: "/bin/echo")
        dead.standardOutput = FileHandle.nullDevice
        dead.standardError = FileHandle.nullDevice
        try dead.run()
        dead.waitUntilExit()
        try #"{"pid":\#(dead.processIdentifier),"phase":"ready"}"#.write(
            to: base.appendingPathComponent("serve-8122.json"),
            atomically: true, encoding: .utf8)
        try "not json".write(
            to: base.appendingPathComponent("serve-8121.json"),
            atomically: true, encoding: .utf8)
        try "{}".write(
            to: base.appendingPathComponent("serve-abc.json"),
            atomically: true, encoding: .utf8)
        XCTAssertEqual(SplashProcess.liveServeRecords(base: base).count, 0)
        // The fixture's live splash server on 8123 is honored, and so is a
        // second live server on another port.
        let other = Process()
        other.executableURL = URL(fileURLWithPath: engineExecutable)
        other.arguments = ["--port", "8124", "300"]
        other.standardOutput = FileHandle.nullDevice
        other.standardError = FileHandle.nullDevice
        try other.run()
        defer {
            if let kids = SplashProcess.runCapture(
                "/usr/bin/pgrep", ["-P", "\(other.processIdentifier)"]) {
                for kid in kids.split(separator: "\n") {
                    if let k = Int(kid) { kill(pid_t(k), SIGTERM) }
                }
            }
            other.terminate()
        }
        try #"{"pid":\#(engineSplashProc!.processIdentifier),"phase":"loading"}"#.write(
            to: base.appendingPathComponent("serve-8123.json"),
            atomically: true, encoding: .utf8)
        try #"{"pid":\#(other.processIdentifier),"phase":"loading"}"#.write(
            to: base.appendingPathComponent("serve-8124.json"),
            atomically: true, encoding: .utf8)
        let found = SplashProcess.liveServeRecords(base: base)
        XCTAssertEqual(found.map { $0.port }, [8123, 8124])
        XCTAssertEqual(found.map { $0.pid },
                       [pid_t(engineSplashProc!.processIdentifier),
                        pid_t(other.processIdentifier)])
    }

    func testCellarVersion() {
        XCTAssertEqual(
            SplashProcess.cellarVersion(
                in: "/opt/homebrew/Cellar/splash/1.5.0/libexec/python/bin/python3"),
            "1.5.0")
        XCTAssertEqual(
            SplashProcess.cellarVersion(in: "/opt/homebrew/Cellar/splash/1.6.0/bin/splash"),
            "1.6.0")
        // Another formula's Cellar is not splash's version.
        XCTAssertNil(SplashProcess.cellarVersion(
            in: "/opt/homebrew/Cellar/python@3.13/3.13.2/bin/python3"))
        XCTAssertNil(SplashProcess.cellarVersion(in: "/usr/local/bin/splash"))
        // No version segment.
        XCTAssertNil(SplashProcess.cellarVersion(in: "/opt/homebrew/Cellar/splash"))
    }

    func testPrefixWithSplashBinary() {
        let deep = (prefix as NSString).appendingPathComponent("libexec/python/bin/python3")
        XCTAssertEqual(SplashProcess.prefixWithSplashBinary(deep), prefix)
        // Nothing on this walk-up owns a bin/splash.
        XCTAssertNil(SplashProcess.prefixWithSplashBinary("/usr/bin/nonexistent-tool"))
    }

    func testVersionString() {
        XCTAssertEqual(SplashProcess.versionString("Splash 1.6.0"), "1.6.0")
        XCTAssertEqual(SplashProcess.versionString("Splash 1.6.0\n"), "1.6.0")
        XCTAssertEqual(SplashProcess.versionString("splash\t2.0.1"), "2.0.1")
        XCTAssertNil(SplashProcess.versionString(""))
        XCTAssertNil(SplashProcess.versionString(nil))
        // Not a version: no digit at all.
        XCTAssertNil(SplashProcess.versionString("error: not found"))
    }

    // MARK: - splash 1.8.1 version gating

    func testIsAtLeastIsNumericAndFailsClosed() {
        // Numeric segments: 1.8.10 > 1.8.9 (a string comparison would say
        // the reverse), and an equal version counts as "at least".
        XCTAssertTrue(SplashVersion.isAtLeast("1.8.1", "1.8.1"))
        XCTAssertTrue(SplashVersion.isAtLeast("1.8.10", "1.8.1"))
        XCTAssertTrue(SplashVersion.isAtLeast("1.8.10", "1.8.9"))
        XCTAssertTrue(SplashVersion.isAtLeast("1.9", "1.8.1"))
        XCTAssertTrue(SplashVersion.isAtLeast("2", "1.8.1"))
        XCTAssertTrue(SplashVersion.isAtLeast("1.8.1.1", "1.8.1"))
        // Shorter versions pad with zero: 1.8 < 1.8.1.
        XCTAssertFalse(SplashVersion.isAtLeast("1.8", "1.8.1"))
        XCTAssertFalse(SplashVersion.isAtLeast("1.8.0", "1.8.1"))
        XCTAssertFalse(SplashVersion.isAtLeast("1.7.8", "1.8.0"))
        // nil, empty and malformed: false — callers omit the gated flags
        // rather than guess.
        XCTAssertFalse(SplashVersion.isAtLeast(nil, "1.8.1"))
        XCTAssertFalse(SplashVersion.isAtLeast("", "1.8.1"))
        XCTAssertFalse(SplashVersion.isAtLeast("v1.8.1", "1.8.1"))
        XCTAssertFalse(SplashVersion.isAtLeast("1.8.1rc1", "1.8.1"))
        XCTAssertFalse(SplashVersion.isAtLeast("splash", "1.8.1"))
        XCTAssertFalse(SplashVersion.isAtLeast("1.8.1", "x"))
    }

    /// The full gating matrix: what each mode passes at each launch
    /// version. Off/auto pass their value on 1.8.1+ only; bare
    /// --strict-thinking (on) passes on every version, unknown included
    /// (splash 1.7.8+ knows it); --ple-file-cache on passes from 1.8.0;
    /// --gpu-share only below the server's 100 default, on 1.8.1+; --lora
    /// on 1.8.1+ only.
    func testServeArgumentsVersionGatingMatrix() {
        let base = ["splash", "serve",
                    "--model", "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M",
                    "--port", "8000"]

        func args(_ configure: (inout SplashConfig) -> Void,
                  _ version: String?) -> [String] {
            var c = SplashConfig.default
            configure(&c)
            return c.serveArguments(launchVersion: version)
        }

        // The default config's off modes are not inert on 1.8.1+: each
        // passes its value there (the matrix below), so every 1.8.1+
        // expectation carries the flag the untouched mode adds —
        // `--strict-thinking off` for strict, `--ple-file-cache off` for
        // PLE. Below 1.8.1 both omit.
        let strictOff = ["--strict-thinking", "off"]
        let pleOff = ["--ple-file-cache", "off"]

        // --strict-thinking: on passes bare everywhere; off/auto only 1.8.1+.
        for version in [String?.none, "1.7.8", "1.8.0"] {
            XCTAssertEqual(args({ $0.strictThinkingMode = .on }, version),
                           base + ["--strict-thinking"],
                           "on @ \(version ?? "unknown")")
            XCTAssertEqual(args({ $0.strictThinkingMode = .off }, version), base,
                           "off @ \(version ?? "unknown")")
            XCTAssertEqual(args({ $0.strictThinkingMode = .auto }, version), base,
                           "auto @ \(version ?? "unknown")")
        }
        for version in ["1.8.1", "1.8.10"] {
            XCTAssertEqual(args({ $0.strictThinkingMode = .on }, version),
                           base + ["--strict-thinking"] + pleOff, "on @ \(version)")
            XCTAssertEqual(args({ $0.strictThinkingMode = .off }, version),
                           base + strictOff + pleOff, "off @ \(version)")
            XCTAssertEqual(args({ $0.strictThinkingMode = .auto }, version),
                           base + ["--strict-thinking", "auto"] + pleOff,
                           "auto @ \(version)")
        }

        // --ple-file-cache: on from 1.8.0; off/auto from 1.8.1. Below
        // 1.8.1 the untouched strict mode is inert too.
        for version in [String?.none, "1.7.8"] {
            for mode in PleFileCacheMode.allCases {
                XCTAssertEqual(args({ $0.pleFileCacheMode = mode }, version), base,
                               "ple \(mode) @ \(version ?? "unknown")")
            }
        }
        XCTAssertEqual(args({ $0.pleFileCacheMode = .on }, "1.8.0"),
                       base + ["--ple-file-cache", "on"])
        XCTAssertEqual(args({ $0.pleFileCacheMode = .off }, "1.8.0"), base)
        XCTAssertEqual(args({ $0.pleFileCacheMode = .auto }, "1.8.0"), base)
        for mode in PleFileCacheMode.allCases {
            XCTAssertEqual(args({ $0.pleFileCacheMode = mode }, "1.8.1"),
                           base + strictOff + ["--ple-file-cache", mode.rawValue],
                           "ple \(mode) @ 1.8.1")
        }

        // --gpu-share: only 50–99, only on 1.8.1+; 100 (the server's
        // default) never passes.
        XCTAssertEqual(args({ $0.gpuShare = 50 }, "1.8.1"),
                       base + strictOff + pleOff + ["--gpu-share", "50"])
        XCTAssertEqual(args({ $0.gpuShare = 75 }, "1.8.1"),
                       base + strictOff + pleOff + ["--gpu-share", "75"])
        XCTAssertEqual(args({ $0.gpuShare = 99 }, "1.8.1"),
                       base + strictOff + pleOff + ["--gpu-share", "99"])
        XCTAssertEqual(args({ $0.gpuShare = 100 }, "1.8.1"),
                       base + strictOff + pleOff)
        for version in [String?.none, "1.8.0"] {
            XCTAssertEqual(args({ $0.gpuShare = 75 }, version), base)
        }

        // --lora: 1.8.1+ only; blank never passes. It sits right after
        // --loop-adapter (none set), before the modes.
        XCTAssertEqual(args({ $0.lora = "/tmp/lora" }, "1.8.1"),
                       base + ["--lora", "/tmp/lora"] + strictOff + pleOff)
        for version in [String?.none, "1.7.8", "1.8.0"] {
            XCTAssertEqual(args({ $0.lora = "/tmp/lora" }, version), base)
        }
        XCTAssertEqual(args({ $0.lora = "   " }, "1.8.1"), base + strictOff + pleOff)

        // The whole matrix at once, in argument order: --lora right after
        // --loop-adapter, --gpu-share after --max-concurrent-requests.
        var all = SplashConfig.default
        all.model = "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M"  // the loop adapter's model
        all.loopAdapter = "owner/repo:mlx/default_t3"
        all.lora = "/tmp/lora"
        all.strictThinkingMode = .auto
        all.pleFileCacheMode = .off
        all.maxConcurrentRequests = 6
        all.gpuShare = 75
        XCTAssertEqual(all.serveArguments(launchVersion: "1.8.1"), [
            "splash", "serve",
            "--model", "unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M",
            "--port", "8000",
            "--loop-adapter", "owner/repo:mlx/default_t3",
            "--lora", "/tmp/lora",
            "--strict-thinking", "auto",
            "--ple-file-cache", "off",
            "--max-concurrent-requests", "6",
            "--gpu-share", "75",
        ])
    }
}
