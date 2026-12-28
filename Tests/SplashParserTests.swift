import XCTest
@testable import SplashMenuBar

/// Fixtures for the line formats `splash serve` actually prints. The middle
/// dot and arrow are U+00B7 / U+2192, exactly as splash emits them.
final class SplashParserTests: XCTestCase {
    func testDoneLine() {
        let line = "12:00:01 req 7 Done \u{B7} input 1200 \u{B7} cached 800 \u{B7} deduplicated 12 \u{B7} output 512 \u{B7} TTFT 0.31s \u{B7} 58.9 tok/s \u{B7} 2.1 tok/cycle"
        guard case let .request(r) = SplashParser.parse(line) else {
            return XCTFail("expected .request")
        }
        XCTAssertFalse(r.isStarted)
        XCTAssertEqual(r.requestID, 7)
        XCTAssertEqual(r.input, 1200)
        XCTAssertEqual(r.cached, 800)
        XCTAssertEqual(r.deduplicated, 12)
        XCTAssertEqual(r.output, 512)
        guard let ttft = r.ttftSeconds, let tps = r.tokensPerSecond,
              let tpc = r.tokensPerCycle else {
            return XCTFail("missing ttft/tps/tpc")
        }
        XCTAssertEqual(ttft, 0.31, accuracy: 0.001)
        XCTAssertEqual(tps, 58.9, accuracy: 0.001)
        XCTAssertEqual(tpc, 2.1, accuracy: 0.001)
    }

    func testDoneLineWithoutExtras() {
        guard case let .request(r) = SplashParser.parse("12:00:01 req 7 Done") else {
            return XCTFail("expected .request")
        }
        XCTAssertFalse(r.isStarted)
        XCTAssertNil(r.output)
        XCTAssertNil(r.tokensPerSecond)
    }

    func testStartedLine() {
        guard case let .request(r) = SplashParser.parse("12:00:00 req 7 Started") else {
            return XCTFail("expected .request")
        }
        XCTAssertTrue(r.isStarted)
        XCTAssertEqual(r.requestID, 7)
        XCTAssertNil(r.input)
    }

    /// splash 1.7+ prints the kind as a bare first segment ("Started \u{B7}
    /// request 7 \u{B7} …") rather than appending it to a multi-word head.
    func testStartedLine17BareHead() {
        guard case let .request(r) = SplashParser.parse(
            "Started \u{B7} request 7 \u{B7} input 54 \u{B7} cached 0 \u{B7} effort low \u{B7} thinking on") else {
            return XCTFail("expected .request")
        }
        XCTAssertTrue(r.isStarted)
        XCTAssertEqual(r.requestID, 7)
        XCTAssertEqual(r.input, 54)
        XCTAssertEqual(r.cached, 0)
    }

    func testDoneLine17BareHead() {
        guard case let .request(r) = SplashParser.parse(
            "Done \u{B7} request 7 \u{B7} input 54 \u{B7} cached 0 \u{B7} output 4 \u{B7} TTFT 0.4s \u{B7} 47.7 tok/s \u{B7} 4.0 tok/cycle") else {
            return XCTFail("expected .request")
        }
        XCTAssertFalse(r.isStarted)
        XCTAssertEqual(r.requestID, 7)
        XCTAssertEqual(r.output, 4)
        guard let ttft = r.ttftSeconds, let tps = r.tokensPerSecond else {
            return XCTFail("missing ttft/tps")
        }
        XCTAssertEqual(ttft, 0.4, accuracy: 0.001)
        XCTAssertEqual(tps, 47.7, accuracy: 0.001)
    }

