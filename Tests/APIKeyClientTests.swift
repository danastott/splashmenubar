import Darwin
import XCTest
@testable import SplashMenuBar

/// The API key's plumbing: the Keychain store through its test override
/// (a test run must never touch the real one), the Bearer header, and
/// the 401 classification on the wire — including the direct loopback
/// connection actually forwarding the header.
final class APIKeyClientTests: XCTestCase {

    override func setUp() {
        super.setUp()
        // Active but empty: every load/save in this class stays in
        // memory unless a test sets the override itself.
        APIKeyStore.override = .some(nil)
    }

    override func tearDown() {
        APIKeyStore.override = nil
        super.tearDown()
    }

    // MARK: - The store

    func testKeyStoreOverrideRoundTrip() {
        XCTAssertNil(APIKeyStore.load())
        XCTAssertTrue(APIKeyStore.save("  k1  "))
        XCTAssertEqual(APIKeyStore.load(), "k1", "the key is stored trimmed")
        XCTAssertTrue(APIKeyStore.save("k2"))
        XCTAssertEqual(APIKeyStore.load(), "k2", "a re-save replaces")
        XCTAssertTrue(APIKeyStore.save(nil))
        XCTAssertNil(APIKeyStore.load())
        XCTAssertTrue(APIKeyStore.save("   "))
        XCTAssertNil(APIKeyStore.load(), "a blank key stores nothing")
    }

    // MARK: - The header

    func testAttachAuthSetsTheBearerHeaderOnlyWhenAKeyIsSet() {
        var r = URLRequest(url: URL(string: "http://127.0.0.1:8000/status")!)
        StatusClient.attachAuth(&r, apiKey: nil)
        XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
        StatusClient.attachAuth(&r, apiKey: "")
        XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"))
        StatusClient.attachAuth(&r, apiKey: "secret")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }

    // MARK: - On the wire

    /// A splash /status document for the key-checking server's 200.
    private func splashStatusJSON(port: Int) -> String {
        #"{"ready": true, "instance": {"pid": 4242, "model": "m", "port": \#(port)}}"#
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
        guard bound == 0 else { return 18198 }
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

    /// A server that always answers 401 with splash's error shape: the
    /// key gate met without a key.
    private func startAlways401Server(port: Int) throws -> Process {
        let script = """
        import http.server, json, sys
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                payload = json.dumps({"error": {"message": "missing key"}}).encode()
                self.send_response(401)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(payload)))
                self.end_headers()
                self.wfile.write(payload)
            def log_message(self, *args): pass
        http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-c", script, String(port)]
        try p.run()
        return p
    }

    /// A server that answers splash's /status only to
    /// "Authorization: Bearer secret123" — the probe's key has to reach
    /// it through the direct loopback connection, which writes the
    /// request's headers itself.
    private func startKeyCheckingServer(port: Int, statusFile: URL) throws -> Process {
        let script = """
        import http.server, json, os, sys
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                if self.headers.get("Authorization", "") != "Bearer secret123":
                    payload = json.dumps({"error": {"message": "bad key"}}).encode()
                    self.send_response(401)
                    self.send_header("Content-Type", "application/json")
                    self.send_header("Content-Length", str(len(payload)))
                    self.end_headers()
                    self.wfile.write(payload)
                    return
                with open(os.environ["STATUSFILE"], "rb") as f:
                    data = f.read()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(data)))
                self.end_headers()
                self.wfile.write(data)
            def log_message(self, *args): pass
        http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
        """
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        p.arguments = ["-c", script, String(port)]
        var env = ProcessInfo.processInfo.environment
        env["STATUSFILE"] = statusFile.path
        p.environment = env
        try p.run()
        return p
    }

    func testProbeClassifiesA401AsAuthRequired() async throws {
        let port = freePort()
        let server = try startAlways401Server(port: port)
        defer { server.terminate() }
        guard waitUntilPortOpens(port) else { return XCTFail("test server did not start") }
        switch await StatusClient.probe(port: port, timeout: 3) {
        case .authRequired: break
        default: XCTFail("expected .authRequired for a 401")
        }
        let doc = await StatusClient.fetch(port: port, timeout: 3)
        XCTAssertNil(doc, "a 401 carries no document")
    }

    func testProbeSendsTheBearerTokenTheServerWants() async throws {
        let port = freePort()
        let statusFile = FileManager.default.temporaryDirectory
            .appendingPathComponent("apikey-test-\(UUID().uuidString).json")
        try splashStatusJSON(port: port).write(to: statusFile, atomically: true,
                                               encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: statusFile) }
        let server = try startKeyCheckingServer(port: port, statusFile: statusFile)
        defer { server.terminate() }
        guard waitUntilPortOpens(port) else { return XCTFail("test server did not start") }

        // The right key: a splash server, document and all.
        switch await StatusClient.probe(port: port, timeout: 3, apiKey: "secret123") {
        case .splash(let doc):
            XCTAssertEqual(doc.instance?.port, port)
            XCTAssertEqual(doc.instance?.pid, 4242)
        default:
            XCTFail("expected .splash with the right key")
        }
        // No key, an empty one, or the wrong one: the key gate answers.
        for key: String? in [nil, "", "wrong"] {
            switch await StatusClient.probe(port: port, timeout: 3, apiKey: key) {
            case .authRequired: break
            default: XCTFail("expected .authRequired for key \(key ?? "nil")")
            }
        }
    }
}