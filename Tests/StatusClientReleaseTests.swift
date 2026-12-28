import XCTest
@testable import SplashMenuBar

/// Decode contract for the newer optional /status fields (memory_plan,
/// memory_governor, state, the KV window, disk saturation/demotions,
/// ANE re-runs): a server that reports none of them must decode exactly
/// as before, and a server that reports all of them must decode them.
/// Plus the `releaseMemory` POST helper and its status mapping.
final class StatusClientReleaseTests: XCTestCase {

    private func decode(_ json: String) throws -> StatusDoc {
        try JSONDecoder().decode(StatusDoc.self, from: json.data(using: .utf8)!)
    }

    /// A minimal document with none of the new fields: exactly the shape
    /// an older splash reports.
    private let oldSchemaJSON = """
    {
      "ready": true,
      "instance": {"pid": 1, "model": "m", "port": 18081},
      "metrics": {"ttft_ms": {"p50": 1000, "p95": 2000},
                   "decode_tokens_per_second": 67},
      "kv": {"allocated_bytes": 1024},
      "disk": {"used_bytes": 10, "limit_bytes": 20, "writes_gated": "no"},
      "ane_ffn": {"state": "split", "share": 0.5}
    }
    """

    /// The old schema decodes, every existing field lands, and every new
    /// field is simply absent.
    func testOldSchemaDecodesWithNewFieldsNil() throws {
        let d = try decode(oldSchemaJSON)
        XCTAssertTrue(d.ready == true)
        XCTAssertEqual(d.metrics?.ttft_ms?.p50, 1000)
        XCTAssertEqual(d.kv?.allocated_bytes, 1024)
        XCTAssertEqual(d.disk?.used_bytes, 10)
        XCTAssertEqual(d.ane_ffn?.share, 0.5)
        XCTAssertNil(d.memory_plan)
        XCTAssertNil(d.memory_governor)
        XCTAssertNil(d.state)
        XCTAssertNil(d.kv?.window)
        XCTAssertNil(d.disk?.saturation)
        XCTAssertNil(d.disk?.kv_demotions)
        XCTAssertNil(d.disk?.kv_demotions_refused)
        XCTAssertNil(d.ane_ffn?.reruns)
        // The splash 1.8.1 blocks are absent on older servers too.
        XCTAssertNil(d.gpu_share)
        XCTAssertNil(d.strict_thinking)
    }

    /// A document with every new field in place: each one must land on
    /// the right property.
    func testNewFieldsDecode() throws {
        let json = """
        {
          "ready": true,
          "instance": {"pid": 1, "model": "m", "port": 18081},
          "memory_plan": {
            "device": {"physical_memory_bytes": 32212254720,
                        "device_name": "Apple M3 Max"},
            "model": {"memory": {"total_weights_bytes": 12884901888}}
          },
          "memory_governor": {"limit_bytes": 20000000000,
                               "headroom_bytes": 1000000000,
                               "host_available_bytes": 15000000000,
                               "growth_allowed": true},
          "state": {"resident_bytes": 18000000000, "evictions": 3},
          "kv": {"allocated_bytes": 1024,
                 "window": {"slim_pages": 100, "full_pages": 200,
                            "trimmed_pages": 50, "reclaimable_bytes": 400000000}},
          "disk": {"used_bytes": 10, "limit_bytes": 20, "saturation": 0.5,
                   "kv_demotions": 7, "kv_demotions_refused": 1},
          "ane_ffn": {"state": "split", "share": 0.5, "reruns": 42},
          "gpu_share": {"percent": 50, "paused_ms": 250.25},
          "strict_thinking": {"mode": "on", "requests": 3,
                               "thinking_open_at_length": 0}
        }
        """
        let d = try decode(json)
        XCTAssertEqual(d.memory_plan?.device?.physical_memory_bytes, 32212254720)
        XCTAssertEqual(d.memory_plan?.device?.device_name, "Apple M3 Max")
        XCTAssertEqual(d.memory_plan?.model?.memory?.total_weights_bytes, 12884901888)
        XCTAssertEqual(d.memory_governor?.limit_bytes, 20000000000)
        XCTAssertEqual(d.memory_governor?.headroom_bytes, 1000000000)
        XCTAssertEqual(d.memory_governor?.host_available_bytes, 15000000000)
        XCTAssertEqual(d.memory_governor?.growth_allowed, true)
        XCTAssertEqual(d.state?.resident_bytes, 18000000000)
        XCTAssertEqual(d.state?.evictions, 3)
        XCTAssertEqual(d.kv?.window?.slim_pages, 100)
        XCTAssertEqual(d.kv?.window?.full_pages, 200)
        XCTAssertEqual(d.kv?.window?.trimmed_pages, 50)
        XCTAssertEqual(d.kv?.window?.reclaimable_bytes, 400000000)
        XCTAssertEqual(d.disk?.saturation, 0.5)
        XCTAssertEqual(d.disk?.kv_demotions, 7)
        XCTAssertEqual(d.disk?.kv_demotions_refused, 1)
        XCTAssertEqual(d.ane_ffn?.reruns, 42)
        XCTAssertEqual(d.gpu_share?.percent, 50)
        XCTAssertEqual(d.gpu_share?.paused_ms, 250.25)
        XCTAssertEqual(d.strict_thinking?.mode, "on")
        XCTAssertEqual(d.strict_thinking?.requests, 3)
        XCTAssertEqual(d.strict_thinking?.thinking_open_at_length, 0)
    }

    // MARK: - releaseMemory (POST /v1/memory/release, through the
    //          direct loopback connection)

