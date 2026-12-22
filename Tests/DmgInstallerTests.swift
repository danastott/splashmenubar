import XCTest
@testable import SplashMenuBar

/// The pure pieces of the DMG install: the checksum, the OS floor, the
/// payload version, and the guards that refuse an unverified image or an
/// unwritable destination before anything is touched.
final class DmgInstallerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: NSTemporaryDirectory()
            + "splashmenubar-dmgtest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    func testHashKnownVector() async throws {
        let file = root.appendingPathComponent("abc")
        try Data("abc".utf8).write(to: file)
        let hash = try await DmgInstall.hash(file)
        XCTAssertEqual(hash, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testOsSatisfies() {
        XCTAssertTrue(DmgInstall.osSatisfies("10.0"))     // below any macOS
        XCTAssertFalse(DmgInstall.osSatisfies("99.0"))    // above any macOS
        let cur = ProcessInfo.processInfo.operatingSystemVersion
        XCTAssertTrue(DmgInstall.osSatisfies("\(cur.majorVersion).\(cur.minorVersion)"))
        XCTAssertFalse(DmgInstall.osSatisfies("\(cur.majorVersion).\(cur.minorVersion + 1)"))
        XCTAssertTrue(DmgInstall.osSatisfies("nonsense")) // unparseable: don't block
        // The patch component counts: same major.minor, higher patch fails.
        XCTAssertTrue(DmgInstall.osSatisfies(
            "\(cur.majorVersion).\(cur.minorVersion).\(cur.patchVersion)"))
        XCTAssertFalse(DmgInstall.osSatisfies(
            "\(cur.majorVersion).\(cur.minorVersion).\(cur.patchVersion + 1)"))
    }

    func testPayloadVersion() throws {
        // release.json wins; Info.plist is the fallback; neither is nil.
        let app = root.appendingPathComponent("Splash.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "1.5.0"],
            format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        XCTAssertEqual(DmgInstall.payloadVersion(app), "1.5.0")   // Info.plist fallback
        let stack = contents.appendingPathComponent("Resources/splash")
        try FileManager.default.createDirectory(at: stack, withIntermediateDirectories: true)
        try #"{"version": "1.7.6"}"#.write(
            to: stack.appendingPathComponent("release.json"), atomically: true, encoding: .utf8)
        XCTAssertEqual(DmgInstall.payloadVersion(app), "1.7.6")
        try FileManager.default.removeItem(at: stack.appendingPathComponent("release.json"))
        XCTAssertEqual(DmgInstall.payloadVersion(app), "1.5.0")
        try FileManager.default.removeItem(at: contents.appendingPathComponent("Info.plist"))
        XCTAssertNil(DmgInstall.payloadVersion(app))
    }

    @MainActor
    func testRunRefusesUnverifiedImage() async {
        let asset = DmgAsset(name: "Splash-1.7.6.dmg",
                             url: URL(string: "https://example.com/Splash-1.7.6.dmg")!,
                             size: nil, sha256: nil)
        let run = DmgInstall()
        do {
            try await run.run(asset: asset, payloadApp: "Splash.app",
                              destination: root, expectedVersion: "1.7.6",
                              bundleID: "ai.inco.splash",
                              onLine: { _ in }, onProgress: { _, _, _ in })
            XCTFail("an image without a checksum must not install")
        } catch let failure as DmgInstall.Failure {
            if case .unverified = failure { } else {
                XCTFail("expected .unverified, got \(failure)")
            }
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    @MainActor
    func testRunRefusesUnwritableDestination() async throws {
        let locked = root.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555],
                                              ofItemAtPath: locked.path)
        let asset = DmgAsset(name: "Splash-1.7.6.dmg",
                             url: URL(string: "https://example.com/Splash-1.7.6.dmg")!,
                             size: nil, sha256: "deadbeef")
        let run = DmgInstall()
        do {
            try await run.run(asset: asset, payloadApp: "Splash.app",
                              destination: locked, expectedVersion: "1.7.6",
                              bundleID: "ai.inco.splash",
                              onLine: { _ in }, onProgress: { _, _, _ in })
            XCTFail("an unwritable destination must not install")
        } catch let failure as DmgInstall.Failure {
            if case .destinationNotWritable = failure { } else {
                XCTFail("expected .destinationNotWritable, got \(failure)")
            }
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testSumsDigestParsing() {
        let sums = """
        c46573ebf623a2a7e54c9a1a8b676783bdca6a9ff013a47cf26743f75ef93765  splash-1.7.6-arm64-macos26.tar.gz
        3a90be4bf5c1f187a30dab2e9ba6b2e02913d659569b78ab099e13fd40574abd  Splash-1.7.6.dmg
        *cdc9af3542cb73aa3bf6b0177936eed06f4738cfbc1d869e2183533beb54ece8  Splash.dmg
        """
        XCTAssertEqual(
            SplashInstaller.sha256FromSums(Data(sums.utf8), fileName: "Splash-1.7.6.dmg"),
            "3a90be4bf5c1f187a30dab2e9ba6b2e02913d659569b78ab099e13fd40574abd")
        // Some tools prefix the name with "*" (binary mode).
        XCTAssertEqual(
            SplashInstaller.sha256FromSums(Data(sums.utf8), fileName: "Splash.dmg"),
            "cdc9af3542cb73aa3bf6b0177936eed06f4738cfbc1d869e2183533beb54ece8")
        XCTAssertNil(SplashInstaller.sha256FromSums(Data(sums.utf8), fileName: "Missing.dmg"))
        XCTAssertNil(SplashInstaller.sha256FromSums(Data("short  x\n".utf8), fileName: "x"))
    }

    /// A fake payload bundle: optional bundle id, release.json version,
    /// and OS floor — everything `validate` checks, minus the signature.
    private func makePayload(bundleID: String?, version: String?,
                             osFloor: String? = nil) throws -> URL {
        let payload = root.appendingPathComponent("Splash.app")
        let contents = payload.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var plist: [String: Any] = [:]
        if let bundleID { plist["CFBundleIdentifier"] = bundleID }
        if let osFloor { plist["LSMinimumSystemVersion"] = osFloor }
        let data = try PropertyListSerialization.data(fromPropertyList: plist,
                                                       format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        if let version {
            let stack = contents.appendingPathComponent("Resources/splash")
            try FileManager.default.createDirectory(at: stack, withIntermediateDirectories: true)
            try #"{"version": "\#(version)"}"#.write(
                to: stack.appendingPathComponent("release.json"),
                atomically: true, encoding: .utf8)
        }
        return payload
    }

    func testValidateRejectsMismatchedPayloads() throws {
        // Wrong version.
        let payload = try makePayload(bundleID: "ai.inco.splash", version: "9.9.9")
        XCTAssertThrowsError(try DmgInstall.validate(payload: payload,
                                                      expectedVersion: "1.7.6",
                                                      bundleID: "ai.inco.splash")) { error in
            guard case DmgInstall.Failure.versionMismatch = error else {
                return XCTFail("expected .versionMismatch, got \(error)")
            }
        }
        // Wrong bundle id.
        let wrongID = try makePayload(bundleID: "com.evil.splash", version: "1.7.6")
        XCTAssertThrowsError(try DmgInstall.validate(payload: wrongID,
                                                      expectedVersion: "1.7.6",
                                                      bundleID: "ai.inco.splash")) { error in
            guard case DmgInstall.Failure.bundleIDMismatch = error else {
                return XCTFail("expected .bundleIDMismatch, got \(error)")
            }
        }
        // Missing bundle id: refused too.
        let noID = try makePayload(bundleID: nil, version: "1.7.6")
        XCTAssertThrowsError(try DmgInstall.validate(payload: noID,
                                                      expectedVersion: "1.7.6",
                                                      bundleID: "ai.inco.splash")) { error in
            guard case DmgInstall.Failure.bundleIDMismatch = error else {
                return XCTFail("expected .bundleIDMismatch, got \(error)")
            }
        }
        // OS floor above this Mac.
        let oldFloor = try makePayload(bundleID: "ai.inco.splash", version: "1.7.6",
                                       osFloor: "99.0")
        XCTAssertThrowsError(try DmgInstall.validate(payload: oldFloor,
                                                      expectedVersion: "1.7.6",
                                                      bundleID: "ai.inco.splash")) { error in
            guard case DmgInstall.Failure.osFloor = error else {
                return XCTFail("expected .osFloor, got \(error)")
            }
        }
        // Correct in every way but unsigned: the signature check catches it.
        let unsigned = try makePayload(bundleID: "ai.inco.splash", version: "1.7.6")
        XCTAssertThrowsError(try DmgInstall.validate(payload: unsigned,
                                                      expectedVersion: "1.7.6",
                                                      bundleID: "ai.inco.splash")) { error in
            guard case DmgInstall.Failure.signatureFailed = error else {
                return XCTFail("expected .signatureFailed, got \(error)")
            }
        }
    }

    func testTeamIdentifierParsing() {
        // Real `codesign -dvvv` output shapes: the team line sits among
        // the authority chain; ad-hoc signatures report "not set".
        let signed = """
        Identifier=ai.inco.splash
        Format=app bundle with Mach-O thin (arm64)
        CodeDirectory v=20500 size=17306 flags=0x10000(runtime) hashes=534+3 location=embedded
        Signature size=9038
        Authority=Developer ID Application: Jian Chen (469L22547Q)
        Authority=Developer ID Certification Authority
        Authority=Apple Root CA
        TeamIdentifier=469L22547Q
        Sealed Resources version=2 rules=13 files=42
        """
        XCTAssertEqual(DmgInstall.teamIdentifier(of: signed), "469L22547Q")
        XCTAssertNil(DmgInstall.teamIdentifier(of: "TeamIdentifier=not set"))
        XCTAssertNil(DmgInstall.teamIdentifier(of: "Authority=Developer ID Application: x"))
        XCTAssertNil(DmgInstall.teamIdentifier(of: ""))
    }

    /// An ad-hoc-signed fixture: `codesign --verify` passes for any intact
    /// signature, which is exactly the gap the team pin closes. The copied
    /// Mach-O keeps `--deep --strict` verification meaningful (a
    /// metadata-only bundle has nothing to verify deeply).
    private func makeAdHocSignedPayload(bundleID: String, version: String,
                                        macosName: String) throws -> URL {
        let payload = try makePayload(bundleID: bundleID, version: version)
        let macos = payload.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: macos, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: "/bin/sleep",
                                         toPath: macos.appendingPathComponent(macosName).path)
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--force", "--sign", "-", payload.path]
        sign.standardOutput = FileHandle.nullDevice
        sign.standardError = FileHandle.nullDevice
        try sign.run()
        sign.waitUntilExit()
        XCTAssertEqual(sign.terminationStatus, 0, "ad-hoc signing the fixture failed")
        return payload
    }

    /// M11 regression: an intact-but-ad-hoc (or self-signed) splash image
    /// must be refused — verify alone cannot tell it from the vendor's.
    func testValidateRejectsAdHocSignedSplashPayload() throws {
        let payload = try makeAdHocSignedPayload(bundleID: "ai.inco.splash",
                                                 version: "1.7.6", macosName: "Splash")
        XCTAssertThrowsError(try DmgInstall.validate(payload: payload,
                                                     expectedVersion: "1.7.6",
                                                     bundleID: "ai.inco.splash")) { error in
            guard case DmgInstall.Failure.signatureFailed = error else {
                return XCTFail("expected .signatureFailed, got \(error)")
            }
        }
    }

    /// …while the app's own self-update is ad-hoc signed by design and
    /// must keep installing.
    func testValidateAcceptsAdHocSignedSelfUpdatePayload() throws {
        let payload = try makeAdHocSignedPayload(bundleID: "com.danastott.splashmenubar",
                                                 version: "1.1.9",
                                                 macosName: "SplashMenuBar")
        XCTAssertNoThrow(try DmgInstall.validate(payload: payload,
                                                 expectedVersion: "1.1.9",
                                                 bundleID: "com.danastott.splashmenubar"))
    }

    func testStageAndSwapFailureKeepsTarget() throws {
        // An existing install and a payload that fails the staged
        // signature check: the swap must not run, and the install stays.
        let target = root.appendingPathComponent("Splash.app")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try "old".write(to: target.appendingPathComponent("marker"),
                        atomically: true, encoding: .utf8)
        let payload = try makePayload(bundleID: "ai.inco.splash", version: "1.7.6")
        let staging = root.appendingPathComponent(".Splash.app.staging")
        XCTAssertThrowsError(try DmgInstall.stageAndSwap(payload: payload, staging: staging,
                                                          destination: root,
                                                          payloadApp: "Splash.app",
                                                          expectedVersion: "1.7.6"))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: target.appendingPathComponent("marker").path))
    }

    func testValidateRejectsSymlinkPayload() throws {
        let real = try makePayload(bundleID: "ai.inco.splash", version: "1.7.6")
        let link = root.appendingPathComponent("Link.app")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        XCTAssertThrowsError(try DmgInstall.validate(payload: link,
                                                      expectedVersion: "1.7.6",
                                                      bundleID: "ai.inco.splash")) { error in
            guard case DmgInstall.Failure.payloadMissing = error else {
                return XCTFail("expected .payloadMissing, got \(error)")
            }
        }
    }

    @MainActor
    func testCheckSpaceAcceptsSmallImage() async throws {
        let asset = DmgAsset(name: "Splash-1.7.6.dmg",
                             url: URL(string: "https://example.com/Splash-1.7.6.dmg")!,
                             size: 1, sha256: "deadbeef")
        try await DmgInstall().checkSpace(for: asset, at: root, payloadApp: "Splash.app")
    }

    @MainActor
    func testCheckSpaceRefusesHugeImage() async {
        let asset = DmgAsset(name: "Splash-1.7.6.dmg",
                             url: URL(string: "https://example.com/Splash-1.7.6.dmg")!,
                             size: 1 << 50, sha256: "deadbeef")
        let run = DmgInstall()
        do {
            try await run.checkSpace(for: asset, at: root, payloadApp: "Splash.app")
            XCTFail("a petabyte-scale image must not pass the space check")
        } catch let failure as DmgInstall.Failure {
            if case .notEnoughSpace = failure { } else {
                XCTFail("expected .notEnoughSpace, got \(failure)")
            }
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}
