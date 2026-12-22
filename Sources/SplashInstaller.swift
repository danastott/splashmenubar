import AppKit
import SwiftUI

/// Detects where `splash` is installed — the Homebrew PATH CLI
/// (`brew install incoai/tap/splash`) and/or the Splash.app bundle of a
/// DMG install — and installs or updates it when the user authorizes it.
enum SplashInstaller {

    /// Where the `splash` server comes from: the PATH CLI (Homebrew,
    /// pipx, …), the Splash.app bundle of a DMG install, or both — when
    /// both exist the CLI wins (it is what `brew upgrade` changes).
    enum SplashInstallSource: Equatable {
        case cli
        case app
        case both
    }

    static let formula = "incoai/tap/splash"
    static var installCommand: String { "brew install \(formula)" }

    /// The DMG install's release page, for the manual-install fallbacks.
    static let releasePage = URL(string: "https://github.com/incoai/splash/releases")!

    /// The same PATH the `splash serve` child gets (Homebrew and ~/.local/bin
    /// prepended), so detection matches what will actually be launched.
    /// Overridable in tests.
    static var searchPathOverride: [String]?

    static var searchPath: [String] {
        searchPathOverride
            ?? (SplashProcess.childEnvironment()["PATH"] ?? "").split(separator: ":").map(String.init)
    }

