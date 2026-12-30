import Foundation

/// Subset of the `GET /status` JSON (schema_version 9) used by the UI.
/// Older schemas decode too: every field is optional.
struct StatusDoc: Decodable {
    let ready: Bool?
    let thermal_state: String?
    let maximum_context_tokens: Int?
    let memory_pressure: String?
    let requests: Requests?
    let metrics: Metrics?
    let cache: Cache?
    let scheduler: Scheduler?
    let instance: Instance?
    let transport: Transport?
    let memory_current_bytes: Int?
    let memory_actual: MemoryActual?
    let metal: Metal?
    let weights: Weights?
    let active_requests: [ActiveRequest]?
    let admission: Admission?
    let kv: KV?
    let disk: Disk?
    let loop: Loop?
    let ane_ffn: ANEFFN?
    let input_modalities: [String]?
    /// The server's static memory layout (device RAM, model weights),
    /// reported by newer splash builds.
    let memory_plan: MemoryPlan?
    /// The engine's dynamic memory budget and whether it may grow, from
    /// newer splash builds.
    let memory_governor: MemoryGovernor?
    /// The server's working set in RAM and its eviction counters, from
    /// newer splash builds.
    let state: State?
    /// Energy (GPU share) management, splash 1.8.1+: the share the engine
    /// keeps the GPU at work and how long it has paused to pay what its
    /// commands owed. Absent on older servers — and on 1.8.1 servers whose
    /// engine hasn't reported it yet.
    let gpu_share: GpuShare?
    /// Strict-thinking enforcement, splash 1.8.1+: the mode in effect and
    /// what it has held to since the server started.
    let strict_thinking: StrictThinking?

    /// The `--gpu-share` / `POST /v1/gpu-share` share (splash 1.8.1+).
    struct GpuShare: Decodable {
        /// The share of the time the engine keeps the GPU at work, 50–100.
        let percent: Int?
        /// Milliseconds paused since engine start to pay what its commands
        /// owed. A whole or fractional number, as splash reports it.
        let paused_ms: Double?
    }

    /// The `--strict-thinking` mode and its counters (splash 1.8.1+).
    struct StrictThinking: Decodable {
        /// The mode in effect: off, auto or on.
        let mode: String?
        /// Requests the mode ran under since the server started, however
        /// each ended.
        let requests: Int?
        /// Of every request, those the output limit ended inside their
        /// thinking.
        let thinking_open_at_length: Int?
    }

    /// `memory_actual` since schema 6; older builds report a top-level
    /// `memory_current_bytes` instead.
    struct MemoryActual: Decodable {
        let allocated_bytes: Int?
        let current_bytes: Int?
        let peak_bytes: Int?
    }

    struct Metal: Decodable {
        let healthy: Bool?
        let failure_reason: String?
    }

    struct ActiveRequest: Decodable {
        let id: Int?
        let phase: String?
        let prompt_tokens: Int?
        let prompt_processed: Int?
        let generated_tokens: Int?
        let max_new_tokens: Int?
        let age_ms: Double?
    }

    struct Requests: Decodable {
        let submitted: Int?
        let completed: Int?
        let cancelled: Int?
        let failed: Int?
    }

    struct Metrics: Decodable {
        let ttft_ms: Percentiles?
        /// Inter-token latency in ms, across all generated tokens.
        let itl_ms: Percentiles?
        /// Decode gap in ms (splash 1.7.0+): pauses between output tokens
        /// the engine caused (a KV read back from the SSD, a reschedule),
        /// as distinct from the model's own step time (ITL).
        let decode_gap_ms: Percentiles?
        let prefill_tokens_per_second: Double?
        let decode_tokens_per_second: Double?
        let decode_output_tokens: Int?
        /// Wall time of decode commands since the engine started (ms;
        /// splash 1.9.2+). Paired with `decode_output_tokens` it is the
        /// denominator of the live decode rate derived once
        /// `current_decode_batch` is gone.
        let decode_wall_ms: Double?
        /// Prompt tokens prefilled since the engine started (splash 1.9.2+).
        /// Paired with `prefill_wall_ms` it is the numerator of the live
        /// prefill rate derived once `current_prefill_batch` is gone.
        let prefill_input_tokens: Int?
        /// Wall time of prefill commands since the engine started (ms;
        /// splash 1.9.2+).
        let prefill_wall_ms: Double?
        /// Speculative decoding, since the server started: tokens the draft
        /// model proposed, of how many the main model accepted.
        let drafted_tokens: Int?
        let accepted_draft_tokens: Int?
        let draft_acceptance_rate: Double?
        let current_decode_batch: Batch?
        let current_prefill_batch: Batch?
        /// Engine-side failure counters; non-zero means requests have been
        /// dropped or Metal calls have failed since the server started.
        let metal_failures: Int?
        let capacity_failures: Int?

