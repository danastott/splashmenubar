import XCTest
@testable import SplashMenuBar

/// The Settings Save serve-option comparison: the cache-derived
/// `--revision` value ("Pin model version" reads it live from the Hugging
/// Face cache) must not read as a user change, while the pin toggle — the
/// flag's presence or absence — must.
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
}