    static func locate(_ tool: String) -> String? {
        let fm = FileManager.default
        for dir in searchPath where !dir.isEmpty {
            let candidate = (dir as NSString).appendingPathComponent(tool)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate, isDirectory: &isDir),
               !isDir.boolValue,
               fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    /// Where a DMG install's Splash.app is looked for, /Applications first;
    /// overridable in tests.
    static var appBundleRoots: [URL]?

    /// The Splash.app bundle of a DMG install, if any: /Applications, then
    /// ~/Applications. Validated by the bundle id and by the server stack
    /// the DMG launch runs from (release.json, launcher, bundled python).
    static func appBundle() -> URL? {
        let fm = FileManager.default
        let roots = appBundleRoots ?? [
            URL(fileURLWithPath: "/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
        for root in roots {
            let bundle = root.appendingPathComponent("Splash.app")
            let info = NSDictionary(contentsOf: bundle
                .appendingPathComponent("Contents/Info.plist"))
            guard let id = info?["CFBundleIdentifier"] as? String,
                  id == "ai.inco.splash" else { continue }
            let stack = bundle.appendingPathComponent("Contents/Resources/splash")
            guard fm.fileExists(atPath: stack.appendingPathComponent("release.json").path),
                  fm.fileExists(atPath: stack.appendingPathComponent("install/launcher.py").path),
                  fm.isExecutableFile(atPath: stack.appendingPathComponent("python/bin/python3").path)
            else { continue }
            return bundle
        }
        return nil
    }

    /// True when the `splash` CLI is on the PATH — separate from the union
    /// `isSplashInstalled`, because the brew install job's success check
    /// must mean "splash is on the PATH" even when a bundle exists.
    static var isCLIInstalled: Bool { locate("splash") != nil }

    static var isSplashInstalled: Bool { installSource() != nil }

    /// The detected install source, nil when splash isn't installed. When
    /// both exist the CLI wins: it is what gets launched and what
    /// `brew upgrade` changes.
    static func installSource() -> SplashInstallSource? {
        let cli = isCLIInstalled
        let app = appBundle() != nil
        switch (cli, app) {
        case (true, true): return .both
        case (true, false): return .cli
        case (false, true): return .app
        case (false, false): return nil
        }
    }

    /// How to launch `splash serve` for this config, from an install of
    /// `launchVersion` — the version of the CLI or bundle about to run,
    /// which the 1.8.1 flags are gated on (nil = unknown: they are omitted,
    /// except bare `--strict-thinking`). The PATH CLI wins when it exists
    /// (it is what `brew upgrade` changes); otherwise the Splash.app (DMG)
    /// install's bundled interpreter and launcher run the same command, as
    /// the brew wrapper's `exec python -u launcher.py "$@"` does.
    /// `workingDirectory` is set for the bundle case (the launcher resolves
    /// its root from `__file__`, but a stable cwd avoids surprises).
    static func serveLaunch(_ config: SplashConfig, launchVersion: String?)
        -> (executable: String, arguments: [String], workingDirectory: URL?)? {
        if isCLIInstalled {
            return ("/usr/bin/env", config.serveArguments(launchVersion: launchVersion), nil)
        }
        guard let bundle = appBundle() else { return nil }
        let stack = bundle.appendingPathComponent("Contents/Resources/splash")
        let python = stack.appendingPathComponent("python/bin/python3").path
        let launcher = stack.appendingPathComponent("install/launcher.py").path
        guard FileManager.default.isExecutableFile(atPath: python),
              FileManager.default.fileExists(atPath: launcher) else { return nil }
        // `splash serve ...` minus the leading "splash"; the launcher takes
        // the rest.
        let arguments = ["-u", launcher]
            + Array(config.serveArguments(launchVersion: launchVersion).dropFirst())
        return (python, arguments, stack)
    }

    /// Whether the DMG path qualifies for this machine: Apple silicon and
    /// at least splash's current OS floor. The payload's own
    /// LSMinimumSystemVersion is re-validated after the download.
    static var dmgEligible: Bool {
        #if arch(arm64)
        if #available(macOS 26.4, *) { return true }
        return false
        #else
        return false
        #endif
    }

    /// Where a DMG install goes: /Applications when writable, else
    /// ~/Applications. DmgInstall re-checks writability and fails with
    /// guidance when neither is.
    static func appInstallDestination() -> URL {
        let apps = URL(fileURLWithPath: "/Applications")
        if FileManager.default.isWritableFile(atPath: apps.path) { return apps }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications")
    }

    static var brewPath: String? { locate("brew") }

    /// The python3 interpreter bundled with the installed splash — the CLI's
    /// (next to its libexec) or the Splash.app bundle's — nil when splash
    /// isn't installed or no interpreter is present. Runs no process.
    static func pythonPath() -> String? {
        let fm = FileManager.default
        if let splash = locate("splash") {
            let resolved = URL(fileURLWithPath: splash).resolvingSymlinksInPath()
            // <prefix>/bin/splash → <prefix>/libexec/python/bin/python3.
            let prefix = resolved.deletingLastPathComponent().deletingLastPathComponent()
            let candidate = prefix.appendingPathComponent("libexec/python/bin/python3")
            if fm.fileExists(atPath: candidate.path) { return candidate.path }
            // The CLI's interpreter is missing: fall through to the bundle.
        }
        if let bundle = appBundle() {
            let candidate = bundle.appendingPathComponent(
                "Contents/Resources/splash/python/bin/python3")
            return fm.isExecutableFile(atPath: candidate.path) ? candidate.path : nil
        }
        return nil
    }

    /// Version of the `splash` that would be launched: the PATH CLI's
    /// ("Splash 1.6.0" → "1.6.0"), else the Splash.app (DMG) bundle's.
    /// The CLI case runs a process; keep it off the main thread.
    static func installedVersion() -> String? {
        if let splash = locate("splash") {
            return SplashProcess.versionString(SplashProcess.runCapture(splash, ["--version"]))
        }
        return bundleVersion()
    }

    /// The Splash.app (DMG) install's version: its server stack's
    /// release.json, else the bundle's Info.plist. Runs no process.
    static func bundleVersion() -> String? {
        guard let bundle = appBundle() else { return nil }
        return bundleVersion(in: bundle)
    }

    /// The version of an explicit app bundle: its release.json's, else the
    /// bundle's CFBundleShortVersionString.
    static func bundleVersion(in bundle: URL) -> String? {
        let stack = bundle.appendingPathComponent("Contents/Resources/splash")
        if let data = try? Data(contentsOf: stack.appendingPathComponent("release.json")),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let v = obj["version"] as? String, !v.isEmpty {
            return v
        }
        let plist = bundle.appendingPathComponent("Contents/Info.plist")
        return NSDictionary(contentsOf: plist)?["CFBundleShortVersionString"] as? String
    }

    /// The newest release of `repo` — its version (v-stripped tag) and .dmg
    /// assets with their GitHub digests — nil on any network or parse
    /// failure.
    static func fetchGitHubRelease(repo: String, timeout: TimeInterval = 5) async -> GitHubRelease? {
        guard let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest")
        else { return nil }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("SplashMenuBar", forHTTPHeaderField: "User-Agent")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return parseGitHubRelease(data)
        } catch {
            return nil
        }
    }

    /// Parses a GitHub `releases/latest` payload: the v-stripped tag, the
    /// .dmg assets with their digests (the "sha256:" prefix stripped,
    /// lowercased), and the SHA256SUMS manifest's URL when the release
    /// publishes one; nil on a parse failure.
    static func parseGitHubRelease(_ data: Data) -> GitHubRelease? {
        struct Asset: Decodable {
            let name: String?
            let browser_download_url: String?
            let digest: String?
            let size: Int64?
        }
        struct Release: Decodable {
            let tag_name: String?
            let assets: [Asset]?
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              var tag = release.tag_name, !tag.isEmpty else { return nil }
        if tag.hasPrefix("v") { tag.removeFirst() }   // tolerate v-prefixed tags
        var assets: [DmgAsset] = []
        var checksumsURL: URL?
        for asset in release.assets ?? [] {
            // The manifest vouches for images whose assets carry no
            // per-asset digest. It is not a .dmg, so it never joins
            // `assets`; the DMG flows read it from here instead. (Searching
            // the .dmg-filtered list for it is what made the fallback
            // unreachable — verifiable releases were refused.)
            if asset.name == "SHA256SUMS",
               let raw = asset.browser_download_url,
               let url = URL(string: raw) {
                checksumsURL = url
                continue
            }
            guard asset.name?.hasSuffix(".dmg") == true,
                  let name = asset.name,
                  let raw = asset.browser_download_url,
                  let url = URL(string: raw) else { continue }
            var sha: String?
            if let digest = asset.digest, digest.hasPrefix("sha256:"),
               digest.count > "sha256:".count {
                sha = String(digest.dropFirst("sha256:".count)).lowercased()
            }
            assets.append(DmgAsset(name: name, url: url, size: asset.size, sha256: sha))
        }
        return GitHubRelease(version: tag, assets: assets, checksumsURL: checksumsURL)
    }

    /// The sha256 a release's SHA256SUMS asset lists for `fileName`
    /// (`sha256sum` format: "<hash>  <name>"; some tools prefix the name
    /// with `*` for binary mode); nil when the file isn't listed.
    static func sha256FromSums(_ data: Data, fileName: String) -> String? {
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "*" }).map(String.init)
            if parts.count >= 2, parts[0].count == 64, parts[1] == fileName {
                return parts[0].lowercased()
            }
        }
        return nil
    }