        struct Percentiles: Decodable {
            let p50: Double?
            let p95: Double?
        }

        struct Batch: Decodable {
            let valid: Bool?
            let tokens_per_second: Double?
            let input_tokens: Int?
            let output_tokens: Int?
        }
    }

    struct Cache: Decodable {
        let hit_rate: Double?
        /// Hit rate in tokens, since startup (splash 1.7.4+): the share of
        /// prompt tokens served from the cache.
        let token_hit_rate: Double?
        let reused_tokens: Int?
        /// Prompt tokens served from the KV cache instead of re-prefilled,
        /// since the server started.
        let kv_hit_tokens: Int?
        let deduplicated_kv_tokens: Int?
    }

    struct Scheduler: Decodable {
        let prefilling: Int?
        let decoding: Int?
        let queued: Int?
        /// Queued requests blocked on memory/attention budget.
        let waiting_resources: Int?
    }

    struct Instance: Decodable {
        let pid: Int?
        let started_at: Double?
        let model: String?
        let port: Int?
    }

    struct Transport: Decodable {
        let ready: Bool?
        let stopped: Bool?
        /// True while the `serve-native` engine is restarting after a crash;
        /// requests can't be served during that window.
        let recovering: Bool?
        /// Engine restarts since the server started.
        let restarts: Int?
        /// Trace of the most recent engine crash, if any.
        let last_crash_trace: String?
        /// How old the server's own status snapshot is (ms; ~0 while its
        /// event loop is responsive).
        let status_age_ms: Double?
    }

    struct Weights: Decodable {
        let released: Bool?
        let restoring: Bool?
        /// Idle seconds after which splash releases the weights and the
        /// prefix cache from memory.
        let idle_release_seconds: Double?
        let restores: Int?
        let restore_failures: Int?
    }

    /// Queue admission: how long the oldest waiting request has waited.
    struct Admission: Decodable {
        let oldest_wait_ms: Double?
    }

    /// KV (key/value) cache held in server memory for prompt context.
    struct KV: Decodable {
        let allocated_bytes: Int?
        /// The KV window broken down by page kind (newer splash builds).
        let window: Window?

        struct Window: Decodable {
            let slim_pages: Int?
            let full_pages: Int?
            let trimmed_pages: Int?
            /// Bytes of the window the engine can reclaim without evicting
            /// live context.
            let reclaimable_bytes: Int?
        }
    }

    /// Persistent disk cache (Settings: --max-cache-disk / --persistent-cache).
    struct Disk: Decodable {
        let used_bytes: Int?
        let limit_bytes: Int?
        /// True while splash is pausing cache writes (budget or disk).
        let writes_gated: FlexBool?
        /// Why the SSD cache is off; absent while it is on (splash 1.7.1+).
        let off_reason: String?
        /// SSD reads since startup: spilled prompt context (splash 1.7.1+).
        let spilled_kv_read_bytes: Int?
        /// SSD reads since startup: streamed model weights (splash 1.7.1+).
        let weights_read_bytes: Int?
        /// SSD cache writes in the last hour (splash 1.7.0+).
        let written_last_hour_bytes: Int?
        /// SSD cache writes in the last day (splash 1.7.0+).
        let written_last_day_bytes: Int?
        /// How full the SSD cache budget is, 0...1 (newer splash builds).
        let saturation: Double?
        /// KV pages demoted from RAM to the SSD cache (newer splash builds).
        let kv_demotions: Int?
        /// Demotions refused because the SSD budget was full.
        let kv_demotions_refused: Int?
    }

