import XCTest
@testable import SplashMenuBar

final class MetricsViewTests: XCTestCase {
    override func setUp() {
        super.setUp()
        // The API key lives in the Keychain in production; these tests
        // read an empty in-memory one, never the real store.
        APIKeyStore.override = .some(nil)
    }

    override func tearDown() {
        APIKeyStore.override = nil
        super.tearDown()
    }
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

    // MARK: - Flyout quick changes (Energy mode, Free memory, Loop
    //          adapter, Thinking budget)

    /// The Energy mode row is a control now, so it shows at 100% too —
    /// only a server that reports no share at all hides it. The value is
    /// the server's share read the way Settings' picker reads it.
    func testEnergyModeRowShowsWheneverTheServerReportsAShare() {
        // No report: splash older than 1.8.1, or a poll that omits the block.
        XCTAssertNil(MetricsView.energyModeRow(percent: nil, pausedMs: nil))
        XCTAssertNil(MetricsView.energyModeRow(percent: nil, pausedMs: 5000))
        // 100 is the server's default, and a share the row can offer.
        XCTAssertEqual(MetricsView.energyModeRow(percent: 100, pausedMs: nil)?.value,
                       MetricsView.energyModeLabel(100))
        XCTAssertEqual(MetricsView.energyModeLabel(100), "High Performance (100%)")
        XCTAssertEqual(MetricsView.energyModeLabel(75), "Balanced (75%)")
        XCTAssertEqual(MetricsView.energyModeLabel(50), "Power Saver (50%)")
        // A share the picker doesn't offer reads as its own percentage.
        XCTAssertEqual(MetricsView.energyModeRow(percent: 60, pausedMs: nil)?.value, "60%")
        XCTAssertEqual(MetricsView.energyModeLabel(60), "60%")
    }

    /// The row keeps the old GPU share row's tooltip: the base sentence,
    /// plus the humanized paused time when the server is below 100% and
    /// reports the paused time.
    func testEnergyModeTooltipAddsTheHumanizedPausedTime() {
        let plain = MetricsView.energyModeRow(percent: 75, pausedMs: nil)!
        let paused = MetricsView.energyModeRow(percent: 75, pausedMs: 75_000)!
        XCTAssertEqual(paused.value, MetricsView.energyModeLabel(75))
        // The base sentence, then the paused time as its own sentence —
        // 75 s formats as "1m 15s", locale-independent.
        XCTAssertTrue(paused.help.hasPrefix(plain.help))
        XCTAssertTrue(paused.help.hasSuffix(" Paused 1m 15s since start."))
        // At full tilt there is nothing paused to owe: no extra sentence.
        let full = MetricsView.energyModeRow(percent: 100, pausedMs: 75_000)!
        XCTAssertEqual(full.help, plain.help)
    }

    /// The Energy mode menu's rows: the three presets Settings offers, in
    /// the picker's order. A share that is none of them gets a row of its
    /// own (so the checkmark lands somewhere true); a nil share — a
    /// server reporting no block — gets no checkmark anywhere.
    func testEnergyModeChoicesCheckTheCurrentShare() {
        func labels(_ current: Int?) -> [String] {
            MetricsView.energyModeChoices(current: current).map(\.label)
        }
        let presets = labels(100)
        XCTAssertEqual(presets.count, 3)
        XCTAssertEqual(presets, [MetricsView.energyModeLabel(100),
                                 MetricsView.energyModeLabel(75),
                                 MetricsView.energyModeLabel(50)])
        // A non-preset share is offered as its own row, first.
        let odd = MetricsView.energyModeChoices(current: 60)
        XCTAssertEqual(odd.count, 4)
        XCTAssertEqual(odd.first?.percent, 60)
        XCTAssertEqual(odd.first?.label, "60%")
        // Percentages, so the checkmark can be matched on a value.
        XCTAssertEqual(MetricsView.energyModeChoices(current: 75).map(\.percent), [100, 75, 50])
        // A nil share offers the presets with no row standing for it.
        XCTAssertEqual(MetricsView.energyModeChoices(current: nil).map(\.percent), [100, 75, 50])
    }

