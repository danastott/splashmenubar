import XCTest
@testable import SplashMenuBar

final class MetricsViewTests: XCTestCase {
    private func makeStore() -> MetricsStore {
        let store = MetricsStore()
        store.state = .running
        store.endpointAlive = true
        store.endpointReady = true
        store.readyModel = "owner/repo"
        return store
    }

    private func headerHelp(_ store: MetricsStore) -> String {
        MetricsView(store: store, config: .default,
                    settings: SettingsModel(config: .default),
                    onAction: { _ in }).statusHelp
    }

    func testStatusHelpShowsServerVersion() {
        let store = makeStore()
        store.serverVersion = "1.6.0"
        XCTAssertEqual(
            headerHelp(store),
            "Green: splash is running and ready for requests.\nsplash 1.6.0")
        // No server version known yet: the plain status line.
        store.serverVersion = nil
        XCTAssertEqual(
            headerHelp(store),
            "Green: splash is running and ready for requests.")
    }

    func testStatusHelpStartingUpShowsServerVersion() {
        let store = makeStore()
        store.state = .starting
        store.endpointReady = false
        store.readyModel = nil
        store.serverVersion = "1.5.0"
        XCTAssertEqual(
            headerHelp(store),
            "Yellow: splash is starting (downloading or loading the model).\nsplash 1.5.0")
    }

    private func view(_ store: MetricsStore) -> MetricsView {
        MetricsView(store: store, config: .default,
                    settings: SettingsModel(config: .default),
                    onAction: { _ in })
    }

    func testTokGaugeScaleAutoScalesAbove100() {
        let store = makeStore()
        store.tpsHistory = [40, 55]
        store.liveTokensPerSecond = 180
        // The old hard-coded 100 pinned the ring; now full ring = 200,
        // the round number at or above the peak.
        XCTAssertEqual(view(store).tpsScale, 200)
    }

    func testTokGaugeScaleKeeps100ForSlowerServers() {
        let store = makeStore()
        store.tpsHistory = [60, 80]
        store.liveTokensPerSecond = 90
        XCTAssertEqual(view(store).tpsScale, 100)
    }

    func testTokGaugeScaleUsesWindowMaxWhenIdle() {
        let store = makeStore()
        // No live batch (idle): the ring still scales to the window's peak,
        // so an old burst keeps the ring readable.
        store.tpsHistory = [120, 149]
        XCTAssertEqual(view(store).tpsScale, 150)
    }

    func testTokGaugeScaleIgnoresSamplesOutsideWindow() {
        let store = makeStore()
        // The default window is 150 samples; the oldest one is out of it.
        store.tpsHistory = [999] + Array(repeating: 40.0, count: 150)
        XCTAssertEqual(view(store).tpsScale, 40)
    }

    func testTokGaugeScaleWithNoData() {
        let store = makeStore()
        XCTAssertEqual(view(store).tpsScale, 1)
    }

    func testTokGaugeAverageIsWindowAverage() {
        let store = makeStore()
        XCTAssertNil(view(store).tpsAverage, "no samples: no average yet")
        store.tpsHistory = [4, 8]
        XCTAssertEqual(view(store).tpsAverage, 6)
    }

    func testTokGaugeAverageIgnoresSamplesOutsideWindow() {
        let store = makeStore()
        // The default window is 150 samples; the oldest outlier is out of it.
        store.tpsHistory = [999] + Array(repeating: 40.0, count: 150)
        XCTAssertEqual(view(store).tpsAverage, 40)
    }

    /// Runs `body` off the main thread and fails if it doesn't finish
    /// within `timeout` — the shape a hang regression needs: a test that
    /// wedges instead of failing would time out CI without pointing
    /// anywhere. (A hung helper thread is harmless here; the process exits
    /// after the run.)
    private func assertTerminates(within timeout: TimeInterval,
                                  _ body: @escaping () -> Void) {
        let done = DispatchSemaphore(value: 0)
        let work = DispatchWorkItem { body(); done.signal() }
        DispatchQueue.global().async(execute: work)
        if done.wait(timeout: .now() + timeout) == .timedOut {
            XCTFail("did not finish within \(timeout)s — infinite loop")
        }
    }

    func testSparklineAxisTerminatesOnDegenerateInput() {
        // Each of these used to hang the main thread inside axis's stride:
        // ±∞/NaN slipped past (or bypassed) the `> 0` guard, values near
        // the Double max overflowed `top` to +∞, and a denormal's step
        // collapsed to 0. All degrade to the default axis now. (JSON can
        // carry the huge-finite cases; JSONDecoder rejects ±∞/NaN outright,
        // so the store's isFinite gate is defense against future sources.)
        let degenerate: [(String, Double)] = [
            ("+infinity", .infinity),
            ("-infinity", -.infinity),
            ("NaN", .nan),
            ("Double max overflows the axis top", .greatestFiniteMagnitude),
            ("denormal", .leastNonzeroMagnitude),
        ]
        for (label, value) in degenerate {
            assertTerminates(within: 2) {
                let axis = Sparkline.axis(for: value)
                XCTAssertEqual(axis.max, 1, "\(label): expected the default axis")
                XCTAssertEqual(axis.ticks, [0, 0.5, 1], label)
            }
        }
    }

    func testSparklineAxisNormalPathUnchanged() {
        let axis = Sparkline.axis(for: 180)
        XCTAssertEqual(axis.max, 200)
        XCTAssertEqual(axis.ticks, [0, 50, 100, 150, 200])
    }