    /// A loopback HTTP server answering every POST with the given status
    /// code (the StatusClientTests probe-server approach).
    private func startTestServer(port: Int, code: Int) throws -> Process {
        let script = """
        import http.server, sys
        class H(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                self.send_response(int(sys.argv[2]))
                self.send_header("Content-Length", "2")
                self.end_headers()
                self.wfile.write(b"ok")
            def log_message(self, *args): pass
        http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-c", script, String(port), String(code)]
        p.environment = ProcessInfo.processInfo.environment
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
        guard bound == 0 else { return 18099 }
        var got = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &got) {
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
            guard inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr) == 1 else {
                continue   // can't happen
            }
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

    /// 200 → released, 409 → busy, any other answer → error, each over the
    /// direct loopback connection.
    func testReleaseMemoryMapsStatusCodes() async throws {
        let expectations: [(Int, StatusClient.ReleaseResult)] = [
            (200, .released),
            (409, .busy),
            (500, .error),
        ]
        for (code, expected) in expectations {
            let port = freePort()
            let server = try startTestServer(port: port, code: code)
            guard waitUntilPortOpens(port) else {
                server.terminate()
                return XCTFail("test server did not start")
            }
            defer { server.terminate() }
            let result = await StatusClient.releaseMemory(port: port, timeout: 3)
            XCTAssertEqual(result, expected, "HTTP \(code) should map to \(expected)")
        }
    }

    /// A port nothing listens on maps to error, not a hang.
    func testReleaseMemoryConnectionRefusedIsError() async {
        let port = freePort()   // closed again by freePort's `defer`
        let result = await StatusClient.releaseMemory(port: port, timeout: 2)
        XCTAssertEqual(result, .error)
    }

    // MARK: - setGpuShare (POST /v1/gpu-share, through the direct
    //          loopback connection)

    /// 200 → applied, 202 → deferred (the engine takes it after its
    /// current command), and every refusal — 400 a share outside 50–100,
    /// 401 unauthorized, 415 a wrong content type, 503 an engine that
    /// isn't ready — → error.
    func testSetGpuShareMapsStatusCodes() async throws {
        let expectations: [(Int, StatusClient.GpuShareResult)] = [
            (200, .applied),
            (202, .deferred),
            (400, .error),
            (401, .error),
            (415, .error),
            (503, .error),
        ]
        for (code, expected) in expectations {
            let port = freePort()
            let server = try startTestServer(port: port, code: code)
            guard waitUntilPortOpens(port) else {
                server.terminate()
                return XCTFail("test server did not start")
            }
            defer { server.terminate() }
            let result = await StatusClient.setGpuShare(port: port, percent: 75, timeout: 3)
            XCTAssertEqual(result, expected, "HTTP \(code) should map to \(expected)")
        }
    }

    /// A port nothing listens on maps to error, not a hang.
    func testSetGpuShareConnectionRefusedIsError() async {
        let port = freePort()   // closed again by freePort's `defer`
        let result = await StatusClient.setGpuShare(port: port, percent: 75, timeout: 2)
        XCTAssertEqual(result, .error)
    }

    /// The request's shape: POST to /v1/gpu-share with a JSON body
    /// carrying the share and an `application/json` content type — the
    /// contract splash 1.8.1+ reads (a wrong content type is a 415).
    func testSetGpuShareSendsAPostWithAJsonPercentBody() async throws {
        let port = freePort()
        let received = FileManager.default.temporaryDirectory
            .appendingPathComponent("splashmb-gpushare-\(UUID().uuidString)")
        let server = try startRecordingServer(port: port, record: received)
        guard waitUntilPortOpens(port) else {
            server.terminate()
            return XCTFail("test server did not start")
        }
        defer {
            server.terminate()
            try? FileManager.default.removeItem(at: received)
        }
        let result = await StatusClient.setGpuShare(port: port, percent: 75, timeout: 3)
        XCTAssertEqual(result, .applied, "the recording server answers 200")
        let raw = try String(contentsOf: received, encoding: .utf8)
        XCTAssertTrue(raw.hasPrefix("POST /v1/gpu-share HTTP/1.1"), raw)
        // The content type is what splash 1.8.1+ reads (a wrong one is a
        // 415); the recording server echoes the header's own casing, so
        // the check is case-insensitive.
        XCTAssertTrue(raw.lowercased().contains("content-type: application/json"), raw)
        let body = raw.components(separatedBy: "\r\n\r\n").last ?? ""
        // The body is JSON with exactly the share: no extra keys, and the
        // number unquoted (splash reads it as an integer).
        let parsed = try JSONSerialization.jsonObject(with: Data(body.utf8))
        let dict = parsed as? [String: Any]
        XCTAssertEqual(dict?.keys.sorted(), ["percent"])
        XCTAssertEqual(dict?["percent"] as? Int, 75)
    }

    /// A loopback HTTP server answering every POST with 200 and writing
    /// the request's raw bytes — request line, headers and body — to
    /// `record`, so a test can assert what the client actually sent.
    private func startRecordingServer(port: Int, record: URL) throws -> Process {
        let script = """
        import http.server, sys
        class H(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                n = int(self.headers.get("Content-Length") or 0)
                body = self.rfile.read(n) if n else b""
                with open(sys.argv[2], "wb") as f:
                    f.write(self.requestline.encode() + b"\\r\\n")
                    for k, v in self.headers.items():
                        f.write(("%s: %s\\r\\n" % (k, v)).encode())
                    f.write(b"\\r\\n")
                    f.write(body)
                self.send_response(200)
                self.send_header("Content-Length", "2")
                self.end_headers()
                self.wfile.write(b"ok")
            def log_message(self, *args): pass
        http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-c", script, String(port), record.path]
        p.environment = ProcessInfo.processInfo.environment
        try p.run()
        return p
    }
}