    /// Server event-loop health, self-reported.
    struct Loop: Decodable {
        let max_tick_ms: Double?
    }

    /// How the model's FFN layers split between the Apple Neural Engine and
    /// the GPU: state is ane / split / gpu, share is the ANE's fraction.
    struct ANEFFN: Decodable {
        let state: String?
        let share: Double?
        /// ANE re-runs (newer splash builds): steps the engine redid after
        /// the ANE stopped keeping up.
        let reruns: Int?
    }

    /// Static memory layout reported by newer splash builds: the device's
    /// RAM and the model's weight size.
    struct MemoryPlan: Decodable {
        let device: Device?
        let model: Model?
        /// How many requests this Mac's memory runs at once, splash
        /// 1.9.0+: the requests that fit at each typical context and the
        /// configured concurrency limit. Older servers omit it.
        let budget: Budget?

        struct Device: Decodable {
            let physical_memory_bytes: Int?
            let device_name: String?
        }

        struct Model: Decodable {
            let memory: Memory?

            struct Memory: Decodable {
                let total_weights_bytes: Int?
            }
        }

        /// splash 1.9.0+: the memory budget's request counts. Every field
        /// is optional, as everywhere in this file: a missing or odd field
        /// must never fail the whole /status document (which would blank
        /// the flyout).
        struct Budget: Decodable {
            /// The configured concurrency limit: `--max-concurrent-requests`.
            let maximum_batch_width: Int?
            /// How many requests fit in memory at once at each typical
            /// context size, in the server's order (4K, 16K, 32K, …).
            let typical_requests: [Typical]?

            /// One typical context size and the requests it fits.
            struct Typical: Decodable {
                /// The prompt context size, in tokens.
                let context_tokens: Int?
                /// The requests the memory runs at once at that context.
                let requests: Int?
            }
        }
    }

    /// The engine's dynamic memory budget, from newer splash builds: how
    /// much it may use, the headroom it keeps, how much RAM the host has
    /// free, and whether the budget may still grow.
    struct MemoryGovernor: Decodable {
        let limit_bytes: Int?
        let headroom_bytes: Int?
        let host_available_bytes: Int?
        let growth_allowed: Bool?
    }

    /// The server's working set in RAM and how often it had to evict pages
    /// to make room (newer splash builds).
    struct State: Decodable {
        let resident_bytes: Int?
        let evictions: Int?
    }
}

/// A JSON field that may be a bool or a yes/no-style string (splash's
/// `disk.writes_gated` is a string in schema 6). Lenient: anything
/// unrecognized counts as false rather than failing the whole document.
struct FlexBool: Decodable {
    let value: Bool

    init(from decoder: Decoder) throws {
        guard let c = try? decoder.singleValueContainer() else {
            value = false
            return
        }
        if let b = try? c.decode(Bool.self) {
            value = b
        } else if let s = try? c.decode(String.self) {
            value = ["yes", "true", "on"].contains(s.lowercased())
        } else {
            value = false
        }
    }
}

enum StatusClient {
    /// What answers (if anything) on the port: a splash server (with its
    /// status), a splash server that requires an API key the app doesn't
    /// have (or has wrong), some other HTTP service, or nothing.
    enum Probe {
        case splash(StatusDoc)
        /// 401: splash's key gate answered — every route but the chat
        /// page, /health and /ready needs the key it was started with.
        case authRequired
        case other
        case nothing
    }