    /// The sha256 to verify a DMG asset against: its per-asset digest when
    /// the release lists one, else the digest the release's SHA256SUMS
    /// manifest lists for it (fetched through `fetch`). Throws `.unverified`
    /// when neither vouches for the image — installing unverified is
    /// refused.
    static func verifiedChecksum(for asset: DmgAsset, in release: GitHubRelease,
                                 fetch: (URL) async throws -> Data) async throws -> String {
        if let sha = asset.sha256 { return sha }
        guard let sumsURL = release.checksumsURL,
              let data = try? await fetch(sumsURL),
              let sha = sha256FromSums(data, fileName: asset.name) else {
            throw DmgInstall.Failure.unverified
        }
        return sha
    }

    /// Newest splash release (version + DMG assets), nil on any failure.
    static func fetchLatestRelease(timeout: TimeInterval = 5) async -> GitHubRelease? {
        await fetchGitHubRelease(repo: "incoai/splash", timeout: timeout)
    }

    /// Newest splash release version ("1.6.0"), nil on any failure.
    static func fetchLatestVersion(timeout: TimeInterval = 5) async -> String? {
        await fetchLatestRelease(timeout: timeout)?.version
    }
}

/// Splash version strings as `splash --version` and release tags report
/// them ("1.6.0"), compared segment by segment: numerically where both
/// sides are numbers, as strings otherwise.
enum SplashVersion {
    static func isNewer(_ a: String, over b: String) -> Bool {
        let sa = a.split(separator: ".", omittingEmptySubsequences: false)
        let sb = b.split(separator: ".", omittingEmptySubsequences: false)
        for i in 0..<max(sa.count, sb.count) {
            let x = i < sa.count ? sa[i] : ""
            let y = i < sb.count ? sb[i] : ""
            if x == y { continue }
            if let nx = Int(x), let ny = Int(y) { return nx > ny }
            return String(x) > String(y)
        }
        return false
    }