    /// Picking the share the server already runs changes nothing; picking
    /// any other — including the config's own value while the server runs
    /// something else — must be sent.
    func testEnergyModeIsCurrentFollowsTheServerWhileItRuns() {
        // Server up at 75 while the config says default (an adopted or
        // hand-started server): 100 is a real change, 75 is not.
        XCTAssertFalse(MetricsView.energyModeIsCurrent(100, serverShare: 75, configShare: nil, running: true))
        XCTAssertTrue(MetricsView.energyModeIsCurrent(75, serverShare: 75, configShare: nil, running: true))
        // The server reports nothing: fall back to the config's share.
        XCTAssertTrue(MetricsView.energyModeIsCurrent(100, serverShare: nil, configShare: nil, running: true))
        XCTAssertFalse(MetricsView.energyModeIsCurrent(50, serverShare: nil, configShare: 75, running: true))
        // No server: only what the next Start would use counts.
        XCTAssertTrue(MetricsView.energyModeIsCurrent(100, serverShare: 75, configShare: nil, running: false))
        XCTAssertFalse(MetricsView.energyModeIsCurrent(50, serverShare: 100, configShare: 75, running: false))
        XCTAssertTrue(MetricsView.energyModeIsCurrent(75, serverShare: nil, configShare: 75, running: false))
    }

    /// The persisted Energy mode: the picked share lands on `gpuShare`,
    /// and 100 — the server's own default — clears it, which is what
    /// Settings' "Server default" writes and what the start then omits.
    func testConfigWithEnergyModeSetsOrClearsGpuShare() {
        let base = SplashConfig.default
        XCTAssertNil(base.gpuShare)
        XCTAssertEqual(MetricsView.configWithEnergyMode(base, percent: 75).gpuShare, 75)
        XCTAssertEqual(MetricsView.configWithEnergyMode(base, percent: 50).gpuShare, 50)
        XCTAssertNil(MetricsView.configWithEnergyMode(base, percent: 100).gpuShare)
        // A config already holding a share is overwritten, not added to.
        var preset = base
        preset.gpuShare = 50
        XCTAssertNil(MetricsView.configWithEnergyMode(preset, percent: 100).gpuShare)
        XCTAssertEqual(MetricsView.configWithEnergyMode(preset, percent: 75).gpuShare, 75)
    }

    /// The Loop adapter menu's rows: Off and the two published adapters,
    /// plus "Custom…" only when the stored value is neither.
    func testLoopAdapterChoicesOfferCustomOnlyForACustomValue() {
        func choices(_ stored: String?) -> [SettingsModel.LoopAdapterChoice] {
            MetricsView.loopAdapterChoices(current: stored).map(\.choice)
        }
        XCTAssertEqual(choices(nil), [.off, .two, .three])
        XCTAssertEqual(choices(""), [.off, .two, .three])
        XCTAssertEqual(choices(SettingsModel.LoopAdapterChoice.twoPasses), [.off, .two, .three])
        XCTAssertEqual(choices(SettingsModel.LoopAdapterChoice.threePasses), [.off, .two, .three])
        XCTAssertEqual(choices("/tmp/my-adapter"), [.off, .two, .three, .custom])
        // The labels are the picker's own strings.
        XCTAssertEqual(MetricsView.loopAdapterChoices(current: nil).map(\.label),
                       ["Off (default)", "Two passes", "Three passes"])
    }

    /// The Thinking budget menu's rows: No cap and the three presets,
    /// plus "Custom…" only when the stored budget is another count. The
    /// preset rows carry the "%@ tokens" key with the count grouped.
    func testThinkingBudgetChoicesOfferCustomOnlyForANonPresetBudget() {
        func choices(_ stored: Int?) -> [SettingsModel.ThinkingBudgetChoice] {
            MetricsView.thinkingBudgetChoices(current: stored).map(\.choice)
        }
        XCTAssertEqual(choices(nil), [.noCap, .k1024, .k4096, .k16384])
        XCTAssertEqual(choices(4096), [.noCap, .k1024, .k4096, .k16384])
        XCTAssertEqual(choices(8192), [.noCap, .k1024, .k4096, .k16384, .custom])
        // The first row is No cap; the preset rows read "1,024 tokens" and
        // friends — the grouped count in this locale's digits, then the
        // translated word.
        let rows = MetricsView.thinkingBudgetChoices(current: nil)
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(rows.first?.label, "No cap (default)")
        for (row, choice) in zip(rows.dropFirst(), SettingsModel.ThinkingBudgetChoice.offered) {
            let count = SettingsModel.ThinkingBudgetChoice.budget(of: choice)
            let grouped = NumberFormatter.localizedString(from: NSNumber(value: count),
                                                          number: .decimal)
            XCTAssertEqual(row.label, String(format: String(localized: "%@ tokens"), grouped))
        }
    }