    /// splash 1.9.3 prefixes lines with "YYYY-MM-DD HH:MM:SS " instead of
    /// "HH:MM:SS ". The parser strips either, so the event an old-format
    /// line yields is the event a new-format one yields. A request's own
    /// timestamp comes from the prefix's clock, so it stays out of the
    /// comparison — the testDoneLineParsesTimestamp cases cover the clock.
    func test193TimestampedLinesMatchTheOldFormat() {
        // splash 1.9.3's own test fake prints these two strings; the last
        // two are kinds the parser matches by prefix.
        let pairs: [(old: String, new: String)] = [
            ("23:59:59 Started \u{B7} request 1 \u{B7} input 13 \u{B7} cached 0",
             "2026-12-25 23:59:59 Started \u{B7} request 1 \u{B7} input 13 \u{B7} cached 0"),
            ("23:59:59 Done \u{B7} request 1 \u{B7} input 13 \u{B7} cached 0 \u{B7} output 1"
                + " \u{B7} TTFT 0.4s \u{B7} 2.5 tok/s",
             "2026-12-25 23:59:59 Done \u{B7} request 1 \u{B7} input 13 \u{B7} cached 0"
                + " \u{B7} output 1 \u{B7} TTFT 0.4s \u{B7} 2.5 tok/s"),
            ("12:00:00 Thermal state: nominal \u{2192} fair",
             "2026-12-25 12:00:00 Thermal state: nominal \u{2192} fair"),
            ("12:00:00 Weights loaded in 3.08 s.",
             "2026-12-25 12:00:00 Weights loaded in 3.08 s."),
        ]
        /// A request's parsed payload; the timestamp is left out, since it
        /// comes from the prefix's clock.
        func payload(_ event: SplashEvent) -> String {
            guard case let .request(r) = event else { return "\(event)" }
            return "\(r.isStarted) \(r.requestID ?? -1) \(r.input ?? -1)"
                + " \(r.cached ?? -1) \(r.output ?? -1)"
                + " \(r.ttftSeconds ?? -1) \(r.tokensPerSecond ?? -1)"
        }
        for pair in pairs {
            XCTAssertEqual(payload(SplashParser.parse(pair.old)),
                           payload(SplashParser.parse(pair.new)),
                           "\(pair.old) vs \(pair.new)")
        }
    }

    func testFetchingLine() {
        guard case let .fetching(repo, files, bytes?) = SplashParser.parse(
            "Fetching 3 file(s), 16.50 GB, from owner/repo@abc123; using xet") else {
            return XCTFail("expected .fetching")
        }
        XCTAssertEqual(repo, "owner/repo")
        XCTAssertEqual(files, 3)
        XCTAssertEqual(bytes, 16.5e9, accuracy: 1e3)
    }

    func testXetByteBar() {
        guard case let .progress(bar) = SplashParser.parse(
            "Reconstructing (xet):  42%|####    |  6.93GB / 16.5GB,  52.1MB/s") else {
            return XCTFail("expected .progress")
        }
        XCTAssertEqual(bar.fraction, 0.42, accuracy: 0.001)
        XCTAssertEqual(bar.label, "Reconstructing (xet)")
        XCTAssertEqual(bar.done, "6.93GB")
        XCTAssertEqual(bar.total, "16.5GB")
        XCTAssertEqual(bar.rate, "52.1MB/s")
        XCTAssertTrue(bar.isBytes)
        XCTAssertNotNil(bar.eta)
    }

    func testClassicTqdmBar() {
        guard case let .progress(bar) = SplashParser.parse(
            "model.gguf:  42%|####    | 6.93G/16.5G [02:10<03:00, 52.1MB/s]") else {
            return XCTFail("expected .progress")
        }
        XCTAssertEqual(bar.fraction, 0.42, accuracy: 0.001)
        XCTAssertEqual(bar.label, "model.gguf")
        XCTAssertEqual(bar.done, "6.93GB")
        XCTAssertEqual(bar.total, "16.5GB")
        XCTAssertEqual(bar.eta, "03:00")
        XCTAssertEqual(bar.rate, "52.1MB/s")
        XCTAssertTrue(bar.isBytes)
    }

    func testFileCountBarIsNotBytes() {
        guard case let .progress(bar) = SplashParser.parse(
            "Fetching 3 files: 33%|#     | 1/3 [00:05<00:10, 1.2file/s]") else {
            return XCTFail("expected .progress")
        }
        XCTAssertEqual(bar.done, "1")
        XCTAssertEqual(bar.total, "3")
        XCTAssertFalse(bar.isBytes)
    }

    func testJsonDownloadLine() {
        guard case let .progress(bar) = SplashParser.parse(
            #"{"event": "download", "repo": "owner/repo", "done": 5000, "total": 20000}"#) else {
            return XCTFail("expected .progress")
        }
        XCTAssertEqual(bar.fraction, 0.25, accuracy: 0.001)
        // Display string comes from the app's own formatter (locale-dependent).
        XCTAssertEqual(bar.done, SplashParser.decimalBytes(5000))
        XCTAssertEqual(bar.total, SplashParser.decimalBytes(20000))
        XCTAssertTrue(bar.isBytes)
    }

    func testReadyLine() {
        guard case let .ready(model, context, url) = SplashParser.parse(
            "14:22:03 Ready \u{B7} owner/repo \u{B7} context 256K \u{B7} http://127.0.0.1:8081") else {
            return XCTFail("expected .ready")
        }
        XCTAssertEqual(model, "owner/repo")
        XCTAssertEqual(context, "256K")
        XCTAssertEqual(url, "http://127.0.0.1:8081")
    }

    func testThermalTransition() {
        guard case let .thermal(from, to) = SplashParser.parse(
            "Thermal state: nominal \u{2192} fair") else {
            return XCTFail("expected .thermal")
        }
        XCTAssertEqual(from, "nominal")
        XCTAssertEqual(to, "fair")
    }

