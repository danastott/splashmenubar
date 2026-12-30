// The repeatable benchmark run: three fixed requests to the server's
// /v1/chat/completions, so the figures on a shared card are comparable
// between machines — whatever traffic happened to be graphed is not.
//
// The rates and times are the server's own (`timings`, the llama-server
// block every chat reply carries): two runs of the same fixed prompt on
// the same server compare directly, and loopback noise stays out of
// them. The requests are plain non-streaming JSON posts — no SSE
// parsing, and the whole run is three requests the server sees in a
// row, which is why it refuses to run beside a request in flight.

import Foundation

/// One benchmark run's figures.
struct BenchmarkResult: Equatable {
    /// Decode speed of the fixed short generation: the server's
    /// inter-token rate for it (`timings.predicted_per_second`).
    var decodeTps: Double
    /// Prefill speed of the cold (cache-miss) prompt: its tokens over
    /// the prefill (`timings.prompt_per_second`, which leaves cached
    /// tokens out).
    var prefillTps: Double
    /// Seconds from the cold prompt's arrival to its first token — the
    /// prefill, with no cached prefix to reuse.
    var coldTTFTSeconds: Double
    /// Seconds from the same prompt's arrival to its first token with
    /// the prefix cached: the repeat's `timings.prompt_ms`.
    var cachedTTFTSeconds: Double
    var date: Date
    /// The model the run measured and the splash version it ran on,
    /// stamped at construction: the card shows the figures only while
    /// the served model still matches, so a switch or restart cannot
    /// put one model's numbers under another's name.
    var model: String
    var splashVersion: String?
}

/// Why a benchmark run could not finish. The user-facing text is
/// localized by the caller (AppDelegate); the cases carry what it needs.
enum BenchmarkFailure: Error {
    /// A reply carried no usable `timings` figure: a server too old to
    /// report the server-side rates the run reads, or one that answered
    /// something else on the port.
    case serverTooOld
    /// The server refused the request (an HTTP error status), with its
    /// message when it sent one. 401 means the API key is missing or
    /// wrong.
    case refused(status: Int, message: String?)
    /// The request could not be made, or the server did not answer
    /// within the timeout.
    case unreachable
}

enum BenchmarkRunner {
    /// The decode run's fixed prompt and length: short, so the run
    /// finishes quickly, and `ignore_eos` keeps the token count (and
    /// with it the rate) stable between runs.
    static let decodePrompt = "Write a short paragraph about the sea."
    static let decodeMaxTokens = 64

    /// The prefill prompt's fixed sentence, repeated to a length long
    /// enough (~750 tokens) that the cold prefill dominates its run and
    /// short enough to finish on the slowest supported Mac in time.
    static let prefillSentence =
        "The quick brown fox jumps over the lazy dog near the riverbank while the sun sets over the quiet valley."
    static let prefillRepeats = 30
    static let prefillPrompt = Array(repeating: prefillSentence, count: prefillRepeats)
        .joined(separator: " ")
    /// The prefill runs ask for a single token: their figure is the
    /// time and rate of the prompt, not of a generation.
    static let prefillMaxTokens = 1

    /// The whole run's per-request timeout: generous, because the first
    /// request may still pay for loading the weights from disk.
    static let requestTimeout: TimeInterval = 240

