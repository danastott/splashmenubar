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
}
