import XCTest
@testable import SplashMenuBar

/// The DMG-install side of splash detection: the Splash.app bundle as an
/// install source alongside the PATH CLI, the launch it produces, the
/// versions and interpreters it answers, and the release parsing behind
/// the DMG install/update flows. Fixtures stand in for both installs so
/// the tests never touch the real /Applications or PATH.
final class SplashInstallerTests: XCTestCase {
    /// A fixture "Applications" directory (unique per test).
    private var root: URL!
    /// A fixture PATH directory with an executable fake `splash` CLI that
    /// reports "Splash 9.9.9".
    private var cliBin: URL!

    override func setUpWithError() throws {
        // The API key lives in the Keychain in production; the launch
        // these tests build reads an empty in-memory one, never the
        // real store.
        APIKeyStore.override = .some(nil)
        root = URL(fileURLWithPath: NSTemporaryDirectory()
            + "splashmenubar-dmg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        cliBin = root.appendingPathComponent("bin")
        try FileManager.default.createDirectory(at: cliBin, withIntermediateDirectories: true)
        try "#!/bin/sh\necho \"Splash 9.9.9\"\n".write(
            to: cliBin.appendingPathComponent("splash"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: cliBin.appendingPathComponent("splash").path)
        SplashInstaller.appBundleRoots = [root]
        SplashInstaller.searchPathOverride = [cliBin.path]
    }

    override func tearDown() {
        SplashInstaller.appBundleRoots = nil
        SplashInstaller.searchPathOverride = nil
        APIKeyStore.override = nil
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    /// A minimal DMG-install Splash.app: bundle id, release.json,
    /// launcher.py, executable python stub — everything `appBundle()` and
    /// `serveLaunch()` check.
    private func makeBundle(at root: URL, version: String = "1.7.6",
                            bundleID: String = "ai.inco.splash") throws -> URL {
        let bundle = root.appendingPathComponent("Splash.app")
        let contents = bundle.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = try PropertyListSerialization.data(
            fromPropertyList: [
                "CFBundleIdentifier": bundleID,
                "CFBundleShortVersionString": version,
            ], format: .xml, options: 0)
        try plist.write(to: contents.appendingPathComponent("Info.plist"))
        let stack = contents.appendingPathComponent("Resources/splash")
        try FileManager.default.createDirectory(
            at: stack.appendingPathComponent("install"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: stack.appendingPathComponent("python/bin"), withIntermediateDirectories: true)
        try #"{"version": "\#(version)"}"#.write(
            to: stack.appendingPathComponent("release.json"), atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(to: stack.appendingPathComponent("install/launcher.py"),
                                atomically: true, encoding: .utf8)
        try "#!/bin/sh\n".write(to: stack.appendingPathComponent("python/bin/python3"),
                                atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: stack.appendingPathComponent("python/bin/python3").path)
        return bundle
    }

    private func makeEmptyDir(_ name: String) throws -> URL {
        let dir = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testAppBundleDetection() throws {
        let bundle = try makeBundle(at: root)
        SplashInstaller.appBundleRoots = [root]
        XCTAssertEqual(SplashInstaller.appBundle()?.path, bundle.path)
    }

    func testAppBundleRejectsWrongIdentity() throws {
        let other = try makeEmptyDir("other")
        _ = try makeBundle(at: other, bundleID: "com.evil.splash")
        SplashInstaller.appBundleRoots = [other]
        XCTAssertNil(SplashInstaller.appBundle())

        // A bundle missing the server stack isn't a splash install.
        let partial = try makeEmptyDir("partial")
        let bundle = try makeBundle(at: partial)
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Contents/Resources/splash/python"))
        SplashInstaller.appBundleRoots = [partial]
        XCTAssertNil(SplashInstaller.appBundle())
    }

    func testInstallSourcePrecedence() throws {
        let empty = try makeEmptyDir("empty")
        _ = try makeBundle(at: root)

        // Both: the CLI wins.
        SplashInstaller.searchPathOverride = [cliBin.path]
        SplashInstaller.appBundleRoots = [root]
        XCTAssertEqual(SplashInstaller.installSource(), .both)
        XCTAssertTrue(SplashInstaller.isSplashInstalled)
        XCTAssertTrue(SplashInstaller.isCLIInstalled)

        // CLI only.
        SplashInstaller.appBundleRoots = [empty]
        XCTAssertEqual(SplashInstaller.installSource(), .cli)

        // App only.
        SplashInstaller.searchPathOverride = [empty.path]
        SplashInstaller.appBundleRoots = [root]
        XCTAssertEqual(SplashInstaller.installSource(), .app)
        XCTAssertTrue(SplashInstaller.isSplashInstalled)
        XCTAssertFalse(SplashInstaller.isCLIInstalled)

        // Neither.
        SplashInstaller.searchPathOverride = [empty.path]
        SplashInstaller.appBundleRoots = [empty]
        XCTAssertNil(SplashInstaller.installSource())
        XCTAssertFalse(SplashInstaller.isSplashInstalled)
    }

    func testServeLaunchCLI() throws {
        _ = try makeBundle(at: root)   // present too — the CLI wins
        let config = SplashConfig.default
        let launch = try XCTUnwrap(
            SplashInstaller.serveLaunch(config, launchVersion: "1.8.1"))
        XCTAssertEqual(launch.executable, "/usr/bin/env")
        XCTAssertEqual(launch.arguments, config.serveArguments(launchVersion: "1.8.1"))
        XCTAssertNil(launch.workingDirectory)
    }

    func testServeLaunchBundle() throws {
        let bundle = try makeBundle(at: root)
        let empty = try makeEmptyDir("empty")
        SplashInstaller.searchPathOverride = [empty.path]
        let config = SplashConfig.default
        let launch = try XCTUnwrap(
            SplashInstaller.serveLaunch(config, launchVersion: "1.8.1"))
        let stack = bundle.appendingPathComponent("Contents/Resources/splash")
        XCTAssertEqual(launch.executable,
                       stack.appendingPathComponent("python/bin/python3").path)
        // `splash serve ...` minus the leading "splash": the launcher takes
        // the rest, as the brew wrapper's `exec python -u launcher.py "$@"`
        // does.
        XCTAssertEqual(launch.arguments,
                       ["-u", stack.appendingPathComponent("install/launcher.py").path]
                       + Array(config.serveArguments(launchVersion: "1.8.1").dropFirst()))
        XCTAssertEqual(launch.workingDirectory?.path, stack.path)
    }

    func testServeLaunchNeither() throws {
        let empty = try makeEmptyDir("empty")
        SplashInstaller.searchPathOverride = [empty.path]
        SplashInstaller.appBundleRoots = [empty]
        XCTAssertNil(SplashInstaller.serveLaunch(SplashConfig.default, launchVersion: "1.8.1"))
    }

    /// The launch's argument list gates the splash 1.8.1 flags on the
    /// version that will be launched — for both the CLI and the bundle
    /// launch — and an unknown version omits them (fail closed).
    func testServeLaunchGatesFlagsOnVersion() throws {
        var config = SplashConfig.default
        config.strictThinkingMode = .auto
        config.pleFileCacheMode = .off
        config.gpuShare = 75
        config.lora = "/tmp/lora"

        // CLI launch: the 1.8.1 flags pass.
        let cli = try XCTUnwrap(SplashInstaller.serveLaunch(config, launchVersion: "1.8.1"))
        XCTAssertEqual(cli.executable, "/usr/bin/env")
        XCTAssertEqual(cli.arguments, config.serveArguments(launchVersion: "1.8.1"))
        for flag in ["--strict-thinking", "--ple-file-cache", "--gpu-share", "--lora"] {
            XCTAssertTrue(cli.arguments.contains(flag), "unexpected absence of \(flag)")
        }

        // The same config launched from 1.8.0: the off/auto values,
        // --gpu-share and --lora are omitted (they arrived with 1.8.1).
        let old = try XCTUnwrap(SplashInstaller.serveLaunch(config, launchVersion: "1.8.0"))
        for flag in ["--strict-thinking", "--ple-file-cache", "--gpu-share", "--lora"] {
            XCTAssertFalse(old.arguments.contains(flag), "unexpected presence of \(flag)")
        }

        // An unknown version omits them too.
        let unknown = try XCTUnwrap(SplashInstaller.serveLaunch(config, launchVersion: nil))
        XCTAssertEqual(unknown.arguments, config.serveArguments(launchVersion: nil))

        // The bundle launch gates the same way.
        let bundle = try makeBundle(at: root, version: "1.8.1")
        let empty = try makeEmptyDir("empty")
        SplashInstaller.searchPathOverride = [empty.path]
        let stack = bundle.appendingPathComponent("Contents/Resources/splash")
        let bundleLaunch = try XCTUnwrap(
            SplashInstaller.serveLaunch(config, launchVersion: "1.8.1"))
        XCTAssertEqual(bundleLaunch.arguments,
                       ["-u", stack.appendingPathComponent("install/launcher.py").path]
                       + Array(config.serveArguments(launchVersion: "1.8.1").dropFirst()))
        XCTAssertTrue(bundleLaunch.arguments.contains("--lora"))
        let bundleOld = try XCTUnwrap(
            SplashInstaller.serveLaunch(config, launchVersion: "1.8.0"))
        XCTAssertFalse(bundleOld.arguments.contains("--lora"))
        XCTAssertFalse(bundleOld.arguments.contains("--gpu-share"))
    }

    func testInstalledVersion() throws {
        _ = try makeBundle(at: root)
        let empty = try makeEmptyDir("empty")

        // Both: the CLI's version (what `brew upgrade` would change).
        SplashInstaller.searchPathOverride = [cliBin.path]
        SplashInstaller.appBundleRoots = [root]
        XCTAssertEqual(SplashInstaller.installedVersion(), "9.9.9")

        // Bundle only: the release.json's version, no process.
        SplashInstaller.searchPathOverride = [empty.path]
        XCTAssertEqual(SplashInstaller.installedVersion(), "1.7.6")
    }

    func testBundleVersionFallbacks() throws {
        let bundle = try makeBundle(at: root)
        XCTAssertEqual(SplashInstaller.bundleVersion(in: bundle), "1.7.6")
        // No release.json: Info.plist.
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Contents/Resources/splash/release.json"))
        XCTAssertEqual(SplashInstaller.bundleVersion(in: bundle), "1.7.6")
        // Neither: nil.
        try FileManager.default.removeItem(
            at: bundle.appendingPathComponent("Contents/Info.plist"))
        XCTAssertNil(SplashInstaller.bundleVersion(in: bundle))
    }

    func testPythonPathSources() throws {
        let bundle = try makeBundle(at: root)
        let bundlePython = bundle
            .appendingPathComponent("Contents/Resources/splash/python/bin/python3").path

        // A fake brew prefix: bin/splash + libexec/python/bin/python3.
        let prefix = root.appendingPathComponent("prefix")
        let bin = prefix.appendingPathComponent("bin")
        let libexecPy = prefix.appendingPathComponent("libexec/python/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: libexecPy, withIntermediateDirectories: true)
        try "#!/bin/sh\n".write(to: bin.appendingPathComponent("splash"),
                                atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755],
                                              ofItemAtPath: bin.appendingPathComponent("splash").path)
        try "#!/bin/sh\n".write(to: libexecPy.appendingPathComponent("python3"),
                                atomically: true, encoding: .utf8)

        // CLI present with its libexec python: the CLI's wins.
        SplashInstaller.searchPathOverride = [bin.path]
        SplashInstaller.appBundleRoots = [root]
        XCTAssertEqual(SplashInstaller.pythonPath(),
                       libexecPy.appendingPathComponent("python3").path)

        // CLI present but its libexec python missing: the bundle's.
        SplashInstaller.searchPathOverride = [cliBin.path]
        XCTAssertEqual(SplashInstaller.pythonPath(), bundlePython)

        // Bundle only: the bundle's.
        let empty = try makeEmptyDir("empty")
        SplashInstaller.searchPathOverride = [empty.path]
        XCTAssertEqual(SplashInstaller.pythonPath(), bundlePython)

        // Neither: nil.
        SplashInstaller.appBundleRoots = [empty]
        XCTAssertNil(SplashInstaller.pythonPath())
    }

    func testSuggestedModelsURLAndRefresh() throws {
        let bundle = try makeBundle(at: root)
        let tsv = bundle
            .appendingPathComponent("Contents/Resources/splash/install/suggested-models.tsv")
        let empty = try makeEmptyDir("empty")
        SplashInstaller.searchPathOverride = [empty.path]
        SplashInstaller.appBundleRoots = [root]

        // Bundle-only install: the bundle's tsv answers.
        try "unsloth/Alpha-GGUF:Q4\tAlpha · GGUF Q4\t24\t10\tfirst\n".write(
            to: tsv, atomically: true, encoding: .utf8)
        XCTAssertEqual(SplashModels.catalog.map(\.id), ["unsloth/Alpha-GGUF:Q4"])

        // An in-app install changes which file answers: the cache keys on
        // (path, mtime), so the picker sees the new catalog without a
        // relaunch.
        try "unsloth/Beta-GGUF:Q4\tBeta · GGUF Q4\t24\t10\tsecond\n".write(
            to: tsv, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: tsv.path)
        XCTAssertEqual(SplashModels.catalog.map(\.id), ["unsloth/Beta-GGUF:Q4"])
    }

    func testParseGitHubRelease() throws {
        let json = """
        {
          "tag_name": "v1.7.6",
          "assets": [
            {"name": "splash-1.7.6-arm64-macos26.tar.gz",
             "browser_download_url": "https://example.com/t.tar.gz",
             "digest": "sha256:aa11", "size": 10},
            {"name": "Splash-1.7.6.dmg",
             "browser_download_url": "https://example.com/Splash-1.7.6.dmg",
             "digest": "sha256:BB22", "size": 200},
            {"name": "Splash.dmg",
             "browser_download_url": "https://example.com/Splash.dmg",
             "size": 200},
            {"name": "SHA256SUMS",
             "browser_download_url": "https://example.com/SHA256SUMS", "size": 1}
          ]
        }
        """
        let release = try XCTUnwrap(SplashInstaller.parseGitHubRelease(Data(json.utf8)))
        XCTAssertEqual(release.version, "1.7.6")            // v stripped
        // Only the .dmg assets survive.
        XCTAssertEqual(release.assets.map(\.name), ["Splash-1.7.6.dmg", "Splash.dmg"])
        // The manifest is kept separately: it vouches for images with no
        // per-asset digest, and is not itself a .dmg.
        XCTAssertEqual(release.checksumsURL,
                       URL(string: "https://example.com/SHA256SUMS"))
        XCTAssertEqual(release.assets[0].sha256, "bb22")    // prefix stripped, lowercased
        XCTAssertNil(release.assets[1].sha256)              // older releases may carry none
        XCTAssertEqual(release.assets[0].size, 200)
        // Versioned asset first, versionless alias as fallback.
        XCTAssertEqual(release.asset(named: ["Splash-@V.dmg", "Splash.dmg"])?.name,
                       "Splash-1.7.6.dmg")
        XCTAssertEqual(release.asset(named: ["Splash.dmg"])?.name, "Splash.dmg")
        XCTAssertNil(release.asset(named: ["Nope-@V.dmg"]))
        // Garbage: nil.
        XCTAssertNil(SplashInstaller.parseGitHubRelease(Data("not json".utf8)))
    }

    func testVerifiedChecksumPrefersPerAssetDigest() async throws {
        let json = """
        {"tag_name": "v1.7.6", "assets": [
          {"name": "Splash-1.7.6.dmg",
           "browser_download_url": "https://example.com/Splash-1.7.6.dmg",
           "digest": "sha256:BB22"}
        ]}
        """
        let release = try XCTUnwrap(SplashInstaller.parseGitHubRelease(Data(json.utf8)))
        let asset = try XCTUnwrap(release.asset(named: ["Splash-@V.dmg"]))
        let sha = try await SplashInstaller.verifiedChecksum(for: asset, in: release) { _ in
            XCTFail("the manifest must not be fetched when the asset carries a digest")
            return Data()
        }
        XCTAssertEqual(sha, "bb22")
    }

    /// Regression: the fallback searched for SHA256SUMS inside the
    /// .dmg-filtered asset list, where it never appeared — every release
    /// without a per-asset digest was refused as unverified even though it
    /// published a usable manifest.
    func testVerifiedChecksumFallsBackToSumsManifest() async throws {
        let json = """
        {"tag_name": "v1.7.6", "assets": [
          {"name": "Splash-1.7.6.dmg",
           "browser_download_url": "https://example.com/Splash-1.7.6.dmg"},
          {"name": "SHA256SUMS",
           "browser_download_url": "https://example.com/SHA256SUMS"}
        ]}
        """
        let release = try XCTUnwrap(SplashInstaller.parseGitHubRelease(Data(json.utf8)))
        let asset = try XCTUnwrap(release.asset(named: ["Splash-@V.dmg"]))
        XCTAssertNil(asset.sha256, "the fixture must exercise the fallback path")
        let sums = Data(("E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855"
            + "  Splash-1.7.6.dmg\n").utf8)
        let sha = try await SplashInstaller.verifiedChecksum(for: asset, in: release) { _ in sums }
        XCTAssertEqual(sha, "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
                       "resolved from the manifest, lowercased")
    }

    func testVerifiedChecksumRefusesWithoutVouching() async throws {
        // No digest and no manifest at all.
        let bare = try XCTUnwrap(SplashInstaller.parseGitHubRelease(Data(
            #"{"tag_name":"v1.7.6","assets":[{"name":"Splash-1.7.6.dmg","browser_download_url":"https://example.com/Splash-1.7.6.dmg"}]}"#.utf8)))
        let asset = try XCTUnwrap(bare.asset(named: ["Splash-@V.dmg"]))
        do {
            _ = try await SplashInstaller.verifiedChecksum(for: asset, in: bare) { _ in Data() }
            XCTFail("must refuse: nothing vouches for the image")
        } catch DmgInstall.Failure.unverified {
            // expected
        }
        // A manifest that doesn't list the file is no vouch either.
        let listed = try XCTUnwrap(SplashInstaller.parseGitHubRelease(Data(
            #"{"tag_name":"v1.7.6","assets":[{"name":"Splash-1.7.6.dmg","browser_download_url":"https://example.com/Splash-1.7.6.dmg"},{"name":"SHA256SUMS","browser_download_url":"https://example.com/SHA256SUMS"}]}"#.utf8)))
        let other = try XCTUnwrap(listed.asset(named: ["Splash-@V.dmg"]))
        do {
            _ = try await SplashInstaller.verifiedChecksum(for: other, in: listed) { _ in
                Data("aa11  Other.dmg\n".utf8)
            }
            XCTFail("must refuse: the manifest doesn't list the image")
        } catch DmgInstall.Failure.unverified {
            // expected
        }
    }

    /// DMG jobs have no brew commands; `start(brew:)` must fail the run
    /// instead of indexing an empty command list.
    func testStartWithDMGJobDoesNotTrap() {
        let model = InstallModel()
        model.job = .installSplashDmg
        model.start(brew: "/bin/true")
        guard case .failed = model.phase else {
            return XCTFail("expected .failed, got \(model.phase)")
        }
    }

    func testAppBundleVersionOfPath() throws {
        let bundle = try makeBundle(at: root)
        let python = bundle
            .appendingPathComponent("Contents/Resources/splash/python/bin/python3")
        XCTAssertEqual(SplashProcess.appBundleVersion(of: python.path), "1.7.6")
        let engine = bundle
            .appendingPathComponent("Contents/Resources/splash/engine/splash")
        XCTAssertEqual(SplashProcess.appBundleVersion(of: engine.path), "1.7.6")
        XCTAssertNil(SplashProcess.appBundleVersion(of: "/usr/bin/python3"))
    }
}