    /// Whether `version` is at least `minimum`, compared segment by segment
    /// numerically ("1.8.10" ≥ "1.8.2"): the version of the splash about to
    /// be launched decides which flags it knows, so nil or a malformed
    /// version (any segment that isn't a whole number) is false — callers
    /// omit the version-gated flags rather than guess. Unlike `isNewer`,
    /// this never falls back to a string comparison.
    static func isAtLeast(_ version: String?, _ minimum: String) -> Bool {
        guard let version,
              let v = Self.segments(version),
              let m = Self.segments(minimum)
        else { return false }
        for i in 0..<max(v.count, m.count) {
            let x = i < v.count ? v[i] : 0
            let y = i < m.count ? m[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    /// "1.8.10" → [1, 8, 10]; nil when any segment isn't a whole number.
    private static func segments(_ version: String) -> [Int]? {
        var out: [Int] = []
        for part in version.split(separator: ".", omittingEmptySubsequences: false) {
            guard let n = Int(part) else { return nil }
            out.append(n)
        }
        return out
    }
}

// MARK: - Install progress window

final class InstallModel: ObservableObject {
    enum Phase: Equatable {
        case running
        case succeeded
        case failed(String)
    }

    @Published var phase: Phase = .running
    @Published var output: String = ""
    /// True once `brew install` has been silent for a while — no error,
    /// just no output (a stalled network, or an Xcode license prompt brew
    /// can't show). The view shows a hint; the run keeps going.
    @Published var stalled = false

    /// True when the run failed on Homebrew's "untrusted tap" refusal:
    /// the view shows the `brew trust` command to run, and Copy Command
    /// copies it.
    @Published var trustRefusal = false

    private var proc: Process?
    private var cancelled = false
    private var lastOutputAt = Date()
    private var stallTimer: Timer?
    /// How long without output counts as a stall.
    private let stallAfter: TimeInterval = 5 * 60

    /// What the window is running; drives the wording and the success
    /// check.
    enum Job: Equatable {
        case installSplash
        case upgradeSplash
        case updateApp
        case installSplashDmg
        case updateSplashDmg
        case updateAppDmg
    }
    var job: Job = .installSplash

    /// True for the install jobs (vs the update jobs): the success button
    /// offers to start the server.
    var isInstallJob: Bool {
        if case .installSplash = job { return true }
        if case .installSplashDmg = job { return true }
        return false
    }

    /// The DMG job's shape; set before `startDmg`.
    struct DmgWork {
        /// Fetches the release the DMG comes from (splash's or the app's).
        let fetch: @Sendable () async -> GitHubRelease?
        /// Asset names in priority order; "@V" = the release's version.
        let assetNames: [String]
        /// The .app payload inside the image and where it goes.
        let payloadApp: String
        let destination: URL
        /// The payload's expected bundle id (the release must match it).
        let bundleID: String
        /// Where the release page points, for manual-install fallbacks.
        let releasePage: URL
        /// Runs just before the bundle swap: stops anything that reads
        /// from the bundle it is about to replace (a server the app
        /// started), so the swap can't race it. Nil for plain installs.
        var beforeSwap: (@Sendable () async -> Void)? = nil
    }
    private var dmgRun: DmgInstall?
    /// The last download-progress step reported, so lines don't flood.
    private var progressStep = -1

    /// The command(s) the window shows ($ line, Copy Command).
    var commandLine: String = SplashInstaller.installCommand

    var runningTitle: String {
        switch job {
        case .installSplash: return String(localized: "Installing splash with Homebrew…")
        case .upgradeSplash: return String(localized: "Updating splash with Homebrew…")
        case .updateApp: return String(localized: "Updating Splash Menu Bar with Homebrew…")
        case .installSplashDmg: return String(localized: "Installing splash from the DMG…")
        case .updateSplashDmg: return String(localized: "Updating splash from the DMG…")
        case .updateAppDmg: return String(localized: "Updating Splash Menu Bar from the DMG…")
        }
    }

    var doneTitle: String {
        switch job {
        case .installSplash, .installSplashDmg: return String(localized: "splash is installed")
        case .upgradeSplash, .updateSplashDmg: return String(localized: "splash is updated")
        case .updateApp, .updateAppDmg: return String(localized: "Splash Menu Bar is updated")
        }
    }

    /// The brew commands still to run, after the one launched (head = next).
    private var pendingCommands: [[String]] = []

    /// Runs the job's brew command(s) with stdin closed so they can never
    /// block on a prompt. Install additionally requires `splash` on the
    /// PATH at the end; a clean exit of the last command suffices for the
    /// rest.
    func start(brew: String) {
        let commands: [[String]]
        switch job {
        case .installSplash:
            commands = [["install", SplashInstaller.formula]]
        case .upgradeSplash:
            commands = [["upgrade", SplashInstaller.formula]]
        case .updateApp:
            commands = AppUpdater.updateCommands
        case .installSplashDmg, .updateSplashDmg, .updateAppDmg:
            commands = []   // DMG jobs run through startDmg, not here.
        }
        guard let first = commands.first else {
            phase = .failed("This job does not run a Homebrew command.")
            return
        }
        commandLine = commands.map { "brew " + $0.joined(separator: " ") }
            .joined(separator: " && ")
        pendingCommands = Array(commands.dropFirst())
        output = "$ \(commandLine)\n"
        phase = .running
        stalled = false
        trustRefusal = false
        lastOutputAt = Date()
        launch(brew: brew, args: first)
    }

    /// Spawns one brew invocation; the termination handler starts the next
    /// pending command or finishes the run.
    private func launch(brew: String, args: [String]) {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: brew)
        p.arguments = args
        var env = SplashProcess.childEnvironment()
        env["NONINTERACTIVE"] = "1"
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        env["HOMEBREW_COLOR"] = nil
        env["HOMEBREW_NO_COLOR"] = "1"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = pipe
        p.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else {
                h.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async {
                self?.output += text
                self?.lastOutputAt = Date()
                self?.stalled = false
            }
        }
        p.terminationHandler = { [weak self] finished in
            pipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self else { return }
                self.stopStallTimer()
                self.proc = nil
                if self.cancelled {
                    self.phase = .failed(self.job == .installSplash
                                         ? "Installation cancelled." : "Update cancelled.")
                } else if finished.terminationStatus == 0 {
                    if let next = self.pendingCommands.first {
                        self.pendingCommands.removeFirst()
                        self.output += "\n$ brew \(next.joined(separator: " "))\n"
                        self.launch(brew: brew, args: next)
                    } else if self.job == .updateApp,
                              AppUpdater.isUpgradeNoop(self.output) {
                        // Exit 0, but nothing was upgraded: don't report
                        // success (and don't offer a restart into the same
                        // version).
                        self.phase = .failed("Homebrew has no newer Splash Menu Bar yet: its tap still offers the version you have. Try again later, or update from the DMG on the release page.")
                    } else if self.job == .installSplash,
                              !SplashInstaller.isCLIInstalled {
                        self.phase = .failed("Homebrew finished, but `splash` still isn't on the PATH.")
                    } else {
                        self.phase = .succeeded
                    }
                } else if AppUpdater.bestEffortCommands.contains(args),
                          let next = self.pendingCommands.first {
                    // brew trust failed (it can't prompt with stdin
                    // closed) — continue; the upgrade below decides.
                    self.pendingCommands.removeFirst()
                    self.output += "\n$ brew \(next.joined(separator: " "))\n"
                    self.launch(brew: brew, args: next)
                } else if AppUpdater.isUntrustedTapRefusal(self.output) {
                    // Homebrew 4.7+ won't load a cask from a tap the user
                    // hasn't trusted; trust can't be answered
                    // non-interactively, so hand the user the command.
                    self.commandLine = AppUpdater.trustCommand
                    self.trustRefusal = true
                    self.phase = .failed(String(
                        localized: "Homebrew refuses to load the cask from an untrusted tap"))
                } else {
                    self.phase = .failed("brew exited with status \(finished.terminationStatus).")
                }
            }
        }

        proc = p
        do {
            try p.run()
            startStallTimer()
        } catch {
            proc = nil
            phase = .failed("Couldn't launch Homebrew: \(error.localizedDescription)")
        }
    }

    func cancel() {
        if let p = proc, p.isRunning {
            cancelled = true
            p.terminate()
            return
        }
        if let run = dmgRun {
            cancelled = true
            run.cancel()
        }
    }

    /// Runs a DMG job: fetch the release, pick the asset, and install the
    /// payload — the non-brew sibling of `start(brew:)`.
    func startDmg(_ work: DmgWork) {
        commandLine = work.releasePage.absoluteString
        output = String(localized: "Fetching the newest release…") + "\n"
        phase = .running
        stalled = false
        trustRefusal = false
        progressStep = -1
        lastOutputAt = Date()
        let run = DmgInstall()
        dmgRun = run
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                guard let release = await work.fetch() else {
                    throw DmgInstall.Failure.download(
                        String(localized: "The release check failed; check the connection and try again."))
                }
                guard let selected = release.asset(named: work.assetNames) else {
                    throw DmgInstall.Failure.unverified
                }
                // Older releases may not list a per-asset digest; the
                // release's SHA256SUMS asset vouches for the image. Without
                // either, installing unverified is refused.
                let sha = try await SplashInstaller.verifiedChecksum(
                    for: selected, in: release) { url in
                    try await URLSession.shared.data(from: url).0
                }
                let asset = DmgAsset(name: selected.name, url: selected.url,
                                     size: selected.size, sha256: sha)
                try await run.run(asset: asset,
                                  payloadApp: work.payloadApp,
                                  destination: work.destination,
                                  expectedVersion: release.version,
                                  bundleID: work.bundleID,
                                  beforeSwap: work.beforeSwap,
                                  onLine: { self.appendLine($0) },
                                  onProgress: { self.reportProgress(frac: $0,
                                                                    written: $1,
                                                                    total: $2) })
                self.finishDmgRun()
            } catch let failure as DmgInstall.Failure {
                self.failDmgRun(failure, work: work)
            } catch {
                self.failDmgRun(.download(error.localizedDescription), work: work)
            }
        }
    }

    private func appendLine(_ line: String) {
        output += line + "\n"
        lastOutputAt = Date()
        stalled = false
    }

    /// Forwards download progress, at most one line per 10% step.
    private func reportProgress(frac: Double, written: Int64, total: Int64) {
        lastOutputAt = Date()
        stalled = false
        let step = Int(frac * 10)
        guard step != progressStep else { return }
        progressStep = step
        appendLine(String(format: String(localized: "Downloaded %@ of %@"),
                          Self.humanBytes(written), Self.humanBytes(total)))
    }

    static func humanBytes(_ n: Int64) -> String {
        let mb = Double(n) / Double(1 << 20)
        if mb >= 1000 { return String(format: "%.0f GB", mb / 1000) }
        if mb >= 10 { return String(format: "%.0f MB", mb) }
        return String(format: "%.1f MB", mb)
    }

    private func finishDmgRun() {
        // A cancel landing mid-swap still completed the install: report
        // the swap's outcome, not the cancel.
        let swapped = dmgRun?.swapCompleted ?? false
        dmgRun = nil
        if cancelled && !swapped {
            phase = .failed(isInstallJob ? "Installation cancelled." : "Update cancelled.")
            return
        }
        // DmgInstall swapped the payload into place only after it verified,
        // so a clean completion means it is installed.
        phase = .succeeded
    }

    private func failDmgRun(_ failure: DmgInstall.Failure, work: DmgWork) {
        dmgRun = nil
        let wasCancelled: Bool
        if case .cancelled = failure { wasCancelled = true } else { wasCancelled = false }
        if cancelled || wasCancelled {
            phase = .failed(isInstallJob ? "Installation cancelled." : "Update cancelled.")
            return
        }
        switch failure {
        case .unverified:
            // Never install an image whose checksum the release doesn't
            // vouch for; point at the release page instead.
            commandLine = work.releasePage.absoluteString
            if job == .updateAppDmg {
                phase = .failed(String(localized: "This release has no DMG that Splash Menu Bar can install. Download it from the release page:"))
            } else {
                phase = .failed(String(localized: "This release has no verified DMG to install (no checksum). Download it from the release page:"))
            }
        case .download(let detail):
            phase = .failed(detail)
        case .checksumMismatch(let expected, let actual):
            // The digests are technical detail; appended untranslated.
            phase = .failed(String(localized: "The download's checksum doesn't match the release; the file may be damaged or tampered with.")
                            + "\nExpected: \(expected)\nActual: \(actual)")
        case .notEnoughSpace:
            phase = .failed(String(format: String(localized: "Not enough free space to download and install %@"), work.payloadApp))
        case .destinationNotWritable:
            phase = .failed(String(localized: "Neither /Applications nor ~/Applications is writable; install the app manually."))
        case .payloadMissing:
            phase = .failed(String(format: String(localized: "The DMG doesn't contain %@"), work.payloadApp))
        case .bundleIDMismatch(let found):
            phase = .failed(String(format: String(localized: "The app in the DMG isn't the expected one (it identifies as %@)."), found))
        case .versionMismatch(let expected, let found):
            phase = .failed(String(format: String(localized: "The app in the DMG doesn't match this release: expected %@, found %@"), expected, found))
        case .osFloor(let required, let running):
            phase = .failed(String(format: String(localized: "The app in the DMG needs macOS %@ or later; this Mac runs %@."), required, running))
        case .signatureFailed:
            phase = .failed(String(localized: "The app in the DMG didn't pass the code signature check."))
        case .mountFailed(let detail):
            phase = .failed(detail)
        case .stageFailed(let detail):
            phase = .failed(String(format: String(localized: "Couldn't install to %@: %@"), work.destination.path, detail))
        case .cancelled:
            phase = .failed(isInstallJob ? "Installation cancelled." : "Update cancelled.")
        }
    }

    /// While the install runs, note it when brew has printed nothing for a
    /// long time — the usual causes are a stalled network or an Xcode
    /// license brew can't prompt for non-interactively.
    private func startStallTimer() {
        stopStallTimer()
        stallTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            guard let self, self.phase == .running else { return }
            if Date().timeIntervalSince(self.lastOutputAt) >= self.stallAfter {
                self.stalled = true
            }
        }
    }

    private func stopStallTimer() {
        stallTimer?.invalidate()
        stallTimer = nil
    }
}