    /// A session that goes straight to 127.0.0.1. Every URLSession (including
    /// `URLSession.shared`) resolves the system's proxy settings before it
    /// connects, and some PAC configs route loopback through a proxy — which
    /// would break (or leak) the local poll. macOS has no per-session "no
    /// proxy" setting, so loopback requests are claimed by
    /// `DirectLoopbackProtocol`, which opens the TCP connection itself and
    /// never lets the session's proxy resolution run.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DirectLoopbackProtocol.self]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 5
        return URLSession(configuration: config)
    }()

    /// Probe `/status` on the local port and classify the answer. `apiKey`
    /// is sent as a Bearer token when the server was started with one
    /// (`--api-key` / `SPLASH_API_KEY`); a server without a key ignores it.
    static func probe(port: Int, timeout: TimeInterval = 5,
                      apiKey: String? = nil) async -> Probe {
        guard let url = URL(string: "http://127.0.0.1:\(port)/status") else { return .nothing }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        Self.attachAuth(&request, apiKey: apiKey)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .nothing }
            if http.statusCode == 401 { return .authRequired }
            guard http.statusCode == 200,
                  let doc = try? JSONDecoder().decode(StatusDoc.self, from: data),
                  isSplash(doc, port: port)
            else {
                // The port connects and answers — just not with splash's
                // status: something else is serving it.
                return .other
            }
            return .splash(doc)
        } catch {
            // Connection refused / timeout: nothing is listening.
            return .nothing
        }
    }

    /// Fetch and decode `/status` from the local server. Returns nil on a
    /// timeout, an error, or a reply that isn't splash's: another service on
    /// the port must not be mistaken for an "external" splash server, and a
    /// 401 (`.authRequired`) carries no document either.
    static func fetch(port: Int, timeout: TimeInterval = 5,
                      apiKey: String? = nil) async -> StatusDoc? {
        switch await probe(port: port, timeout: timeout, apiKey: apiKey) {
        case .splash(let doc): return doc
        default: return nil
        }
    }

    /// The Bearer header a keyed server wants, when a key is set. splash
    /// accepts `Authorization: Bearer KEY` or `x-api-key: KEY`; the
    /// direct loopback connection forwards the former (and nothing else
    /// the caller set beyond the headers it writes itself).
    static func attachAuth(_ request: inout URLRequest, apiKey: String?) {
        guard let apiKey, !apiKey.isEmpty else { return }
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
    }

    /// The outcome of a `POST /v1/memory/release` (splash 1.3.2+).
    enum ReleaseResult {
        /// 200: the server released (or is releasing) the model from memory.
        case released
        /// 409: the server is busy and declined to release.
        case busy
        /// Anything else: a connection failure, a non-2xx answer, or a
        /// server that predates the endpoint.
        case error
    }

    /// Ask the server to release the model weights from memory — and, on
    /// splash 1.7.5+, the prefix cache too (written to the SSD cache first,
    /// where it takes writes). Maps the HTTP answer: 200 → released,
    /// 409 → busy, anything else (including a connection failure) → error.
    static func releaseMemory(port: Int, timeout: TimeInterval = 5,
                              apiKey: String? = nil) async -> ReleaseResult {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/memory/release") else {
            return .error
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        Self.attachAuth(&request, apiKey: apiKey)
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .error }
            switch http.statusCode {
            case 200: return .released
            case 409: return .busy
            default:  return .error
            }
        } catch {
            return .error
        }
    }

    /// The outcome of a `POST /v1/gpu-share` (splash 1.8.1+).
    enum GpuShareResult: Equatable {
        /// 200: the engine took the new share at once.
        case applied
        /// 202: the engine takes it once its current command finishes —
        /// still accepted, just not in effect yet.
        case deferred
        /// Anything else: a connection failure, a share outside 50–100
        /// (400), a bad content type (415), an engine that isn't ready
        /// (503), a refusal (401), or a server that predates the endpoint.
        case error
    }

    /// Ask the server to change the engine's GPU share live — no restart,
    /// unlike the `--gpu-share` start flag. The body is
    /// `{"percent": P}` with P in 50–100, sent as JSON. Maps the HTTP
    /// answer: 200 → applied, 202 → deferred, anything else (including a
    /// connection failure) → error.
    static func setGpuShare(port: Int, percent: Int,
                            timeout: TimeInterval = 5,
                            apiKey: String? = nil) async -> GpuShareResult {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/gpu-share"),
              let body = try? JSONEncoder().encode(["percent": percent])
        else { return .error }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        Self.attachAuth(&request, apiKey: apiKey)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .error }
            switch http.statusCode {
            case 200: return .applied
            case 202: return .deferred
            default:  return .error
            }
        } catch {
            return .error
        }
    }

    /// splash's /status always has an `instance` block naming the server's
    /// pid and port, and a `ready` flag.
    private static func isSplash(_ doc: StatusDoc, port: Int) -> Bool {
        guard let instance = doc.instance, doc.ready != nil,
              instance.pid != nil || instance.model != nil else { return false }
        return instance.port == nil || instance.port == port
    }
}

