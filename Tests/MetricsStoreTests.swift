import XCTest
import SwiftUI
@testable import SplashMenuBar

/// The no-progress (stuck) detection in MetricsStore: driven by
/// `evaluateStuck(doc:now:)` on every successful /status poll and by
/// `markPollFailed()` when the server stops answering.
final class MetricsStoreTests: XCTestCase {

    private func makeStore(threshold: TimeInterval = 0.05) -> MetricsStore {
        let s = MetricsStore()
        s.stuckThreshold = threshold
        return s
    }

    /// A document with one in-flight request; `progress` fills
    /// prompt_processed (prefill) or generated_tokens (decode).
    private func activeDoc(progress: Int, phase: String = "decode") -> StatusDoc {
        let field = phase == "prefill"
            ? "\"prompt_tokens\": 1000, \"prompt_processed\": \(progress)"
            : "\"generated_tokens\": \(progress)"
        let scheduler = phase == "prefill"
            ? "{\"prefilling\": 1, \"decoding\": 0, \"queued\": 0}"
            : "{\"prefilling\": 0, \"decoding\": 1, \"queued\": 0}"
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": \(scheduler),
         "active_requests": [{"id": 1, "phase": "\(phase)", \(field)}]}
        """
        return try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
    }

    private func idleDoc() -> StatusDoc {
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 0, "queued": 0},
         "active_requests": []}
        """
        return try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
    }

    func testIdleClearsStuckState() {
        let store = makeStore()
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        Thread.sleep(forTimeInterval: 0.06)
        store.markPollFailed()
        XCTAssertTrue(store.requestStuck)
        store.evaluateStuck(doc: idleDoc(), now: Date())
        XCTAssertFalse(store.requestStuck)
        // The clock is gone too: a fresh in-flight request starts clean.
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: activeDoc(progress: 0), now: Date())
        XCTAssertFalse(store.requestStuck)
    }

    func testProgressingRequestNeverSticks() {
        let store = makeStore()
        var progress = 100
        for _ in 0..<6 {
            store.evaluateStuck(doc: activeDoc(progress: progress), now: Date())
            Thread.sleep(forTimeInterval: 0.06)   // past the threshold each round
            progress += 40
        }
        XCTAssertFalse(store.requestStuck)
    }

    func testNoProgressBecomesStuck() {
        let store = makeStore()
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        XCTAssertTrue(store.requestStuck)
        // A further stagnant poll keeps it stuck (no re-firing churn).
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        XCTAssertTrue(store.requestStuck)
    }

    func testProgressResumingClearsStuck() {
        let store = makeStore()
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        XCTAssertTrue(store.requestStuck)
        store.evaluateStuck(doc: activeDoc(progress: 140), now: Date())
        XCTAssertFalse(store.requestStuck)
    }

    func testTurnoverResetsClock() {
        let store = makeStore()
        // A long request finishes; a fresh one starts with a low counter.
        store.evaluateStuck(doc: activeDoc(progress: 500), now: Date())
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: activeDoc(progress: 10), now: Date())
        XCTAssertFalse(store.requestStuck)
        // The fresh request's clock starts at the turnover, not before.
        store.evaluateStuck(doc: activeDoc(progress: 10), now: Date())
        XCTAssertFalse(store.requestStuck)
    }

    func testWeightsRestoringHoldsClockWithoutFiring() {
        let store = makeStore()
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        store.weightsRestoring = true
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        XCTAssertFalse(store.requestStuck)   // held, not fired
        store.weightsRestoring = false
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        XCTAssertFalse(store.requestStuck)   // clock restarted by the hold
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        XCTAssertTrue(store.requestStuck)    // and it can still fire after
    }

    func testPollFailureCanStuck() {
        let store = makeStore()
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        Thread.sleep(forTimeInterval: 0.06)
        // The server stops answering: no apply(), the failure path fires.
        store.markPollFailed()
        store.markPollFailed()
        XCTAssertTrue(store.requestStuck)
    }

    func testQueuedOnlyRequestCanStuck() {
        let store = makeStore()
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 0, "queued": 1},
         "active_requests": [{"id": 1, "phase": "queued"}]}
        """
        let doc = try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
        store.evaluateStuck(doc: doc, now: Date())
        Thread.sleep(forTimeInterval: 0.06)
        store.evaluateStuck(doc: doc, now: Date())
        XCTAssertTrue(store.requestStuck)
    }

    func testInFlightProgressSumsPhases() {
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 1, "decoding": 1, "queued": 1},
         "active_requests": [
            {"id": 1, "phase": "prefill", "prompt_processed": 300},
            {"id": 2, "phase": "decode", "generated_tokens": 120},
            {"id": 3, "phase": "queued"}]}
        """
        let doc = try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
        XCTAssertEqual(MetricsStore.inFlightProgress(from: doc), 420)
    }

    func testIsBusyTracksInFlightRequests() {
        let store = makeStore()
        XCTAssertFalse(store.isBusy)
        store.apply(status: activeDoc(progress: 10))
        XCTAssertTrue(store.isBusy)
        store.apply(status: idleDoc())
        XCTAssertFalse(store.isBusy)
        // Queued-only still counts as in flight (same rule as the stuck
        // detector: prefilling + decoding + queued).
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 0, "queued": 1},
         "active_requests": [{"id": 1, "phase": "queued"}]}
        """
        let queued = try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
        store.apply(status: queued)
        XCTAssertTrue(store.isBusy)
        store.resetForRestart()
        XCTAssertFalse(store.isBusy)
    }

    func testIdlePollSkipsGraphSampling() {
        let store = makeStore()
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 0, "queued": 0},
         "cache": {"hit_rate": 0.5},
         "active_requests": []}
        """
        let doc = try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
        store.apply(status: doc, sampling: true)
        XCTAssertEqual(store.cacheHitHistory.count, 1)
        // A slow idle poll updates the gauge but adds no graph point.
        store.apply(status: doc, sampling: false)
        XCTAssertEqual(store.cacheHitHistory.count, 1)
        XCTAssertEqual(store.cacheHitRate, 0.5)
        store.apply(status: doc, sampling: true)
        XCTAssertEqual(store.cacheHitHistory.count, 2)
    }

    /// Decode and prefill histories share the sampling gate with the
    /// always-on tabs: a slow poll updates the live gauges but appends
    /// no graph point.
    func testSamplingGateCoversDecodeAndPrefillHistories() {
        let store = makeStore()
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 1, "decoding": 1, "queued": 0},
         "metrics": {
           "current_decode_batch": {"valid": true, "tokens_per_second": 108},
           "current_prefill_batch": {"valid": true, "tokens_per_second": 310}},
         "active_requests": []}
        """
        let doc = try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
        store.apply(status: doc, sampling: false)
        XCTAssertEqual(store.liveTokensPerSecond, 108)
        XCTAssertEqual(store.livePrefillTokensPerSecond, 310)
        XCTAssertTrue(store.tpsHistory.isEmpty)
        XCTAssertTrue(store.prefillTpsHistory.isEmpty)
        store.apply(status: doc, sampling: true)
        XCTAssertEqual(store.tpsHistory, [108])
        XCTAssertEqual(store.prefillTpsHistory, [310])
    }

    // MARK: - TTFT / ITL graph histories

    /// A `/status` doc carrying only latency percentiles. A nil p50 is
    /// encoded as an explicit JSON null; `includeTTFT` / `includeITL`
    /// drop the whole percentile block.
    private func latencyDoc(ttftP50: Double? = nil, itlP50: Double? = nil,
                            includeTTFT: Bool = true, includeITL: Bool = true,
                            includeMetrics: Bool = true) -> StatusDoc {
        func percentile(_ value: Double?) -> String {
            "\"p50\": \(value.map { String($0) } ?? "null")"
        }
        var parts: [String] = []
        if includeTTFT { parts.append("\"ttft_ms\": {\(percentile(ttftP50))}") }
        if includeITL { parts.append("\"itl_ms\": {\(percentile(itlP50))}") }
        let metrics = includeMetrics ? ", \"metrics\": {\(parts.joined(separator: ", "))}" : ""
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 0, "queued": 0}\(metrics),
         "active_requests": []}
        """
        return try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
    }

    /// A doc built programmatically, for percentile values JSON cannot
    /// carry: a non-finite p50 (1e999 is not representable JSON).
    private func nonFiniteLatencyDoc(ttftP50: Double, itlP50: Double) -> StatusDoc {
        func percentiles(_ p50: Double) -> StatusDoc.Metrics.Percentiles {
            StatusDoc.Metrics.Percentiles(p50: p50, p95: nil)
        }
        let metrics = StatusDoc.Metrics(
            ttft_ms: percentiles(ttftP50), itl_ms: percentiles(itlP50),
            decode_gap_ms: nil, prefill_tokens_per_second: nil,
            decode_tokens_per_second: nil, decode_output_tokens: nil,
            decode_wall_ms: nil, prefill_input_tokens: nil,
            prefill_wall_ms: nil, drafted_tokens: nil,
            accepted_draft_tokens: nil, draft_acceptance_rate: nil,
            current_decode_batch: nil, current_prefill_batch: nil,
            metal_failures: nil, capacity_failures: nil)
        return StatusDoc(
            ready: true, thermal_state: nil, maximum_context_tokens: nil,
            memory_pressure: nil, requests: nil, metrics: metrics,
            cache: nil, scheduler: nil, instance: nil, transport: nil,
            memory_current_bytes: nil, memory_actual: nil, metal: nil,
            weights: nil, active_requests: nil, admission: nil, kv: nil,
            disk: nil, loop: nil, ane_ffn: nil, input_modalities: nil,
            memory_plan: nil, memory_governor: nil, state: nil,
            gpu_share: nil, strict_thinking: nil)
    }

    /// The latency tabs plot the server's p50 in milliseconds, as
    /// reported — not the seconds-converted `ttftP50` the gauges use.
    func testLatencyHistoriesAppendP50InMilliseconds() {
        let store = makeStore()
        store.apply(status: latencyDoc(ttftP50: 310, itlP50: 42.5), sampling: true)
        XCTAssertEqual(store.ttftHistory, [310])
        XCTAssertEqual(store.itlHistory, [42.5])
    }

    /// TTFT/ITL share the sampling gate with the other always-on tabs:
    /// a slow idle poll updates the live percentiles but appends no
    /// graph point.
    func testSamplingGateCoversLatencyHistories() {
        let store = makeStore()
        let doc = latencyDoc(ttftP50: 310, itlP50: 42.5)
        store.apply(status: doc, sampling: false)
        XCTAssertEqual(store.ttftP50, 0.31)
        XCTAssertTrue(store.ttftHistory.isEmpty)
        XCTAssertTrue(store.itlHistory.isEmpty)
        store.apply(status: doc, sampling: true)
        XCTAssertEqual(store.ttftHistory, [310])
        XCTAssertEqual(store.itlHistory, [42.5])
    }

    /// A missing percentile block, a null p50, a negative p50 and a
    /// non-finite p50 append nothing for that tab and leave existing
    /// history alone; one bad percentile does not block the other tab.
    func testLatencyHistoriesSkipMissingNullNegativeAndNonFinite() {
        let store = makeStore()
        store.apply(status: latencyDoc(ttftP50: 310, itlP50: 42.5), sampling: true)
        // No metrics block at all.
        store.apply(status: idleDoc(), sampling: true)
        XCTAssertEqual(store.ttftHistory, [310])
        XCTAssertEqual(store.itlHistory, [42.5])
        store.apply(status: latencyDoc(ttftP50: 310, itlP50: 42.5, includeMetrics: false),
                    sampling: true)
        XCTAssertEqual(store.ttftHistory, [310])
        XCTAssertEqual(store.itlHistory, [42.5])
        // A dropped block appends nothing for its tab; the other tab
        // still samples its (valid) percentile.
        store.apply(status: latencyDoc(ttftP50: 310, itlP50: 42.5, includeTTFT: false),
                    sampling: true)
        XCTAssertEqual(store.ttftHistory, [310])
        XCTAssertEqual(store.itlHistory, [42.5, 42.5])
        store.apply(status: latencyDoc(ttftP50: 310, itlP50: 42.5, includeITL: false),
                    sampling: true)
        XCTAssertEqual(store.ttftHistory, [310, 310])
        XCTAssertEqual(store.itlHistory, [42.5, 42.5])
        // Explicit null p50s, negatives and non-finite values append
        // nothing for either tab.
        for doc in [latencyDoc(ttftP50: nil, itlP50: nil),
                    latencyDoc(ttftP50: -5, itlP50: -1),
                    nonFiniteLatencyDoc(ttftP50: .infinity, itlP50: .nan)] {
            store.apply(status: doc, sampling: true)
            XCTAssertEqual(store.ttftHistory, [310, 310])
            XCTAssertEqual(store.itlHistory, [42.5, 42.5])
        }
        // A valid TTFT with an invalid ITL still appends the TTFT point.
        store.apply(status: latencyDoc(ttftP50: 200, itlP50: -1), sampling: true)
        XCTAssertEqual(store.ttftHistory, [310, 310, 200])
        XCTAssertEqual(store.itlHistory, [42.5, 42.5])
    }

    /// Both latency histories are capped at `SplashConfig.maxGraphSamples`,
    /// dropping the oldest points first.
    func testLatencyHistoriesAreCapped() {
        let store = makeStore()
        let base = latencyDoc(ttftP50: 310, itlP50: 42.5)
        for _ in 0..<SplashConfig.maxGraphSamples {
            store.apply(status: base, sampling: true)
        }
        store.apply(status: latencyDoc(ttftP50: 999, itlP50: 88), sampling: true)
        XCTAssertEqual(store.ttftHistory.count, SplashConfig.maxGraphSamples)
        XCTAssertEqual(store.itlHistory.count, SplashConfig.maxGraphSamples)
        XCTAssertEqual(store.ttftHistory.last, 999)
        XCTAssertEqual(store.itlHistory.last, 88)
        // Only the newest point differs from the base poll: the oldest
        // base point was trimmed to make room for it.
        XCTAssertEqual(store.ttftHistory.filter { $0 == 310 }.count,
                       SplashConfig.maxGraphSamples - 1)
        XCTAssertEqual(store.itlHistory.filter { $0 == 42.5 }.count,
                       SplashConfig.maxGraphSamples - 1)
    }

    /// The restart reset that clears the other graph histories clears
    /// the latency histories too.
    func testResetClearsLatencyHistories() {
        let store = makeStore()
        store.apply(status: latencyDoc(ttftP50: 310, itlP50: 42.5), sampling: true)
        XCTAssertEqual(store.ttftHistory, [310])
        XCTAssertEqual(store.itlHistory, [42.5])
        store.resetForRestart()
        XCTAssertTrue(store.ttftHistory.isEmpty)
        XCTAssertTrue(store.itlHistory.isEmpty)
    }

    /// The latency graph tabs' color-panel defaults: pink for TTFT,
    /// yellow for ITL — not the green fallback for an unregistered id —
    /// and a user pick still wins.
    func testLatencyGaugeColorDefaults() {
        let store = makeStore()
        XCTAssertEqual(store.currentGaugeColor(id: "ttft"), .pink)
        XCTAssertEqual(store.currentGaugeColor(id: "itl"), .yellow)
        store.gaugeColors["ttft"] = "#FF0000"
        XCTAssertEqual(store.gaugeColor(id: "ttft", default: .pink), Color(hex: "#FF0000"))
    }

    // MARK: - splash 1.9.2 live rates from the cumulative counters

    /// splash 1.9.2 dropped `current_decode_batch`: the live decode rate
    /// comes from the cumulative counters instead. The first poll only
    /// sets the baseline (no rate yet); the next poll's deltas give it —
    /// +200 tokens over +1000 ms is exactly 200 tok/s.
    func testLiveDecodeRateFromCounters() {
        let store = makeStore()
        func apply(_ json: String) {
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self,
                                                           from: json.data(using: .utf8)!))
        }
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 1, "queued": 0},
         "metrics": {"decode_output_tokens": 500, "decode_wall_ms": 4000},
         "active_requests": []}
        """)
        XCTAssertNil(store.liveTokensPerSecond, "the first poll only sets the baseline")
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 1, "queued": 0},
         "metrics": {"decode_output_tokens": 700, "decode_wall_ms": 5000},
         "active_requests": []}
        """)
        XCTAssertEqual(store.liveTokensPerSecond, 200)
        XCTAssertEqual(store.tpsHistory, [200])
    }

    /// The prefill side of the same derivation: +3000 tokens over +500 ms
    /// is 6000 tok/s, and the prefill ETA divides the remaining prompt
    /// tokens by that derived rate (12000 / 6000 = 2 s).
    func testLivePrefillRateFromCountersAndETA() {
        let store = makeStore()
        func apply(_ json: String) {
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self,
                                                           from: json.data(using: .utf8)!))
        }
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 1, "decoding": 0, "queued": 0},
         "metrics": {"prefill_input_tokens": 1000, "prefill_wall_ms": 200},
         "active_requests": [{"id": 1, "phase": "prefill",
                              "prompt_tokens": 12000, "prompt_processed": 0}]}
        """)
        XCTAssertNil(store.livePrefillTokensPerSecond, "the first poll only sets the baseline")
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 1, "decoding": 0, "queued": 0},
         "metrics": {"prefill_input_tokens": 4000, "prefill_wall_ms": 700},
         "active_requests": [{"id": 1, "phase": "prefill",
                              "prompt_tokens": 12000, "prompt_processed": 0}]}
        """)
        XCTAssertEqual(store.livePrefillTokensPerSecond, 6000)
        XCTAssertEqual(store.prefillETASeconds, 2)
    }

    /// A counter that went DOWN means the server restarted: the rate is
    /// nil on that poll, and the poll after it — counters advancing again
    /// from the new baseline — yields a rate.
    func testCounterRestartResetsBaseline() {
        let store = makeStore()
        func apply(_ tokens: Int, _ wallMs: Double) {
            let json = """
            {"ready": true,
             "instance": {"model": "m"},
             "scheduler": {"prefilling": 0, "decoding": 1, "queued": 0},
             "metrics": {"decode_output_tokens": \(tokens), "decode_wall_ms": \(wallMs)},
             "active_requests": []}
            """
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self,
                                                           from: json.data(using: .utf8)!))
        }
        apply(500, 4000)      // first poll: baseline only
        apply(10, 100)        // restarted: the counters fell below it
        XCTAssertNil(store.liveTokensPerSecond)
        apply(110, 600)       // advancing from the new baseline: 100 tok / 0.5 s
        XCTAssertEqual(store.liveTokensPerSecond, 200)
    }

    /// The counter-derived rate still obeys the scheduler gate: counters
    /// advancing while nothing decodes give no live rate.
    func testCounterRateObeysSchedulerGate() {
        let store = makeStore()
        func apply(_ json: String) {
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self,
                                                           from: json.data(using: .utf8)!))
        }
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 1, "queued": 0},
         "metrics": {"decode_output_tokens": 500, "decode_wall_ms": 4000},
         "active_requests": []}
        """)
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 0, "queued": 0},
         "metrics": {"decode_output_tokens": 700, "decode_wall_ms": 5000},
         "active_requests": []}
        """)
        XCTAssertNil(store.liveTokensPerSecond)
    }

    /// A doc carrying BOTH the legacy batch and advancing counters: the
    /// batch rate wins (splash 1.9.1 and older keep today's behavior).
    func testLegacyBatchRateWinsOverCounters() {
        let store = makeStore()
        func apply(_ json: String) {
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self,
                                                           from: json.data(using: .utf8)!))
        }
        // Counters first: the baseline a batch-less poll would derive from.
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 1, "queued": 0},
         "metrics": {"decode_output_tokens": 500, "decode_wall_ms": 4000},
         "active_requests": []}
        """)
        // Both sources present: the batch's 108 tok/s, not the counters'
        // derived 200 tok/s.
        apply("""
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 0, "decoding": 1, "queued": 0},
         "metrics": {"decode_output_tokens": 700, "decode_wall_ms": 5000,
                     "current_decode_batch": {"valid": true, "tokens_per_second": 108}},
         "active_requests": []}
        """)
        XCTAssertEqual(store.liveTokensPerSecond, 108)
    }

    func testFmtEtaNonFiniteDoesNotTrap() {
        XCTAssertEqual(Fmt.eta(.infinity), "—")
        XCTAssertEqual(Fmt.eta(-.infinity), "—")
        XCTAssertEqual(Fmt.eta(.nan), "—")
        XCTAssertEqual(Fmt.eta(8), "8s")
        XCTAssertEqual(Fmt.eta(-3), "0s")
    }

    /// A subnormal prefill rate overflows remaining / rate to +Inf, so
    /// the ETA stays nil instead of poisoning the row.
    func testPrefillETANilForSubnormalRate() {
        let store = makeStore()
        let json = """
        {"ready": true,
         "instance": {"model": "m"},
         "scheduler": {"prefilling": 1, "decoding": 0, "queued": 0},
         "metrics": {"prefill_tokens_per_second": 5e-324},
         "active_requests": [{"id": 1, "phase": "prefill",
                              "prompt_tokens": 1000, "prompt_processed": 0}]}
        """
        let doc = try! JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
        store.apply(status: doc)
        XCTAssertEqual(store.prefillRemainingTokens, 1000)
        XCTAssertNil(store.prefillETASeconds)
    }

    func testResetForRestartClearsStuck() {
        let store = makeStore()
        store.evaluateStuck(doc: activeDoc(progress: 100), now: Date())
        Thread.sleep(forTimeInterval: 0.06)
        store.markPollFailed()
        XCTAssertTrue(store.requestStuck)
        store.resetForRestart()
        XCTAssertFalse(store.requestStuck)
    }

    // MARK: - Request-finished notification threshold

    private func doneRequest(output: Int?, tps: Double?, ttft: Double? = nil) -> RequestMetrics {
        RequestMetrics(id: 1, isStarted: false, timestamp: Date(),
                       input: 100, cached: nil, deduplicated: nil,
                       output: output, ttftSeconds: ttft,
                       tokensPerSecond: tps, tokensPerCycle: nil)
    }

    /// Runs `body` with the daily-stats file redirected to a temp directory,
    /// so the log ingest below never touches the real TODAY stats.
    private func withIsolatedStats(_ body: () -> Void) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmenubar-stats-\(UUID().uuidString)", isDirectory: true)
        StatsStore.statsURLOverride = dir.appendingPathComponent("stats.json")
        StatsStore.shared.resetForTesting()
        defer {
            StatsStore.statsURLOverride = nil
            StatsStore.shared.resetForTesting()
            try? FileManager.default.removeItem(at: dir)
        }
        body()
    }

    func testRequestSecondsIsTTFTPlusDecode() {
        // splash's Done line reports TTFT separately from the decode speed,
        // so the wall-clock estimate is TTFT + output ÷ speed.
        XCTAssertEqual(doneRequest(output: 2000, tps: 80).requestSeconds, 25)
        XCTAssertEqual(doneRequest(output: 206, tps: 74.4, ttft: 43).requestSeconds!,
                       43 + 206 / 74.4, accuracy: 0.001)
        XCTAssertTrue(doneRequest(output: 2000, tps: 80).worthNotifying)
    }

    func testLongPrefillWithShortAnswerNotifies() {
        // A cold long prompt that answered briefly still ran ~46 s: the
        // decode time alone (2.8 s) must not keep it silent.
        let cold = doneRequest(output: 206, tps: 74.4, ttft: 43)
        XCTAssertTrue(cold.worthNotifying)
        // A Done line with only a TTFT still gives a lower bound.
        XCTAssertEqual(doneRequest(output: nil, tps: nil, ttft: 12).requestSeconds, 12)
        XCTAssertTrue(doneRequest(output: nil, tps: nil, ttft: 12).worthNotifying)
    }

    func testShortRequestNotWorthNotifying() {
        XCTAssertEqual(doneRequest(output: 200, tps: 100).requestSeconds, 2)
        XCTAssertFalse(doneRequest(output: 200, tps: 100).worthNotifying)
        XCTAssertFalse(doneRequest(output: 200, tps: 100, ttft: 1).worthNotifying)
        // Exactly the threshold still notifies.
        XCTAssertTrue(doneRequest(output: 100, tps: 10).worthNotifying)
    }

    func testUntimableRequestNotWorthNotifying() {
        // No speed, output or TTFT in the Done line: the duration can't be
        // estimated, so the request stays silent instead of guessing.
        XCTAssertFalse(doneRequest(output: 200, tps: nil).worthNotifying)
        XCTAssertFalse(doneRequest(output: nil, tps: 100).worthNotifying)
        XCTAssertFalse(doneRequest(output: 200, tps: 0).worthNotifying)
    }

    func testHandleDoneLineEmitsFinishedRequest() {
        withIsolatedStats {
            let store = makeStore()
            var finished: [RequestMetrics] = []
            let sub = store.requestFinished.sink { finished.append($0) }
            defer { sub.cancel() }
            store.handle(line: "12:00:01 req 7 Started")
            XCTAssertTrue(finished.isEmpty, "a Started line is not a completion")
            store.handle(line: "12:00:30 req 7 Done · input 1200 · output 2000 · TTFT 0.31s · 80 tok/s")
            XCTAssertEqual(finished.count, 1)
            XCTAssertEqual(finished[0].output, 2000)
            XCTAssertTrue(finished[0].worthNotifying)
        }
    }

    /// splash 1.9.3 prefixes lines with "YYYY-MM-DD HH:MM:SS ": the
    /// request is recorded with the same numbers the clock-only line
    /// gives, through the same ingest path.
    func testHandle193TimestampedDoneLineRecordsTheRequest() {
        withIsolatedStats {
            let store = makeStore()
            var finished: [RequestMetrics] = []
            let sub = store.requestFinished.sink { finished.append($0) }
            defer { sub.cancel() }
            store.handle(line: "2026-12-25 23:59:59 Started \u{B7} request 1 \u{B7} input 13 \u{B7} cached 0")
            store.handle(line: "2026-12-25 23:59:59 Done \u{B7} request 1 \u{B7} input 13"
                + " \u{B7} cached 0 \u{B7} output 1 \u{B7} TTFT 0.4s \u{B7} 2.5 tok/s")

            XCTAssertEqual(finished.count, 1)
            XCTAssertEqual(finished[0].requestID, 1)
            XCTAssertEqual(finished[0].input, 13)
            XCTAssertEqual(finished[0].output, 1)
            XCTAssertEqual(finished[0].ttftSeconds ?? -1, 0.4, accuracy: 0.001)
            XCTAssertEqual(finished[0].tokensPerSecond ?? -1, 2.5, accuracy: 0.001)

            let recorded = store.requests.last { !$0.isStarted }
            XCTAssertEqual(recorded?.requestID, 1)
            XCTAssertEqual(recorded?.ttftSeconds ?? -1, 0.4, accuracy: 0.001)
            XCTAssertEqual(recorded?.tokensPerSecond ?? -1, 2.5, accuracy: 0.001)
        }
    }

    /// The lines the 1.9.3 date prefix actually broke are the ones the
    /// parser matches by prefix; a Thermal state line must still move the
    /// badge, as it does without the date.
    func testHandle193TimestampedThermalLineUpdatesTheState() {
        withIsolatedStats {
            let store = makeStore()
            XCTAssertNil(store.thermalState)
            store.handle(line: "2026-12-25 12:00:00 Thermal state: nominal \u{2192} fair")
            XCTAssertEqual(store.thermalState, "fair")
            store.handle(line: "12:00:05 Thermal state: fair \u{2192} nominal")
            XCTAssertEqual(store.thermalState, "nominal")
        }
    }

    func testRetryLineMarksStartedAndFinishedRequest() {
        withIsolatedStats {
            let store = makeStore()
            var finished: [RequestMetrics] = []
            let sub = store.requestFinished.sink { finished.append($0) }
            defer { sub.cancel() }

            store.handle(line: "12:00:00 Started \u{B7} request 7 \u{B7} input 54 \u{B7} cached 0")
            store.handle(line: "12:00:00 Started \u{B7} request 8 \u{B7} input 12 \u{B7} cached 0")
            store.handle(line: "12:00:01 Retry \u{B7} request 7 \u{B7} after the engine restart")

            let started7 = store.requests.first { $0.isStarted && $0.requestID == 7 }
            let started8 = store.requests.first { $0.isStarted && $0.requestID == 8 }
            XCTAssertEqual(started7?.retried, true)
            XCTAssertEqual(started8?.retried, false)

            store.handle(line: "12:00:02 Done \u{B7} request 8 \u{B7} input 12 \u{B7} output 5 \u{B7} TTFT 0.1s \u{B7} 50 tok/s")
            store.handle(line: "12:00:03 Done \u{B7} request 7 \u{B7} input 54 \u{B7} output 4 \u{B7} TTFT 0.4s \u{B7} 47.7 tok/s")

            // A stray retry arriving after Done must not retroactively mark a finished request.
            store.handle(line: "12:00:04 Retry \u{B7} request 8 \u{B7} after the engine restart")

            XCTAssertEqual(finished.count, 2)
            XCTAssertEqual(finished[0].requestID, 8)
            XCTAssertFalse(finished[0].retried)
            XCTAssertEqual(finished[1].requestID, 7)
            XCTAssertTrue(finished[1].retried)

            let done8 = store.requests.last { !$0.isStarted && $0.requestID == 8 }
            let done7 = store.requests.last { !$0.isStarted && $0.requestID == 7 }
            XCTAssertEqual(done8?.retried, false)
            XCTAssertEqual(done7?.retried, true)
        }
    }

    // MARK: - Server log buffer

    func testServerLogBufferKeepsStableIDsAcrossOverflow() {
        withIsolatedStats {
            let store = makeStore()
            // Raw splash output (timestamp prefix intact) past the
            // 400-line cap: the first 100 lines drop off the front.
            for i in 0..<500 {
                store.handle(line: "12:00:00 plain output line \(i)")
            }
            XCTAssertEqual(store.logLines.count, 400)
            let ids = store.logLines.map(\.id)
            // The survivors keep the id they were assigned at ingest —
            // the Logs dialog's ForEach identity stays stable while the
            // buffer overflows (the AppLog.Line treatment).
            XCTAssertEqual(ids.first, 101)
            XCTAssertEqual(ids, Array(101...500))
            XCTAssertEqual(Set(ids).count, 400, "ids must never repeat")
            // One more line: the oldest survivor drops, the rest keep their ids.
            store.handle(line: "12:00:01 plain output line 500")
            XCTAssertEqual(store.logLines.count, 400)
            XCTAssertEqual(store.logLines.map(\.id), Array(102...501))
            XCTAssertFalse(store.logLines.contains { $0.id == 101 })
        }
    }

    func testServerLogBufferSkipsLinesWithoutContent() {
        withIsolatedStats {
            let store = makeStore()
            // A line carrying nothing but a timestamp never enters the
            // buffer (the same skip the strip-based ingest had); an
            // empty line likewise.
            store.handle(line: "12:00:00 ")
            store.handle(line: "")
            XCTAssertTrue(store.logLines.isEmpty)
            store.handle(line: "12:00:00 real line")
            XCTAssertEqual(store.logLines.count, 1)
            XCTAssertEqual(store.logLines[0].text, "12:00:00 real line")
        }
    }

    /// The splash 1.8.1 blocks land from the server's status — and a later
    /// successful poll that omits them clears them: they are the server's
    /// report, not the app's config, so a stale value must never outlive
    /// the one that reported it. A restart clears them too.
    func testGpuShareAndStrictThinkingIngestAndClear() throws {
        let store = MetricsStore()
        func apply(_ json: String) {
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self,
                                                           from: json.data(using: .utf8)!))
        }
        apply("""
        {"gpu_share": {"percent": 75, "paused_ms": 1234.5},
         "strict_thinking": {"mode": "auto", "requests": 12,
                              "thinking_open_at_length": 1}}
        """)
        XCTAssertEqual(store.gpuSharePercent, 75)
        XCTAssertEqual(store.gpuSharePausedMs, 1234.5)
        XCTAssertEqual(store.strictThinkingMode, "auto")
        // A successful poll without the blocks (an older server, or one
        // whose engine hasn't reported them yet) clears them.
        apply(#"{"ready": true}"#)
        XCTAssertNil(store.gpuSharePercent)
        XCTAssertNil(store.gpuSharePausedMs)
        XCTAssertNil(store.strictThinkingMode)
        // They land again on the next report, partial blocks included.
        apply("""
        {"gpu_share": {"percent": 50, "paused_ms": 0},
         "strict_thinking": {"mode": "on"}}
        """)
        XCTAssertEqual(store.gpuSharePercent, 50)
        XCTAssertEqual(store.gpuSharePausedMs, 0)
        XCTAssertEqual(store.strictThinkingMode, "on")
        // A restart clears them like every other endpoint-derived value.
        store.resetForRestart()
        XCTAssertNil(store.gpuSharePercent)
        XCTAssertNil(store.gpuSharePausedMs)
        XCTAssertNil(store.strictThinkingMode)
    }

    /// A memory_plan carrying just the budget under test, for the
    /// derivation tests.
    private func budgetPlan(_ lanes: Int?, _ entries: [(Int?, Int?)]) -> StatusDoc.MemoryPlan {
        StatusDoc.MemoryPlan(
            device: nil, model: nil,
            budget: StatusDoc.MemoryPlan.Budget(
                maximum_batch_width: lanes,
                typical_requests: entries.map {
                    StatusDoc.MemoryPlan.Budget.Typical(context_tokens: $0.0,
                                                        requests: $0.1) }))
    }

    /// The splash 1.9.0 memory budget lands as the "Memory fits" row's
    /// value — and a later successful poll without it (or a restart)
    /// clears it, like the other endpoint-derived values.
    func testConcurrencyHoldIngestAndClear() throws {
        let budgetJSON = """
        {"memory_plan": {"budget": {"maximum_batch_width": 16,
                                    "typical_requests": [
                                      {"context_tokens": 4096, "requests": 16},
                                      {"context_tokens": 16384, "requests": 9},
                                      {"context_tokens": 32768, "requests": 4}]}}}
        """
        let store = MetricsStore()
        func apply(_ json: String) {
            store.apply(status: try! JSONDecoder().decode(StatusDoc.self,
                                                           from: json.data(using: .utf8)!))
        }
        apply(budgetJSON)
        let hold = try XCTUnwrap(store.concurrencyHold)
        XCTAssertEqual(hold.lanes, 16)
        XCTAssertEqual(hold.typical.map(\.context), [4096, 16384, 32768])
        XCTAssertEqual(hold.typical.map(\.requests), [16, 9, 4])
        // A successful poll without the budget (an older server) clears it.
        apply(#"{"ready": true}"#)
        XCTAssertNil(store.concurrencyHold)
        // It lands again on the next report; a restart clears it too.
        apply(budgetJSON)
        XCTAssertNotNil(store.concurrencyHold)
        store.resetForRestart()
        XCTAssertNil(store.concurrencyHold)
    }

    /// The derivation behind the "Memory fits" row: shown only when the
    /// Mac's memory runs fewer requests than the concurrency limit at some
    /// typical context; incomplete entries are dropped; the server's order
    /// is kept.
    func testConcurrencyHoldDerivation() throws {
        // Shown when at least one context holds fewer requests than the limit.
        let hold = try XCTUnwrap(MetricsStore.concurrencyHold(
            from: budgetPlan(16, [(4096, 16), (16384, 9), (32768, 4)])))
        XCTAssertEqual(hold.lanes, 16)
        XCTAssertEqual(hold.typical.map(\.context), [4096, 16384, 32768])
        XCTAssertEqual(hold.typical.map(\.requests), [16, 9, 4])
        // Nothing to say when memory holds every lane at every context.
        XCTAssertNil(MetricsStore.concurrencyHold(from: budgetPlan(8, [(4096, 8), (16384, 8)])))
        // No plan, no budget, no lane limit, no typical entries: nothing.
        XCTAssertNil(MetricsStore.concurrencyHold(from: nil))
        XCTAssertNil(MetricsStore.concurrencyHold(
            from: StatusDoc.MemoryPlan(device: nil, model: nil, budget: nil)))
        XCTAssertNil(MetricsStore.concurrencyHold(from: budgetPlan(nil, [(4096, 1)])))
        XCTAssertNil(MetricsStore.concurrencyHold(from: budgetPlan(8, [])))
        // Entries missing either field are dropped; the rest keep the
        // server's order.
        let mixed = try XCTUnwrap(MetricsStore.concurrencyHold(
            from: budgetPlan(8, [(4096, nil), (8192, 3), (16384, 8)])))
        XCTAssertEqual(mixed.typical.map(\.context), [8192, 16384])
        XCTAssertEqual(mixed.typical.map(\.requests), [3, 8])
        // Only incomplete entries: nothing left to show.
        XCTAssertNil(MetricsStore.concurrencyHold(from: budgetPlan(8, [(4096, nil)])))
    }

    /// The benchmark's TTFT figures are tens of milliseconds when the
    /// prefix cache hits: Fmt.ms keeps them readable where one-decimal
    /// seconds would round to "0.0s", and switches to seconds above a
    /// second.
    func testLatencyFormattingSwitchesToMilliseconds() {
        XCTAssertEqual(Fmt.ms(20.5), "20.5 ms")
        XCTAssertEqual(Fmt.ms(850), "850 ms")
        XCTAssertEqual(Fmt.ms(1200), "1.2 s")
        XCTAssertEqual(Fmt.ms(nil), "—")
    }

    /// The token counts at typical context sizes render as round binary
    /// K/M; odd counts fall back to the decimal rendering.
    func testTypicalContextTokenFormatting() {
        XCTAssertEqual(Fmt.tokens(4096), "4K")
        XCTAssertEqual(Fmt.tokens(16384), "16K")
        XCTAssertEqual(Fmt.tokens(32768), "32K")
        XCTAssertEqual(Fmt.tokens(1_048_576), "1M")
        XCTAssertEqual(Fmt.tokens(5000), "5K")
        XCTAssertEqual(Fmt.tokens(4608), "4.6K")
    }

    // MARK: - The benchmark and the API key's poll state

    func testActiveRequestsFlagFollowsTheDocument() {
        let store = MetricsStore()
        XCTAssertFalse(store.hasActiveRequests)
        store.apply(status: activeDoc(progress: 5))
        XCTAssertTrue(store.hasActiveRequests)
        store.apply(status: idleDoc())
        XCTAssertFalse(store.hasActiveRequests)
    }

    func testASuccessfulPollClearsTheKeyMismatch() {
        let store = MetricsStore()
        store.apiKeyMismatch = true
        store.apply(status: idleDoc())
        XCTAssertFalse(store.apiKeyMismatch)
    }
}