struct InstallView: View {
    @ObservedObject var model: InstallModel
    let onFinish: (_ installed: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                switch model.phase {
                case .running:
                    ProgressView().controlSize(.small)
                    Text(model.runningTitle).font(.headline)
                case .succeeded:
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                    Text(model.doneTitle).font(.headline)
                case .failed(let reason):
                    Image(systemName: "xmark.octagon.fill").foregroundColor(.red)
                    Text(reason).font(.headline)
                }
            }

            if model.stalled {
                Text("No output for 5 minutes — brew may be waiting on the network, or on an Xcode license it can't ask for (run `sudo xcodebuild -license accept` in Terminal). The run keeps going; Cancel if it never finishes.")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            if model.trustRefusal {
                Text("Run this in a terminal, then update again:\n    brew trust danastott/tap\n(brew trust --cask danastott/tap/splashmenubar trusts just this cask.)")
                    .font(.system(size: 11))
                    .foregroundColor(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            ScrollViewReader { reader in
                ScrollView {
                    Text(model.output)
                        .font(.system(.caption, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(8)
                        .id("log")
                }
                .background(Color(nsColor: .textBackgroundColor))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                .onChange(of: model.output) { _ in
                    reader.scrollTo("log", anchor: .bottom)
                }
            }

            HStack {
                if case .failed = model.phase {
                    Button("Copy Command") { copyCommand(model.commandLine) }
                }
                Spacer()
                switch model.phase {
                case .running:
                    Button("Cancel") { model.cancel() }
                case .succeeded:
                    Button(model.isInstallJob ? "Start Splash" : "Done") { onFinish(true) }
                        .keyboardShortcut(.defaultAction)
                case .failed:
                    Button("Close") { onFinish(false) }
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(16)
        .frame(width: 560, height: 360)
    }
}

func copyCommand(_ command: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(command, forType: .string)
}