    /// A finite but absurd `/status` rate (1e20 tok/s passes the store's
    /// `isFinite, > 0` gate) reaches the axis as integral ticks beyond
    /// Int's range; `String(Int(tick))` trapped on them and crashed the
    /// app.
    func testSparklineLabelsSurviveTicksBeyondIntRange() {
        for peak in [1e19, 1e20, 1e300] {
            let labels = Sparkline.axis(for: peak).ticks.map(Sparkline.label)
            XCTAssertFalse(labels.isEmpty, "peak \(peak)")
            XCTAssertEqual(labels.first, "0", "peak \(peak)")
            XCTAssertTrue(labels.allSatisfy { Double($0) != nil }, "\(labels)")
        }
        XCTAssertEqual(Sparkline.label(1e20), "100000000000000000000")
        XCTAssertEqual(Sparkline.label(-1e20), "-100000000000000000000")
        // 2^63 is the first integral Double Int cannot hold.
        XCTAssertEqual(Sparkline.label(9_223_372_036_854_775_808), "9223372036854775808")
        // Ordinary values keep their formatting.
        XCTAssertEqual(Sparkline.label(180), "180")
        XCTAssertEqual(Sparkline.label(2.5), "2.5")
        XCTAssertEqual(Sparkline.label(0), "0")
    }

    /// The prefill graph's ticks run into the thousands ("2000"); a gutter
    /// fixed at three digits' width wrapped them onto two lines. The gutter
    /// grows with the widest tick label and keeps its old width for the
    /// three-digit axes.
    func testSparklineGutterFitsTheWidestTickLabel() {
        func gutter(forPeak peak: Double) -> CGFloat {
            Sparkline.gutter(forLabels: Sparkline.axis(for: peak).ticks.map(Sparkline.label))
        }
        XCTAssertEqual(gutter(forPeak: 180), 26, "three digits keep today's width")
        XCTAssertEqual(gutter(forPeak: 0), 26, "the default 0 / 0.5 / 1 axis too")
        XCTAssertGreaterThan(gutter(forPeak: 1_900), gutter(forPeak: 180))
        XCTAssertGreaterThan(gutter(forPeak: 19_000), gutter(forPeak: 1_900))
        XCTAssertEqual(Sparkline.gutter(forLabels: []), 26)
    }

    func testAppUpdateAvailableOnlyForNewerReleases() {
        let store = makeStore()
        store.appInstalledVersion = "1.0.3"
        XCTAssertFalse(store.appUpdateAvailable, "no check result yet")
        store.appLatestVersion = "1.0.3"
        XCTAssertFalse(store.appUpdateAvailable, "same version")
        // Numeric compare, not string: "1.0.10" sorts below "1.0.3" as text.
        store.appLatestVersion = "1.0.10"
        XCTAssertTrue(store.appUpdateAvailable)
        store.appInstalledVersion = "1.1.0"
        XCTAssertFalse(store.appUpdateAvailable, "already newer")
    }

    // MARK: - Server-reported diagnostics (splash 1.8.1+)

    func testGpuShareRowOnlyWhileTheServerReportsAShareBelow100() {
        // No report: splash older than 1.8.1, or a poll that omits the block.
        XCTAssertNil(MetricsView.gpuShareRow(percent: nil, pausedMs: nil))
        XCTAssertNil(MetricsView.gpuShareRow(percent: nil, pausedMs: 5000))
        // 100 is the server's default — full tilt, nothing to report.
        XCTAssertNil(MetricsView.gpuShareRow(percent: 100, pausedMs: nil))
        XCTAssertNil(MetricsView.gpuShareRow(percent: 100, pausedMs: 5000))
        XCTAssertEqual(MetricsView.gpuShareRow(percent: 75, pausedMs: nil)?.value, "75%")
        XCTAssertEqual(MetricsView.gpuShareRow(percent: 50, pausedMs: nil)?.value, "50%")
    }

    func testGpuShareTooltipAddsTheHumanizedPausedTime() {
        let plain = MetricsView.gpuShareRow(percent: 75, pausedMs: nil)!
        let paused = MetricsView.gpuShareRow(percent: 75, pausedMs: 75_000)!
        XCTAssertEqual(paused.value, "75%")
        // The base sentence, then the paused time as its own sentence —
        // 75 s formats as "1m 15s", locale-independent.
        XCTAssertTrue(paused.help.hasPrefix(plain.help))
        XCTAssertTrue(paused.help.hasSuffix(" Paused 1m 15s since start."))
    }

    func testStrictThinkingRowOnlyForReportedAutoAndOn() {
        XCTAssertNil(MetricsView.strictThinkingRow(mode: nil))
        XCTAssertNil(MetricsView.strictThinkingRow(mode: "off"))
        XCTAssertNil(MetricsView.strictThinkingRow(mode: ""))
        // The value is the server's raw mode string, like the ANE row.
        XCTAssertEqual(MetricsView.strictThinkingRow(mode: "auto")?.value, "auto")
        XCTAssertEqual(MetricsView.strictThinkingRow(mode: "on")?.value, "on")
    }

    func testPausedTextHumanizesMilliseconds() {
        XCTAssertEqual(MetricsView.pausedText(850), "850 ms")
        // "12.3 s": the decimal separator follows the test machine's
        // locale, so only the shape is asserted (as in MenuBarDisplayTests).
        let seconds = MetricsView.pausedText(12_345)
        XCTAssertTrue(seconds.hasPrefix("12"))
        XCTAssertTrue(seconds.hasSuffix(" s"))
        XCTAssertEqual(MetricsView.pausedText(75_000), "1m 15s")
        XCTAssertEqual(MetricsView.pausedText(7_300_000), "2h 1m")
    }
}
