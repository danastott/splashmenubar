import Foundation

/// The app's own GitHub releases, and updating the app through Homebrew
/// (`brew upgrade --cask splashmenubar`) when the user confirms.
enum AppUpdater {
    static let repo = "danastott/splashmenubar"
    static let tap = "danastott/tap"
    static let cask = "splashmenubar"

    /// The brew commands the update runs, in order: `brew tap` first
    /// (idempotent, but makes the cask resolvable even for a one-shot
    /// `brew install danastott/tap/splashmenubar` that never tapped it),
    /// `brew trust` (idempotent; Homebrew refuses to load casks from a
    /// tapped-but-untrusted tap, and the prompt can't be answered
    /// non-interactively), then `brew update` so a freshly published cask
    /// version is in the local index.
    static let updateCommands: [[String]] = [
        ["tap", tap],
        ["trust", tap],
        ["update"],
        ["upgrade", "--cask", cask],
    ]

    /// What the progress window shows ($ line, Copy Command).
    static var updateCommandLine: String {
        updateCommands.map { "brew " + $0.joined(separator: " ") }
            .joined(separator: " && ")
    }

    /// Installs the app once for a copy that isn't a Homebrew install yet.
    static var installCommand: String { "brew install \(tap)/\(cask)" }

    /// The command that fixes an "untrusted tap" refusal; surfaced in the
    /// update window when Homebrew refuses to load the cask.
    static var trustCommand: String { "brew trust \(tap)" }

    /// The app's release page, for the manual-install fallbacks.
    static let releasePage = URL(string: "https://github.com/\(repo)/releases")!

    /// Asset names for the app's own DMG, versioned first, then the
    /// versionless alias (a stable link target for the README).
    static let dmgAssetNames = ["SplashMenuBar-@V.dmg", "SplashMenuBar.dmg"]

    /// True when brew's output is the "untrusted tap" refusal
    /// (Homebrew 4.7+): `Error: Refusing to load cask ... from untrusted
    /// tap ...`.
    static func isUntrustedTapRefusal(_ output: String) -> Bool {
        output.contains("untrusted tap")
    }

    /// True when `brew upgrade --cask` exited 0 without upgrading because
    /// the tap's cask is the version already installed (`Warning: Not
    /// upgrading splashmenubar, the latest version is already installed`)
    /// — the release is out but the tap hasn't caught up.
    static func isUpgradeNoop(_ output: String) -> Bool {
        output.contains("Not upgrading") && output.contains("already installed")
    }

    /// Commands whose failure doesn't stop the chain: `brew trust` can't
    /// answer its prompt with stdin closed, so its exit status says nothing
    /// about whether the tap is trusted — the later `upgrade` is the
    /// authoritative check.
    static let bestEffortCommands: Set<[String]> = [["trust", tap]]

    /// The running app's version, from the bundle ("1.0.3").
    static var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0"
    }

    /// The newest app release (version + DMG assets), nil on any failure.
    static func fetchLatestRelease(timeout: TimeInterval = 5) async -> GitHubRelease? {
        await SplashInstaller.fetchGitHubRelease(repo: repo, timeout: timeout)
    }

    /// The newest app release, from this repository's GitHub releases
    /// ("v1.0.3" → "1.0.3"); nil on any network or parse failure.
    static func fetchLatestVersion(timeout: TimeInterval = 5) async -> String? {
        await fetchLatestRelease(timeout: timeout)?.version
    }

    /// The app is a Homebrew install, so a cask upgrade can reach it.
    /// Runs a process: keep it off the main thread.
    static func isInstalledViaHomebrew(brew: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: brew)
        p.arguments = ["list", "--cask", cask]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do {
            try p.run()
        } catch {
            return false
        }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

}