    func testWeightsLoaded() {
        guard case let .weightsLoaded(s) = SplashParser.parse("Weights loaded in 3.08 s.") else {
            return XCTFail("expected .weightsLoaded")
        }
        XCTAssertEqual(s, 3.08, accuracy: 0.001)
    }

    func testSelectedLine() {
        guard case let .selected(file, repo) = SplashParser.parse(
            "Selected /models/owner/repo/Qwen3.8-27B-UD-Q4_K_M.gguf from owner/repo.") else {
            return XCTFail("expected .selected")
        }
        XCTAssertEqual(file, "/models/owner/repo/Qwen3.8-27B-UD-Q4_K_M.gguf")
        XCTAssertEqual(repo, "owner/repo")
    }

    func testLoadingLine() {
        guard case let .loading(model) = SplashParser.parse("Loading \u{B7} owner/repo") else {
            return XCTFail("expected .loading")
        }
        XCTAssertEqual(model, "owner/repo")
    }

    func testUnknownLineIsRaw() {
        guard case .raw = SplashParser.parse("some plain output line") else {
            return XCTFail("expected .raw")
        }
    }

    private func bc(_ s: String) -> Double {
        SplashParser.byteCount(s) ?? -1
    }

    func testByteCount() {
        XCTAssertEqual(bc("6.93GB"), 6.93e9, accuracy: 1e3)
        XCTAssertEqual(bc("6.93G"), 6.93e9, accuracy: 1e3)
        XCTAssertEqual(bc("446kB"), 446_000, accuracy: 1)
        XCTAssertEqual(bc("52.1MB"), 52.1e6, accuracy: 1)
    }

    func testDoneLineParsesTimestamp() {
        for line in [
            "14:22:03 req 7 Done · input 10 · output 5 · TTFT 0.2s · 50 tok/s",
            "14:22:03 Done · request 7 · input 10 · output 5 · TTFT 0.2s · 50 tok/s",
        ] {
            guard case let .request(r) = SplashParser.parse(line) else {
                return XCTFail("expected .request for \(line)")
            }
            let c = Calendar.current.dateComponents([.hour, .minute, .second], from: r.timestamp)
            XCTAssertEqual(c.hour, 14)
            XCTAssertEqual(c.minute, 22)
            XCTAssertEqual(c.second, 3)
        }
    }

    func testDecimalBytesHandlesNonFinite() {
        XCTAssertEqual(SplashParser.decimalBytes(.nan), SplashParser.decimalBytes(0))
        XCTAssertEqual(SplashParser.decimalBytes(-10), SplashParser.decimalBytes(0))
        XCTAssertFalse(SplashParser.decimalBytes(.infinity).isEmpty)
    }

    /// Finite values at or above 2^63 must clamp, not trap converting
    /// `Double(Int64.max)` (which rounds up to exactly 2^63).
    func testDecimalBytesClampsAboveInt64Max() {
        XCTAssertEqual(SplashParser.decimalBytes(1e19),
                       SplashParser.decimalBytes(Double(Int64.max)))
        XCTAssertEqual(SplashParser.decimalBytes(9.3e18),
                       SplashParser.decimalBytes(Double(Int64.max)))
    }

    func testJsonDownloadLineHugeDoneDoesNotTrap() {
        guard case let .progress(bar) = SplashParser.parse(
            #"{"event": "download", "repo": "owner/repo", "done": 1e19, "total": 2e19}"#) else {
            return XCTFail("expected .progress")
        }
        XCTAssertEqual(bar.fraction, 0.5, accuracy: 0.001)
        XCTAssertEqual(bar.done, SplashParser.decimalBytes(Double(Int64.max)))
    }

    func testJsonDownloadLineNegativeDoneClampsFraction() {
        guard case let .progress(bar) = SplashParser.parse(
            #"{"event": "download", "repo": "owner/repo", "done": -100, "total": 20000}"#) else {
            return XCTFail("expected .progress")
        }
        XCTAssertEqual(bar.fraction, 0)
    }

    func testRetryLineWithoutAndWithTimestamp() {
        for line in [
            "Retry \u{B7} request 7 \u{B7} after the engine restart",
            "12:00:01 Retry \u{B7} request 7 \u{B7} after the engine restart",
        ] {
            guard case let .retriedRequest(id) = SplashParser.parse(line) else {
                return XCTFail("expected .retriedRequest for \(line)")
            }
            XCTAssertEqual(id, 7)
        }
        if case .retriedRequest = SplashParser.parse("Retry \u{B7} after the engine restart") {
            XCTFail("retry line without request <N> should not parse as .retriedRequest")
        }
    }
}