    /// A session that goes straight to 127.0.0.1 (the benchmark only
    /// ever runs against the local server), bypassing the system proxy
    /// exactly like the poll's.
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DirectLoopbackProtocol.self]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()

    /// Runs the three requests in order — a short decode, a cold
    /// prefill (a fresh `cache_salt`, so the prefix cache cannot serve
    /// it), and the same prompt again with the prefix now cached — and
    /// returns their server-side figures. Throws before any figure is
    /// complete; a cancelled task stops between requests.
    static func run(port: Int, apiKey: String?, model: String,
                    splashVersion: String?,
                    timeout: TimeInterval = requestTimeout) async throws -> BenchmarkResult {
        // 1. The decode run.
        let decode = try await chat(port: port, apiKey: apiKey, timeout: timeout, body: [
            "messages": [["role": "user", "content": decodePrompt]],
            "max_tokens": decodeMaxTokens,
            "ignore_eos": true,
        ])
        guard let decodeTps = decode.predictedPerSecond, decodeTps.isFinite, decodeTps > 0,
              (decode.completionTokens ?? 0) >= 2 else {
            throw BenchmarkFailure.serverTooOld
        }

        // 2. The cold prefill: a salt no earlier run used, so the
        //    prefix cache misses and the whole prompt is prefilled.
        try Task.checkCancellation()
        let salt = UUID().uuidString
        let cold = try await chat(port: port, apiKey: apiKey, timeout: timeout, body: [
            "messages": [["role": "user", "content": prefillPrompt]],
            "max_tokens": prefillMaxTokens,
            "cache_salt": salt,
        ])
        guard let coldTTFTms = cold.promptMS, coldTTFTms.isFinite, coldTTFTms > 0,
              let prefillTps = cold.promptPerSecond, prefillTps.isFinite, prefillTps > 0
        else {
            throw BenchmarkFailure.serverTooOld
        }

        // 3. The cached repeat: the same prompt and salt, now served
        //    from the prefix cache — its time to first token is the
        //    cached-prefix TTFT.
        try Task.checkCancellation()
        let cached = try await chat(port: port, apiKey: apiKey, timeout: timeout, body: [
            "messages": [["role": "user", "content": prefillPrompt]],
            "max_tokens": prefillMaxTokens,
            "cache_salt": salt,
        ])
        guard let cachedTTFTms = cached.promptMS, cachedTTFTms.isFinite, cachedTTFTms > 0
        else {
            throw BenchmarkFailure.serverTooOld
        }

        return BenchmarkResult(
            decodeTps: decodeTps,
            prefillTps: prefillTps,
            coldTTFTSeconds: coldTTFTms / 1000,
            cachedTTFTSeconds: cachedTTFTms / 1000,
            date: Date(),
            model: model,
            splashVersion: splashVersion)
    }

    /// The figures one benchmark request's reply carries.
    struct Figures {
        /// `timings.prompt_ms` — the request's time to its first token.
        var promptMS: Double?
        /// `timings.prompt_per_second` — the prefill rate, cached
        /// tokens left out (0 on a fully cached prompt).
        var promptPerSecond: Double?
        /// `timings.predicted_per_second` — the decode rate.
        var predictedPerSecond: Double?
        /// `usage.completion_tokens`.
        var completionTokens: Int?

        /// Reads the `timings` and `usage` blocks of a chat reply; nil
        /// figures for anything missing or oddly typed.
        static func parse(_ data: Data) -> Figures? {
            guard let obj = (try? JSONSerialization.jsonObject(with: data))
                    as? [String: Any] else { return nil }
            let timings = obj["timings"] as? [String: Any]
            let usage = obj["usage"] as? [String: Any]
            return Figures(
                promptMS: timings?["prompt_ms"] as? Double,
                promptPerSecond: timings?["prompt_per_second"] as? Double,
                predictedPerSecond: timings?["predicted_per_second"] as? Double,
                completionTokens: usage?["completion_tokens"] as? Int)
        }
    }

    /// One chat-completions request: POSTs the body, and returns the
    /// reply's figures — or throws the failure that maps to its answer.
    private static func chat(port: Int, apiKey: String?, timeout: TimeInterval,
                             body: [String: Any]) async throws -> Figures {
        try Task.checkCancellation()
        guard let url = URL(string: "http://127.0.0.1:\(port)/v1/chat/completions"),
              let payload = try? JSONSerialization.data(withJSONObject: body) else {
            throw BenchmarkFailure.unreachable
        }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "POST"
        StatusClient.attachAuth(&request, apiKey: apiKey)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = payload
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw BenchmarkFailure.unreachable
        }
        guard let http = response as? HTTPURLResponse else {
            throw BenchmarkFailure.unreachable
        }
        guard http.statusCode == 200 else {
            throw BenchmarkFailure.refused(status: http.statusCode,
                                           message: Self.errorMessage(in: data))
        }
        guard let figures = Figures.parse(data),
              figures.promptMS != nil || figures.predictedPerSecond != nil else {
            // A reply without a timings block: the server predates it
            // (or the port holds something else).
            throw BenchmarkFailure.serverTooOld
        }
        return figures
    }

    /// The message of an error reply, when it carries one in the shape
    /// splash's API errors use: `{"error": {"message": "…"}}`.
    static func errorMessage(in data: Data) -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any],
              let error = obj["error"] as? [String: Any],
              let message = error["message"] as? String else { return nil }
        return message
    }
}