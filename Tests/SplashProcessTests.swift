import XCTest
@testable import SplashMenuBar

final class SplashProcessTests: XCTestCase {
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

    /// A fake DMG-install Splash.app whose bundled python exits 7:
    /// `serveLaunch` runs it as the child, and its unexpected exit is the
    /// crash under test. Everything `appBundle()` validates is present, and
    /// the CLI path stays off (an empty search path), so the machine's real
    /// splash can never be launched.
    private func useCrashingFakeInstall() throws {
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
        try "#!/bin/sh\nexit 7\n".write(toFile: python,
                                        atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: python)
        SplashInstaller.appBundleRoots = [URL(fileURLWithPath: prefix)]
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
}