    /// The persisted Loop adapter and Thinking budget: the picked preset
    /// writes its stored value, Off / No cap clear the field.
    func testConfigWithLoopAdapterAndThinkingBudget() {
        let base = SplashConfig.default
        XCTAssertNil(base.loopAdapter)
        XCTAssertNil(base.thinkingTokenBudget)
        XCTAssertEqual(MetricsView.configWithLoopAdapter(base, choice: .two)
            .loopAdapter, SettingsModel.LoopAdapterChoice.twoPasses)
        XCTAssertEqual(MetricsView.configWithLoopAdapter(base, choice: .three)
            .loopAdapter, SettingsModel.LoopAdapterChoice.threePasses)
        XCTAssertNil(MetricsView.configWithLoopAdapter(base, choice: .off).loopAdapter)
        XCTAssertEqual(MetricsView.configWithThinkingBudget(base, choice: .k4096)
            .thinkingTokenBudget, 4096)
        XCTAssertNil(MetricsView.configWithThinkingBudget(base, choice: .noCap)
            .thinkingTokenBudget)
        // A config already holding a value is overwritten, not added to.
        var preset = base
        preset.loopAdapter = SettingsModel.LoopAdapterChoice.threePasses
        XCTAssertNil(MetricsView.configWithLoopAdapter(preset, choice: .off).loopAdapter)
    }

    /// The Loop adapter row belongs to Qwen4-35B-A3B only — the same rule
    /// Settings' picker is disabled by, and the rule splash's own start
    /// enforces. Any other model, and no model at all, hides it.
    func testLoopAdapterRowIsQwen4Only() {
        XCTAssertTrue(MetricsView.showsLoopAdapter(model: "incoai/Qwen4-35B-A3B-4bit"))
        XCTAssertTrue(MetricsView.showsLoopAdapter(model: "QWEN4-35B-A3B-GGUF"))
        XCTAssertFalse(MetricsView.showsLoopAdapter(model: "incoai/Qwen3.8-Flash-Next"))
        XCTAssertFalse(MetricsView.showsLoopAdapter(model: "meta-models/Muse-Glimmer-1.5-30B"))
        XCTAssertFalse(MetricsView.showsLoopAdapter(model: nil))
        XCTAssertFalse(MetricsView.showsLoopAdapter(model: ""))
    }

    /// The Thinking budget row needs a splash that knows the flag:
    /// `SplashConfig.thinkingTokenBudgetGate` or newer. Nil (not yet
    /// resolved) and older versions hide it rather than offer a change
    /// the start would drop.
    func testThinkingBudgetRowIsVersionGated() {
        XCTAssertTrue(MetricsView.showsThinkingBudget(version: "1.7.2"))
        XCTAssertTrue(MetricsView.showsThinkingBudget(version: "1.8.1"))
        XCTAssertTrue(MetricsView.showsThinkingBudget(version: "1.10.0"))
        XCTAssertFalse(MetricsView.showsThinkingBudget(version: "1.7.1"))
        XCTAssertFalse(MetricsView.showsThinkingBudget(version: "1.6.9"))
        XCTAssertFalse(MetricsView.showsThinkingBudget(version: nil))
        XCTAssertFalse(MetricsView.showsThinkingBudget(version: "unknown"))
    }

