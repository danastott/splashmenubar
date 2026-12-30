import XCTest
@testable import SplashMenuBar

/// The shareable benchmark image: what goes on it, and when there is
/// nothing to share.
final class BenchmarkCardTests: XCTestCase {
    private func store(model: String? = "unsloth/Qwen3.8-27B-GGUF:UD-Q4_K_M",
                       samples: [Double] = [100, 200]) -> MetricsStore {
        let s = MetricsStore()
        s.state = .running
        s.readyModel = model
        s.tpsHistory = samples
        return s
    }

    private func snapshot(_ store: MetricsStore) -> BenchmarkSnapshot? {
        BenchmarkSnapshot.make(store: store, config: SplashConfig.default,
                               chip: "Apple M5 Max", memoryBytes: 36 << 30)
    }

    func testAveragesTheGraphedSamples() throws {
        let card = try XCTUnwrap(snapshot(store()))
        XCTAssertEqual(card.decodeTps, 150)
        XCTAssertEqual(card.peakDecodeTps, 200)
        XCTAssertEqual(card.memoryGB, 36)
        XCTAssertEqual(card.model, "Qwen3.8-27B")
        XCTAssertEqual(card.variant, "UD-Q4_K_M")
    }

    func testFallsBackToTheServerAverageWithoutSamples() throws {
        let s = store(samples: [])
        s.lifetimeTokensPerSecond = 88
        let card = try XCTUnwrap(snapshot(s))
        XCTAssertEqual(card.decodeTps, 88)
        XCTAssertNil(card.peakDecodeTps)
    }

    func testNothingToShareWithoutASpeedAModelOrAServer() {
        let stopped = store()
        stopped.state = .stopped
        for s in [store(samples: []), store(model: nil), stopped] {
            XCTAssertNil(snapshot(s))
            XCTAssertFalse(BenchmarkSnapshot.isAvailable(store: s, config: .default))
        }
        XCTAssertTrue(BenchmarkSnapshot.isAvailable(store: store(), config: .default))
    }

    func testALocalModelPathNeverReachesTheImage() {
        let name = BenchmarkSnapshot.modelName("/Users/someone/models/My-Model.gguf")
        XCTAssertEqual(name.model, "My-Model.gguf")
        XCTAssertNil(name.variant)
    }

    func testOnlyAReducedGPUShareIsMentioned() throws {
        let s = store()
        s.gpuSharePercent = 100
        XCTAssertNil(try XCTUnwrap(snapshot(s)).gpuSharePercent)
        s.gpuSharePercent = 70
        XCTAssertEqual(try XCTUnwrap(snapshot(s)).gpuSharePercent, 70)
    }

    @MainActor
    func testRendersA1200By630PNGAndCopiesIt() throws {
        let data = try XCTUnwrap(BenchmarkShare.png(XCTUnwrap(snapshot(store()))))
        let image = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(image.pixelsWide, 1200)
        XCTAssertEqual(image.pixelsHigh, 630)
        // A private pasteboard: the test must not clobber the user's.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(BenchmarkShare.copy(data, to: pasteboard))
        XCTAssertEqual(pasteboard.data(forType: .png), data)
    }
}
