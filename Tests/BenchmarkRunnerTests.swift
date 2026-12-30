import Darwin
import XCTest
@testable import SplashMenuBar

/// The benchmark run: the figures parsed out of a reply, the fixed
/// prompts, and the three-request flow against a local mock server —
/// including the cache salt that makes the cold run cold and the
/// repeat cached, and the failure mapping.
final class BenchmarkRunnerTests: XCTestCase {

    // MARK: - Pure parsing

    func testFiguresParseTheTimingsAndUsageBlocks() throws {
        let data = Data(#"""
        {"choices": [{"message": {"content": "x"}, "finish_reason": "stop"}],
         "usage": {"prompt_tokens": 800, "completion_tokens": 64, "total_tokens": 864},
         "timings": {"prompt_n": 800, "prompt_ms": 1250.5, "prompt_per_second": 639.7,
                     "predicted_n": 64, "predicted_ms": 640.0, "predicted_per_second": 99.9,
                     "cache_n": 0}}
        """#.utf8)
        let f = try XCTUnwrap(BenchmarkRunner.Figures.parse(data))
        XCTAssertEqual(f.promptMS, 1250.5)
        XCTAssertEqual(f.promptPerSecond, 639.7)
        XCTAssertEqual(f.predictedPerSecond, 99.9)
        XCTAssertEqual(f.predictedMS, 640.0)
        XCTAssertEqual(f.promptTokens, 800)
        XCTAssertEqual(f.completionTokens, 64)
    }

    /// A reply that parses but carries no `timings`/`usage` figures
    /// (a server too old to report them): the parse succeeds with nils,
    /// and the run's own guard is what refuses it. Garbage parses to nil.
    func testFiguresWithoutTimingsParseToNils() throws {
        let f = try XCTUnwrap(BenchmarkRunner.Figures.parse(
            Data(#"{"id": "x", "choices": []}"#.utf8)))
        XCTAssertNil(f.promptMS)
        XCTAssertNil(f.promptPerSecond)
        XCTAssertNil(f.predictedPerSecond)
        XCTAssertNil(f.completionTokens)
        XCTAssertNil(BenchmarkRunner.Figures.parse(Data("not json".utf8)))
    }

    func testErrorMessageReadsTheErrorBlock() throws {
        let d = Data(#"{"error": {"message": "missing key", "type": "auth"}}"#.utf8)
        XCTAssertEqual(BenchmarkRunner.errorMessage(in: d), "missing key")
        XCTAssertNil(BenchmarkRunner.errorMessage(in: Data(#"{"error": {"code": 1}}"#.utf8)))
        XCTAssertNil(BenchmarkRunner.errorMessage(in: Data("not json".utf8)))
    }

    /// The aggregate is totals over totals for the rates — a sustained
    /// rate, not an average of per-cycle averages — and means for the
    /// times to first token.
    func testAggregateCombinesCyclesAsTotalsAndMeans() throws {
        let cycles = [
            BenchmarkRunner.CycleFigures(decodeTokens: 100, decodeMS: 1000,
                                         coldPromptTokens: 800, coldPromptMS: 400,
                                         cachedPromptMS: 20),
            BenchmarkRunner.CycleFigures(decodeTokens: 60, decodeMS: 1000,
                                         coldPromptTokens: 800, coldPromptMS: 800,
                                         cachedPromptMS: 40),
        ]
        let r = BenchmarkRunner.aggregate(cycles, durationSeconds: 30,
                                          model: "m", splashVersion: nil)
        XCTAssertEqual(r.cycles, 2)
        XCTAssertEqual(r.durationSeconds, 30)
        XCTAssertEqual(r.decodeTps, 80, accuracy: 0.0001, "160 tokens over 2 s")
        XCTAssertEqual(r.prefillTps, 1600 / 1.2, accuracy: 0.0001,
                       "1600 prompt tokens over 1.2 s")
        XCTAssertEqual(r.coldTTFTSeconds, 0.6, accuracy: 0.0001, "mean(400, 800)")
        XCTAssertEqual(r.cachedTTFTSeconds, 0.03, accuracy: 0.0001, "mean(20, 40)")
    }

    /// The run repeats the cycle until the duration elapses: at least
    /// one cycle, and a duration no shorter than asked (the last cycle
    /// runs to completion).
    func testRunRepeatsTheCycleUntilTheDurationElapses() async throws {
        try await withMockServer(mode: "ok") { port, _ in
            let result = try await BenchmarkRunner.run(port: port, apiKey: nil,
                                                       model: "test-model",
                                                       splashVersion: nil,
                                                       duration: 0.25, timeout: 10)
            XCTAssertGreaterThanOrEqual(result.cycles, 1)
            XCTAssertGreaterThanOrEqual(result.durationSeconds, 0.25)
        }
    }

    /// The three runs are fixed: the same prompts and lengths every
    /// time, so two machines' figures compare.
    func testPromptsAndLengthsAreFixed() {
        let repeats = BenchmarkRunner.prefillPrompt
            .components(separatedBy: BenchmarkRunner.prefillSentence).count - 1
        XCTAssertEqual(repeats, BenchmarkRunner.prefillRepeats)
        XCTAssertFalse(BenchmarkRunner.decodePrompt.isEmpty)
        XCTAssertEqual(BenchmarkRunner.decodeMaxTokens, 64)
        XCTAssertEqual(BenchmarkRunner.prefillMaxTokens, 1)
    }

    // MARK: - Against a local mock server

    /// A mock splash: POSTs to /v1/chat/completions are recorded (one
    /// JSON object per line) and answered with a canned chat reply.
    /// mode "401" answers the key gate; mode "notimings" answers a
    /// reply without the timings block.
    private func startMockServer(port: Int, bodies: URL, mode: String) throws -> Process {
        let script = """
        import http.server, json, os, sys
        class H(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                n = int(self.headers.get("Content-Length", 0) or 0)
                body = self.rfile.read(n) if n else b""
                with open(os.environ["BODIES"], "ab") as f:
                    f.write(body + b"\\n")
                mode = os.environ.get("MODE", "ok")
                if mode == "401":
                    payload = json.dumps({"error": {"message": "missing key",
                                                    "type": "auth"}}).encode()
                    self.send_response(401)
                elif mode == "notimings":
                    payload = json.dumps({"id": "x", "choices": [
                        {"message": {"content": "x"}, "finish_reason": "stop"}]}).encode()
                    self.send_response(200)
                else:
                    payload = json.dumps({
                        "id": "x",
                        "choices": [{"message": {"content": "x"},
                                     "finish_reason": "stop"}],
                        "usage": {"prompt_tokens": 800, "completion_tokens": 64,
                                  "total_tokens": 864},
                        "timings": {"prompt_n": 800, "prompt_ms": 250.0,
                                    "prompt_per_second": 40.0, "predicted_n": 64,
                                    "predicted_ms": 640.0,
                                    "predicted_per_second": 100.0, "cache_n": 0},
                    }).encode()
                    self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
            def log_message(self, *args): pass
        http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
        """
        try "".write(to: bodies, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-c", script, String(port)]
        var env = ProcessInfo.processInfo.environment
        env["BODIES"] = bodies.path
        env["MODE"] = mode
        p.environment = env
        try p.run()
        return p
    }

    /// A free IPv4 loopback port: bind to 0 and take the assigned number.
    private func freePort() -> Int {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        defer { close(fd) }
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = 0
        let bound: Int32 = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bound == 0 else { return 18199 }
        var got = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let _ = withUnsafeMutablePointer(to: &got) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        return Int(UInt16(bigEndian: got.sin_port))
    }

    private func waitUntilPortOpens(_ port: Int, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(port)).bigEndian
            guard inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr) == 1 else { continue }
            let rc = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            if rc == 0 { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    private func withMockServer(mode: String,
                                _ block: (Int, URL) async throws -> Void) async throws {
        let port = freePort()
        let bodies = FileManager.default.temporaryDirectory
            .appendingPathComponent("benchmark-test-\(UUID().uuidString).jsonl")
        let server = try startMockServer(port: port, bodies: bodies, mode: mode)
        defer {
            server.terminate()
            try? FileManager.default.removeItem(at: bodies)
        }
        guard waitUntilPortOpens(port) else {
            XCTFail("mock server did not start")
            return
        }
        try await block(port, bodies)
    }

    /// The happy path: three requests — a decode without a salt, a cold
    /// prefill with a fresh one, and the repeat with the same one — and
    /// the server's own figures come back.
    func testRunMakesThreeRequestsAndReturnsServerFigures() async throws {
        try await withMockServer(mode: "ok") { port, bodies in
            // Duration 0: the loop runs its one guaranteed cycle, so the
            // request log below is exactly the cycle's three requests.
            let result = try await BenchmarkRunner.run(port: port, apiKey: nil,
                                                       model: "test-model",
                                                       splashVersion: "1.9.3",
                                                       duration: 0, timeout: 10)
            XCTAssertEqual(result.model, "test-model")
            XCTAssertEqual(result.cycles, 1)
            XCTAssertEqual(result.splashVersion, "1.9.3")
            XCTAssertEqual(result.decodeTps, 100)
            // The aggregate computes rates as totals over totals, so
            // the fixture's own numbers decide: 800 prompt tokens over
            // the mock's 250 ms prefill (its prompt_per_second field is
            // deliberately inconsistent — the pure aggregate test pins
            // the arithmetic).
            XCTAssertEqual(result.prefillTps, 3200, accuracy: 0.0001)
            XCTAssertEqual(result.coldTTFTSeconds, 0.25, accuracy: 0.0001)
            XCTAssertEqual(result.cachedTTFTSeconds, 0.25, accuracy: 0.0001)

            let lines = try String(contentsOf: bodies, encoding: .utf8)
                .split(separator: "\n").map(String.init).filter { !$0.isEmpty }
            XCTAssertEqual(lines.count, 3)
            let reqs = try lines.map { line in
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8))
                    as? [String: Any])
            }
            // The decode runs first, whole, without a salt.
            XCTAssertNil(reqs[0]["cache_salt"])
            XCTAssertEqual(reqs[0]["max_tokens"] as? Int, 64)
            XCTAssertEqual(reqs[0]["ignore_eos"] as? Bool, true)
            // The prefill runs ask for one token…
            XCTAssertEqual(reqs[1]["max_tokens"] as? Int, 1)
            XCTAssertEqual(reqs[2]["max_tokens"] as? Int, 1)
            // …on the fixed prompt…
            for i in [1, 2] {
                let messages = try XCTUnwrap(reqs[i]["messages"] as? [[String: Any]])
                XCTAssertEqual(messages.first?["content"] as? String,
                               BenchmarkRunner.prefillPrompt)
            }
            // …and share one fresh salt: the cold run cannot be cached,
            // the repeat is served from the prefix cache.
            let salt1 = try XCTUnwrap(reqs[1]["cache_salt"] as? String)
            let salt2 = try XCTUnwrap(reqs[2]["cache_salt"] as? String)
            XCTAssertFalse(salt1.isEmpty)
            XCTAssertEqual(salt1, salt2)
        }
    }

    func testRunReportsARefusedRequest() async throws {
        try await withMockServer(mode: "401") { port, _ in
            do {
                _ = try await BenchmarkRunner.run(port: port, apiKey: nil,
                                                  model: "test-model",
                                                  splashVersion: nil, timeout: 10)
                XCTFail("expected the run to be refused")
            } catch let BenchmarkFailure.refused(status, message) {
                XCTAssertEqual(status, 401)
                XCTAssertEqual(message, "missing key")
            }
        }
    }

    func testRunRejectsAServerWithoutTimings() async throws {
        try await withMockServer(mode: "notimings") { port, _ in
            do {
                _ = try await BenchmarkRunner.run(port: port, apiKey: nil,
                                                  model: "test-model",
                                                  splashVersion: nil, timeout: 10)
                XCTFail("expected a server-too-old refusal")
            } catch BenchmarkFailure.serverTooOld {
                // The reply carried no figures to read.
            }
        }
    }
}