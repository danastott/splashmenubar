import XCTest
@testable import SplashMenuBar

/// The app's own DMG update helpers: asset selection for the versioned
/// DMG and its versionless alias.
final class AppUpdaterTests: XCTestCase {
    func testDmgAssetNamesPreferVersioned() {
        let release = GitHubRelease(
            version: "1.2.3",
            assets: [
                DmgAsset(name: "SplashMenuBar.dmg",
                         url: URL(string: "https://example.com/SplashMenuBar.dmg")!,
                         size: nil, sha256: "aa"),
                DmgAsset(name: "SplashMenuBar-1.2.3.dmg",
                         url: URL(string: "https://example.com/SplashMenuBar-1.2.3.dmg")!,
                         size: nil, sha256: "bb"),
            ])
        // The versioned asset wins even though the alias is listed first.
        XCTAssertEqual(release.asset(named: AppUpdater.dmgAssetNames)?.name,
                       "SplashMenuBar-1.2.3.dmg")
        XCTAssertEqual(release.asset(named: ["SplashMenuBar.dmg"])?.name, "SplashMenuBar.dmg")
    }

    /// brew exits 0 when the tap's cask is the installed version; the
    /// window must not call that an update.
    func testUpgradeNoopIsDetected() {
        XCTAssertTrue(AppUpdater.isUpgradeNoop(
            "$ brew upgrade --cask splashmenubar\nWarning: Not upgrading splashmenubar, the latest version is already installed\n"))
        XCTAssertFalse(AppUpdater.isUpgradeNoop(
            "==> Upgrading 1 outdated package:\nsplashmenubar 1.1.11 -> 1.1.12\n==> Upgrading splashmenubar\n"))
    }
}