    /// With no server running the Energy mode row stands on the share the
    /// next Start uses — the saved one, 100 when unset — instead of
    /// vanishing with the server's report, and only when the installed
    /// splash takes the flag. A running server's own report still rules,
    /// and none (an older server) keeps the row hidden.
    func testEnergyModeRowStandsOnTheSavedShareWithNoServer() {
        // Stopped: the config's share, or 100 unset.
        XCTAssertEqual(MetricsView.energyModePercent(serverShare: nil, configShare: 75,
                                                     running: false, version: "1.9.3"), 75)
        XCTAssertEqual(MetricsView.energyModePercent(serverShare: nil, configShare: nil,
                                                     running: false, version: "1.8.1"), 100)
        // A stale server report never outranks the config once it's down.
        XCTAssertEqual(MetricsView.energyModePercent(serverShare: 50, configShare: 75,
                                                     running: false, version: "1.9.3"), 75)
        // An installed splash that predates --gpu-share, or an unresolved
        // version, has nothing to set.
        XCTAssertNil(MetricsView.energyModePercent(serverShare: nil, configShare: 75,
                                                   running: false, version: "1.8.0"))
        XCTAssertNil(MetricsView.energyModePercent(serverShare: nil, configShare: 75,
                                                   running: false, version: nil))
        // Running: the server's report, whatever the config says.
        XCTAssertEqual(MetricsView.energyModePercent(serverShare: 50, configShare: 75,
                                                     running: true, version: "1.9.3"), 50)
        XCTAssertNil(MetricsView.energyModePercent(serverShare: nil, configShare: 75,
                                                   running: true, version: "1.9.3"))

        // The stopped row's tooltip is about the next Start, with no
        // paused time to report; the label is the same one.
        let up = MetricsView.energyModeRow(percent: 75, pausedMs: 75_000, running: true)!
        let down = MetricsView.energyModeRow(percent: 75, pausedMs: 75_000, running: false)!
        XCTAssertEqual(up.value, down.value)
        XCTAssertNotEqual(up.help, down.help)
        XCTAssertTrue(down.help.contains("next Start"))
        XCTAssertFalse(down.help.contains("Paused"))
    }

    /// The "Free memory now" button shows only while the server is up and
    /// answering and its weights are loaded: already released or on their
    /// way back, there is nothing to release.
    func testReleaseMemoryRowOnlyWhileReadyAndLoaded() {
        XCTAssertTrue(MetricsView.showsReleaseMemory(running: true, endpointReady: true,
                                                     weightsReleased: false,
                                                     weightsRestoring: false))
        XCTAssertFalse(MetricsView.showsReleaseMemory(running: false, endpointReady: true,
                                                      weightsReleased: false,
                                                      weightsRestoring: false))
        XCTAssertFalse(MetricsView.showsReleaseMemory(running: true, endpointReady: false,
                                                      weightsReleased: false,
                                                      weightsRestoring: false))
        XCTAssertFalse(MetricsView.showsReleaseMemory(running: true, endpointReady: true,
                                                      weightsReleased: true,
                                                      weightsRestoring: false))
        XCTAssertFalse(MetricsView.showsReleaseMemory(running: true, endpointReady: true,
                                                      weightsReleased: false,
                                                      weightsRestoring: true))
    }

    /// The release outcome's inline text: released, busy (a request is
    /// running) and couldn't release each say their own thing.
    func testReleaseOutcomeText() {
        let released = MetricsView.releaseOutcomeText(.released)
        let busy = MetricsView.releaseOutcomeText(.busy)
        let error = MetricsView.releaseOutcomeText(.error)
        XCTAssertNotNil(released)
        XCTAssertNotNil(busy)
        XCTAssertNotNil(error)
        XCTAssertNotEqual(released, busy)
        XCTAssertNotEqual(busy, error)
        XCTAssertNotEqual(released, error)
    }

    // MARK: - Server-reported diagnostics (splash 1.8.1+)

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

    // MARK: - TabStripLayout.rows

    /// The eight tab titles measured at 10pt semibold fit the flyout's
    /// 296pt strip width on one row (207.8pt of text + 7 × 12pt spacing).
    func testTabStripRowsKeepEnglishTabsOnOneRow() {
        let widths: [CGFloat] = [38.1, 29.6, 31.5, 22.0, 21.8, 23.2, 25.9, 15.7]
        XCTAssertEqual(MetricsView.TabStripLayout.rows(widths: widths, available: 296, spacing: 12),
                       [0..<8])
    }

