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
}