/// Serves HTTP requests to 127.0.0.1 over a direct TCP connection, replacing
/// the session's connection machinery (and with it the system proxy
/// resolution) for those requests. Only the simple requests the app makes
/// are implemented: the request is sent with "Connection: close" (a
/// non-GET with its body) and the response is read until EOF, so no
/// chunked-transfer parsing is needed.
final class DirectLoopbackProtocol: URLProtocol {
    /// The session cancels the load (e.g. the caller's task is released);
    /// stop the background read from delivering callbacks afterwards.
    private let stateLock = NSLock()
    private var _stopped = false
    private var stopped: Bool {
        get { stateLock.withLock { _stopped } }
        set { stateLock.withLock { _stopped = newValue } }
    }
    /// The connection's fd while `run` is using it, so `stopLoading` can
    /// shut it down and unblock a read in progress.
    private var activeFD: Int32 = -1

    override class func canInit(with request: URLRequest) -> Bool {
        request.url?.host() == "127.0.0.1"
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func stopLoading() {
        // Shutting the socket down unblocks a read/send in `run`; merely
        // flipping `stopped` would leave it blocked until a timeout. Done
        // under the lock `run` takes before it closes the fd, so the number
        // can't have been reused by another socket by then.
        stateLock.withLock {
            _stopped = true
            if activeFD >= 0 { shutdown(activeFD, SHUT_RDWR) }
        }
    }

    override func startLoading() {
        guard let url = request.url, let client else { return }
        let port = url.port ?? 80
        let rawPath = url.path.isEmpty ? "/" : url.path
        let path = rawPath + (url.query.map { "?\($0)" } ?? "")
        let timeout = request.timeoutInterval > 0 ? request.timeoutInterval : 5
        // Byte-identical to the old GET line when the caller set no
        // method; a non-GET sends its body after the headers, with the
        // content type and length a server needs to read it (a POST with
        // neither is a 411/415 to anything that parses requests).
        let method = request.httpMethod ?? "GET"
        // The body reaches a URLProtocol as a stream, not `httpBody`
        // (nil here): read it back out of the stream URLSession
        // populated, or a POST goes out with no body at all.
        let body = method == "GET" ? nil : Self.requestBody(request)
        var head = "\(method) \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nConnection: close\r\nAccept: */*\r\n"
        // The app's only caller-set header beyond the ones written here:
        // the API key's Bearer token a keyed server requires.
        if let auth = request.value(forHTTPHeaderField: "Authorization") {
            head += "Authorization: \(auth)\r\n"
        }
        if let body {
            head += "Content-Type: \(request.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream")\r\n"
            head += "Content-Length: \(body.count)\r\n"
        }
        let line = head + "\r\n"
        DispatchQueue.global(qos: .userInitiated).async {
            self.run(line: line, body: body, port: port, timeout: timeout, client: client)
        }
    }