    /// Polish's "Pamięć podręczna" (96pt) pushes the same eight tabs
    /// onto two rows: the first six (Decode … RAM) fit (290.7pt), the
    /// last two (TTFT, ITL) wrap.
    func testTabStripRowsWrapPolishTabs() {
        let widths: [CGFloat] = [38.1, 29.6, 96, 22.0, 21.8, 23.2, 25.9, 15.7]
        let rows = MetricsView.TabStripLayout.rows(widths: widths, available: 296, spacing: 12)
        XCTAssertEqual(rows, [0..<6, 6..<8])
        for range in rows {
            let rowWidth = range.reduce(CGFloat(0)) { $0 + widths[$1] }
                + 12 * CGFloat(range.count - 1)
            XCTAssertLessThanOrEqual(rowWidth, 296)
        }
        XCTAssertEqual(rows.flatMap { $0 }, Array(0..<8))
    }

    /// An item wider than the available width gets its own row; the
    /// rows before and after it still pack greedily.
    func testTabStripRowsIsolateOversizedItem() {
        XCTAssertEqual(MetricsView.TabStripLayout.rows(widths: [10, 300, 10, 10],
                                           available: 296, spacing: 12),
                       [0..<1, 1..<2, 2..<4])
        XCTAssertEqual(MetricsView.TabStripLayout.rows(widths: [400, 10],
                                           available: 296, spacing: 12),
                       [0..<1, 1..<2])
    }

    func testTabStripRowsEmpty() {
        XCTAssertEqual(MetricsView.TabStripLayout.rows(widths: [], available: 296, spacing: 12), [])
    }

    // MARK: - TabStripLayout.origins

    func testTabStripOriginsOneRow() {
        let sizes = [CGSize(width: 20, height: 12),
                     CGSize(width: 30, height: 12),
                     CGSize(width: 40, height: 12)]
        let origins = MetricsView.TabStripLayout.origins(
            sizes: sizes, rows: [0..<3], itemSpacing: 12, rowSpacing: 6,
            in: CGRect(origin: CGPoint(x: 10, y: 5), size: .zero))
        XCTAssertEqual(origins, [CGPoint(x: 10, y: 5),
                                 CGPoint(x: 42, y: 5),
                                 CGPoint(x: 84, y: 5)])
    }

    /// The Polish wrap: row 2 starts back at the left edge (x == 10),
    /// one row-height plus row spacing below row 1 (y == 5 + 12 + 6).
    /// The x assertion is the one that catches a missing x reset: an
    /// x carried over from row 1 would put row 2 at x ≈ 312.7.
    func testTabStripOriginsSecondRowResetsX() {
        let widths: [CGFloat] = [38.1, 29.6, 96, 22.0, 21.8, 23.2, 25.9, 15.7]
        let sizes = widths.map { CGSize(width: $0, height: 12) }
        let origins = MetricsView.TabStripLayout.origins(
            sizes: sizes, rows: [0..<6, 6..<8], itemSpacing: 12, rowSpacing: 6,
            in: CGRect(origin: CGPoint(x: 10, y: 5), size: .zero))
        XCTAssertEqual(origins.count, 8)
        XCTAssertEqual(origins[6], CGPoint(x: 10, y: 23))
        XCTAssertEqual(origins[7].x, 10 + widths[6] + 12, accuracy: 0.001)
        XCTAssertEqual(origins[7].y, 23)
    }

    /// Row 2 is offset by the previous row's tallest item, not by a
    /// uniform height: a tallest height of 14 puts row 2 at y == 20.
    func testTabStripOriginsUseTallestHeightForNextRow() {
        let sizes = [CGSize(width: 20, height: 12),
                     CGSize(width: 30, height: 14),
                     CGSize(width: 40, height: 12)]
        let origins = MetricsView.TabStripLayout.origins(
            sizes: sizes, rows: [0..<2, 2..<3], itemSpacing: 12, rowSpacing: 6,
            in: CGRect(origin: .zero, size: .zero))
        XCTAssertEqual(origins[1], CGPoint(x: 32, y: 0))
        XCTAssertEqual(origins[2], CGPoint(x: 0, y: 20))
    }

    func testTabStripOriginsEmpty() {
        XCTAssertEqual(MetricsView.TabStripLayout.origins(
            sizes: [], rows: [], itemSpacing: 12, rowSpacing: 6,
            in: CGRect(origin: .zero, size: .zero)), [])
    }
}