    /// A POST's body: `httpBody` when the request carries one, else the
    /// bytes of the stream URLSession hands a URLProtocol in its place
    /// (the two are never both set). Nil for a request with no body.
    private static func requestBody(_ request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let chunk = 16_384
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: chunk)
            guard read > 0 else { break }
            data.append(buffer, count: read)
        }
        return data.isEmpty ? nil : data
    }

    private func run(line: String, body: Data?, port: Int, timeout: TimeInterval,
                     client: URLProtocolClient) {
        guard (1...65535).contains(port) else { return fail(client, .badURL) }
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return fail(client, .cannotConnectToHost) }
        stateLock.withLock { activeFD = fd }
        defer {
            stateLock.withLock { activeFD = -1 }
            close(fd)
        }
        // The timeout is a deadline for the whole request/response, not
        // per read: a server trickling a byte at a time must not extend it.
        // Re-arm both socket timeouts with the remaining time before each
        // blocking call, so a stalled connection can't hang the poll past
        // `timeout` (the caller probes with its own short timeout).
        let deadline = Date().addingTimeInterval(timeout)
        func armTimeouts() -> Bool {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return false }
            var tv = timeval(tv_sec: Int(remaining),
                             tv_usec: Int32((remaining - floor(remaining)) * 1_000_000))
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            return true
        }
        guard armTimeouts() else { return fail(client, .timedOut) }
        if stopped { shutdown(fd, SHUT_RDWR); return }

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port)).bigEndian
        guard inet_pton(AF_INET, "127.0.0.1", &addr.sin_addr) == 1 else {
            return fail(client, .badURL)
        }
        let rc: Int32 = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard rc == 0 else { return fail(client, .cannotConnectToHost) }
        guard !stopped else { return }

        var bytes = Data(line.utf8)
        if let body { bytes.append(body) }
        var sent = 0
        while sent < bytes.count {
            guard armTimeouts() else { return fail(client, .timedOut) }
            let n = bytes.withUnsafeBytes { send(fd, $0.baseAddress! + sent, bytes.count - sent, 0) }
            guard n > 0 else { return fail(client, .networkConnectionLost) }
            sent += n
        }
        guard !stopped else { return }

        var data = Data()
        var buf = [UInt8](repeating: 0, count: 16_384)
        let chunk = buf.count
        while !stopped {
            guard armTimeouts() else { return fail(client, .timedOut) }
            let n = buf.withUnsafeMutableBytes {
                read(fd, $0.baseAddress, chunk)
            }
            if n == 0 { break }                       // EOF: "Connection: close"
            if n < 0 {
                let e = errno
                return fail(client, e == EAGAIN || e == EWOULDBLOCK
                            ? .timedOut : .networkConnectionLost)
            }
            data.append(contentsOf: buf[0..<n])
        }

        deliver(data, port: port, client: client)
    }

    private func deliver(_ data: Data, port: Int, client: URLProtocolClient) {
        guard !stopped else { return }
        guard let sep = data.range(of: Data("\r\n\r\n".utf8)) else {
            return fail(client, .badServerResponse)
        }
        let head = String(decoding: data.subdata(in: 0..<sep.lowerBound), as: UTF8.self)
        let body = data.subdata(in: sep.upperBound..<data.endIndex)
        let status = head.split(separator: "\r\n").first
            .flatMap { $0.split(separator: " ").dropFirst().first }
            .flatMap { Int($0) }
        guard let code = status,
              let url = URL(string: "http://127.0.0.1:\(port)"),
              let response = HTTPURLResponse(url: url, statusCode: code,
                                             httpVersion: "HTTP/1.1",
                                             headerFields: nil) else {
            return fail(client, .badServerResponse)
        }
        client.urlProtocol(self, didReceive: response,
                           cacheStoragePolicy: .allowed)
        if !body.isEmpty {
            client.urlProtocol(self, didLoad: body)
        }
        client.urlProtocolDidFinishLoading(self)
    }

    private func fail(_ client: URLProtocolClient, _ code: URLError.Code) {
        guard !stopped else { return }
        client.urlProtocol(self, didFailWithError: URLError(code))
    }
}

// MARK: - Reasoning efforts (splash 1.9.0+)

extension StatusClient {
    /// The reasoning efforts the server reports for the served model —
    /// `/v1/models`' `data[0].reasoning.efforts`, the efforts besides
    /// none (splash 1.9.0+). Auto Connect maps them into pi's
    /// `thinkingLevelMap`; [] when the port can't be reached, answers
    /// something else, or the server predates the field.
    static func reasoningEfforts(port: Int, apiKey: String? = nil) async -> [String] {
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/models") else { return [] }
        var request = URLRequest(url: url, timeoutInterval: 5)
        Self.attachAuth(&request, apiKey: apiKey)
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return []
            }
            return parseReasoningEfforts(data)
        } catch {
            return []
        }
    }

    /// The `efforts` array of a `/v1/models` reply's `data[0].reasoning`,
    /// ignoring items that aren't strings; [] when the field is missing,
    /// `data` is empty or holds no object, or the JSON doesn't parse.
    static func parseReasoningEfforts(_ data: Data) -> [String] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let first = (obj["data"] as? [[String: Any]])?.first,
              let reasoning = first["reasoning"] as? [String: Any],
              let efforts = reasoning["efforts"] as? [Any]
        else { return [] }
        return efforts.compactMap { $0 as? String }
    }
}
