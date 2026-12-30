import Foundation
import SwiftUI

/// A coding harness that can be pointed at the local splash server.
struct AIHarness: Identifiable, Hashable {
    let id: String
    let name: String
    let binary: String
}

enum AIHarnesses {
    /// Every supported harness, display order.
    static let all: [AIHarness] = [
        .init(id: "claude", name: "Claude Code", binary: "claude"),
        .init(id: "codex", name: "Codex", binary: "codex"),
        .init(id: "pi", name: "pi", binary: "pi"),
        .init(id: "omp", name: "omp", binary: "omp"),
        .init(id: "hermes", name: "Hermes", binary: "hermes"),
        .init(id: "opencode", name: "OpenCode", binary: "opencode"),
        .init(id: "copilot", name: "Copilot CLI", binary: "copilot"),
        .init(id: "droid", name: "Droid", binary: "droid"),
        .init(id: "grok", name: "Grok Build", binary: "grok"),
        .init(id: "kilo", name: "Kilo", binary: "kilo"),
        .init(id: "kimi", name: "Kimi Code", binary: "kimi"),
        .init(id: "mastracode", name: "Mastra Code", binary: "mastracode"),
        .init(id: "qwen", name: "Qwen Code", binary: "qwen"),
    ]

    /// The installed ones (binary found on the app's child PATH), in `all`
    /// order.
    static func installed() -> [AIHarness] {
        all.filter { SplashInstaller.locate($0.binary) != nil }
    }
}

/// Where a harness's configuration currently points.
enum HarnessStatus: Equatable {
    case notInstalled
    case notConfigured
    case connected
    /// Points at another URL (the URL, as the config spells it).
    case elsewhere(String)
    /// The config file is present but unparseable; the reason, short.
    case unreadable(String)
}

/// What an Auto Connect writes: the app's configured splash server.
struct HarnessConnection: Equatable {
    let port: Int
    /// Served model name, non-empty.
    let model: String
    /// Context tokens, > 0.
    let context: Int
    /// Input modalities; contains "text".
    let modalities: [String]
    /// The reasoning efforts `/v1/models` reports for the served model
    /// (splash 1.9.0+: `data[0].reasoning.efforts`), the ones besides
    /// none; empty when the server doesn't report them or can't be
    /// reached. Auto Connect fills it at connect time; pi is the only
    /// harness that reads it, mapping each effort into its
    /// `thinkingLevelMap`.
    var reasoningEfforts: [String] = []
    /// The running splash's version as the app resolved it (the last
    /// `/status` said), nil when unknown. Gates config the harness should
    /// only get when the server can actually understand it.
    var serverVersion: String? = nil
    /// The server's API key (Settings › Server, from the Keychain), nil
    /// when it has none. Auto Connect writes it into the harness's own
    /// configuration in place of the "local" placeholder a keyless
    /// server takes; a harness that ignores it sends it along anyway.
    var apiKey: String? = nil

    var baseUrl: String { "http://127.0.0.1:\(port)" }
    var endpoint: String { baseUrl + "/v1" }
    /// The name splash's own launcher gives the server: "splash" on the
    /// default port, "splash-<port>" on another, so one client can hold a
    /// provider per server.
    var providerName: String { port == 8000 ? "splash" : "splash-\(port)" }
    /// Whether Codex should be told to compact remotely: mirrors splash
    /// 1.9.2's own launcher `CODEX_COMPACTION_CONTEXT` gate — a
    /// 200,000-token-or-more context on a server that is 1.9.2 or later.
    /// A session compacted that way can only be resumed on Splash 1.9.2
    /// or later, and older servers don't understand the compaction
    /// request, so the capability is never written for them.
    var codexRemoteCompaction: Bool {
        context >= 200_000 && SplashVersion.isAtLeast(serverVersion, "1.9.2")
    }
}

/// Reads and writes the persistent configuration of one installed harness,
/// mirroring what splash 1.6.x's own client launchers write — persistently.
enum HarnessConnector {

    static func status(_ h: AIHarness, connection: HarnessConnection,
                       home: URL? = nil) -> HarnessStatus {
        switch h.id {
        case "claude": return claudeStatus(connection, home: home)
        case "codex": return codexStatus(connection, home: home)
        case "pi": return piStatus(connection, home: home)
        case "omp": return ompStatus(connection, home: home)
        case "hermes": return hermesStatus(connection, home: home)
        case "opencode": return opencodeStatus(connection, home: home)
        case "copilot": return copilotStatus(connection, home: home)
        case "droid": return droidStatus(connection, home: home)
        case "grok": return grokStatus(connection, home: home)
        case "kilo": return kiloStatus(connection, home: home)
        case "kimi": return kimiStatus(connection, home: home)
        case "mastracode": return mastracodeStatus(connection, home: home)
        case "qwen": return qwenStatus(connection, home: home)
        default: return .notConfigured
        }
    }

    @discardableResult
    static func connect(_ h: AIHarness, connection: HarnessConnection,
                        home: URL? = nil) throws -> String {
        switch h.id {
        case "claude": return try claudeConnect(connection, home: home)
        case "codex": return try codexConnect(connection, home: home)
        case "pi": return try piConnect(connection, home: home)
        case "omp": return try ompConnect(connection, home: home)
        case "hermes": return try hermesConnect(h, connection: connection, home: home)
        case "opencode": return try opencodeConnect(connection, home: home)
        case "copilot": return try copilotConnect(connection, home: home)
        case "droid": return try droidConnect(connection, home: home)
        case "grok": return try grokConnect(connection, home: home)
        case "kilo": return try kiloConnect(connection, home: home)
        case "kimi": return try kimiConnect(connection, home: home)
        case "mastracode": return try mastracodeConnect(connection, home: home)
        case "qwen": return try qwenConnect(connection, home: home)
        default: throw NSError(domain: "HarnessConnector", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Unknown harness \(h.id)"])
        }
    }

    // MARK: - Shared helpers

    private static func homeDir(_ home: URL?) -> URL {
        home ?? URL(fileURLWithPath: NSHomeDirectory())
    }

    /// Strips `//` and `/* */` comments outside string literals, so JSONC
    /// (pi's and OpenCode's config files may carry them) parses as JSON.
    static func stripJSONComments(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        var inString = false
        var escaped = false
        var i = text.startIndex
        while i < text.endIndex {
            let c = text[i]
            if inString {
                out.append(c)
                if escaped { escaped = false }
                else if c == "\\" { escaped = true }
                else if c == "\"" { inString = false }
                i = text.index(after: i)
            } else if c == "\"" {
                inString = true
                out.append(c)
                i = text.index(after: i)
            } else if c == "/" ,
                      i < text.index(before: text.endIndex),
                      text[text.index(after: i)] == "/" {
                // Line comment: drop to the newline.
                while i < text.endIndex, text[i] != "\n" { i = text.index(after: i) }
            } else if c == "/" ,
                      i < text.index(before: text.endIndex),
                      text[text.index(after: i)] == "*" {
                i = text.index(after: text.index(after: i))
                while i < text.endIndex {
                    if text[i] == "*" ,
                       i < text.index(before: text.endIndex),
                       text[text.index(after: i)] == "/" {
                        i = text.index(after: text.index(after: i))
                        break
                    }
                    i = text.index(after: i)
                }
            } else {
                out.append(c)
                i = text.index(after: i)
            }
        }
        return out
    }

    /// Parses a JSON object; `jsonc` tolerates comments (first strict, then
    /// with them stripped).
    private static func jsonObject(_ text: String, jsonc: Bool,
                                   invalid: String) throws -> [String: Any] {
        func parse(_ s: String) -> [String: Any]? {
            guard let data = s.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data),
                  let d = obj as? [String: Any] else { return nil }
            return d
        }
        if let d = parse(text) { return d }
        guard jsonc, let d = parse(stripJSONComments(text)) else {
            throw NSError(domain: "HarnessConnector", code: 2,
                userInfo: [NSLocalizedDescriptionKey: invalid])
        }
        return d
    }

    /// Reads a config file's text. nil when the file is absent; throws
    /// when it exists but cannot be read (non-UTF-8 bytes, permissions,
    /// …) — a config that can't be read must never be mistaken for an
    /// empty one and overwritten, as these files commonly hold other
    /// providers' API keys.
    private static func readConfigText(_ url: URL) throws -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            return try String(contentsOf: url, encoding: .utf8)
        } catch {
            throw NSError(domain: "HarnessConnector", code: 7,
                userInfo: [NSLocalizedDescriptionKey:
                    "Couldn't read \(url.path): \(error.localizedDescription)"])
        }
    }

    /// A typed sub-field of a parsed config object: nil when the key is
    /// absent (the caller starts fresh, as it does for an empty file);
    /// throws when the key is present but not of the expected shape — a
    /// schema change or hand-edit must not degrade to "absent", or the
    /// connect would write its own entry over the user's data.
    private static func typedField<T>(_ obj: [String: Any], _ key: String, _ type: T.Type,
                                      invalid: String) throws -> T? {
        guard let value = obj[key] else { return nil }
        guard let typed = value as? T else {
            throw NSError(domain: "HarnessConnector", code: 8,
                userInfo: [NSLocalizedDescriptionKey:
                    "\(invalid): \"\(key)\" has the wrong shape"])
        }
        return typed
    }

    /// Writes `text` to `path` atomically (temp file + rename), creating
    /// the parent directory when missing and preserving the existing
    /// file's permissions — a 0600 harness config that still holds secrets
    /// must not come back world-readable after a rewrite.
    ///
    /// A dotfile manager (stow, yadm, git-bare) often symlinks a harness
    /// config into place; an atomic write to a symlink path REPLACES the
    /// link with a regular file, leaving the managed target stale. Resolve
    /// the whole link chain and write through to its final target instead,
    /// keeping the links (and the manager's ownership of the file) intact.
    private static func writeAtomic(_ path: URL, _ text: String) throws {
        let fm = FileManager.default
        var writePath = path
        // The hop limit keeps a link cycle from looping forever.
        var hops = 0
        while hops < 32,
              let dest = try? fm.destinationOfSymbolicLink(atPath: writePath.path) {
            // A link's destination may be relative to the link's directory.
            writePath = dest.hasPrefix("/")
                ? URL(fileURLWithPath: dest)
                : writePath.deletingLastPathComponent().appendingPathComponent(dest)
            hops += 1
        }
        try fm.createDirectory(
            at: writePath.deletingLastPathComponent(), withIntermediateDirectories: true)
        let oldPerms = (try? fm.attributesOfItem(atPath: writePath.path))?[.posixPermissions]
            as? NSNumber
        let data = Data(text.utf8)
        try data.write(to: writePath, options: [.atomic])
        if let oldPerms {
            try fm.setAttributes([.posixPermissions: oldPerms], ofItemAtPath: writePath.path)
        } else {
            // A config Auto Connect creates may carry the server's API
            // key: owner-only from the first write, not the umask's
            // default. An existing file keeps its permissions.
            try? fm.setAttributes([.posixPermissions: 0o600],
                                  ofItemAtPath: writePath.path)
        }
    }

    private static func prettyJSON(_ obj: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: obj,
            options: [.prettyPrinted, .sortedKeys])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// Double-quotes a TOML string value.
    private static func tomlString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\")
                  .replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    /// A YAML scalar: plain where safe, else double-quoted.
    private static func yamlScalar(_ s: String) -> String {
        let safe = s.range(of: #"[A-Za-z0-9._/-]+"#, options: .regularExpression)
        if let safe, safe == s.startIndex..<s.endIndex, !s.isEmpty {
            // Don't leave a bare scalar that YAML would read as another type.
            if s == "true" || s == "false" || s == "null" || s == "yes" || s == "no"
                || Int(s) != nil || Double(s) != nil {
                return tomlString(s)
            }
            return s
        }
        return tomlString(s)
    }

    /// The exact line range of a `[table]` block: header to the next
    /// column-0 `[` line or EOF. Blank lines are legal inside a table, so
    /// they belong to the block; trailing blank lines are backed off so a
    /// replace leaves the separator. Or nil when the table is absent.
    private static func tomlTableRange(_ table: String,
                                       in lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(where: { $0 == table }) else {
            return nil
        }
        return tomlTableRange(from: start, in: lines)
    }

    /// The block of the table whose header is `lines[start]`; see
    /// `tomlTableRange(_:in:)`.
    private static func tomlTableRange(from start: Int,
                                       in lines: [String]) -> Range<Int> {
        var i = start + 1
        while i < lines.count, !lines[i].hasPrefix("[") {
            i += 1
        }
        var end = i
        while end > start + 1, lines[end - 1].isEmpty { end -= 1 }
        return start..<end
    }

    /// Consumes the quoted key at the start of `s` — basic `"…"` (`\\` and
    /// `\"` escapes) or literal `'…'` (YAML's `''` is one quote) — and
    /// returns it decoded; nil, leaving `s`, when it isn't terminated.
    private static func scanQuotedKey(_ s: inout Substring) -> String? {
        guard let quote = s.first, quote == "\"" || quote == "'" else { return nil }
        var rest = s.dropFirst()
        var key = ""
        while let ch = rest.first {
            rest = rest.dropFirst()
            if ch == quote {
                if quote == "'", rest.first == "'" {
                    key.append(ch)
                    rest = rest.dropFirst()
                    continue
                }
                s = rest
                return key
            }
            if quote == "\"", ch == "\\", let esc = rest.first, esc == "\\" || esc == "\"" {
                key.append(esc)
                rest = rest.dropFirst()
            } else {
                key.append(ch)
            }
        }
        return nil
    }

    /// The decoded key path of a `[a.b.c]` table header line (nil for any
    /// other line, array-of-tables included): each key bare or quoted
    /// (see `scanQuotedKey`), with whitespace allowed around the dots and
    /// brackets and a trailing comment after the closing bracket.
    private static func tomlHeaderKeys(_ line: String) -> [String]? {
        guard line.hasPrefix("["), !line.hasPrefix("[[") else { return nil }
        var s = line.dropFirst()
        func skipSpace() { s = s.drop { $0 == " " || $0 == "\t" } }
        var keys: [String] = []
        while true {
            skipSpace()
            guard let first = s.first else { return nil }
            let key: String
            if first == "\"" || first == "'" {
                guard let quoted = scanQuotedKey(&s) else { return nil }
                key = quoted
            } else {
                let bare = s.prefix {
                    $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-")
                }
                if bare.isEmpty { return nil }
                key = String(bare)
                s = s.dropFirst(bare.count)
            }
            keys.append(key)
            skipSpace()
            if s.first == "." { s = s.dropFirst(); continue }
            guard s.first == "]" else { return nil }
            let rest = s.dropFirst().drop { $0 == " " || $0 == "\t" }
            return rest.isEmpty || rest.hasPrefix("#") ? keys : nil
        }
    }

    /// A TOML key: bare when its characters allow it, else a quoted basic
    /// string (served model ids carry slashes and colons).
    private static func tomlKey(_ s: String) -> String {
        let bare = s.range(of: #"[A-Za-z0-9_-]+"#, options: .regularExpression)
        guard let bare, bare == s.startIndex..<s.endIndex else {
            return tomlString(s)
        }
        return s
    }

    /// Strips an optional `#` comment, leading whitespace, and surrounding
    /// double quotes from a TOML/YAML scalar.
    private static func stripScalarValue(_ raw: Substring) -> String {
        var v = raw
        if let hash = v.firstIndex(of: "#") { v = v[..<hash] }
        v = v.drop(while: { $0 == " " || $0 == "\t" })
        if let quote = v.first, quote == "\"" || quote == "'",
           let close = v.lastIndex(of: quote), close > v.startIndex {
            return String(v[v.index(after: v.startIndex)..<close])
        }
        return String(v).trimmingCharacters(in: .whitespaces)
    }

    /// The scalar value of `key` in a table block's lines: surrounding
    /// quotes and a trailing comment stripped; nil when the key is absent.
    /// Managed values never carry `#`, so comment stripping is plain.
    private static func tomlValue(_ key: String, in block: [String]) -> String? {
        guard let line = block.first(where: {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix(key + "=") || t.hasPrefix(key + " =")
        }), let eq = line.firstIndex(of: "=") else { return nil }
        return stripScalarValue(line[line.index(after: eq)...])
    }

    /// The value of `key` in a 2-space-indented mapping block of `lines`
    /// starting after `blockStart`; nil when the key is absent. Surrounding
    /// quotes and a trailing comment are stripped.
    private static func yamlValue(_ key: String, indent: Int, in lines: [String],
                                  after blockStart: Int) -> String? {
        let prefix = String(repeating: " ", count: indent) + key + ":"
        let start = blockStart >= 0 ? blockStart + 1 : 0
        guard let idx = lines[start...].firstIndex(where: {
            $0.hasPrefix(prefix) || $0.hasPrefix(prefix + " ")
        }) else { return nil }
        return stripScalarValue(lines[idx].dropFirst(prefix.count))
    }

    /// A parsed config file: `object` nil when the file is absent, `map`
    /// the sub-map the caller is merging (empty when unset).
    private struct ParsedConfig {
        let object: [String: Any]?
        let map: [String: Any]
    }

    // MARK: - claude

    private static func claudeSettingsURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".claude/settings.json")
    }

    private static func claudeEnv(_ home: URL?) -> Result<ParsedConfig, Error> {
        let url = claudeSettingsURL(home)
        do {
            guard let text = try readConfigText(url) else {
                return .success(ParsedConfig(object: nil, map: [:]))
            }
            let obj = try jsonObject(text, jsonc: false,
                invalid: "Invalid Claude settings.json: \(url.path)")
            return .success(ParsedConfig(
                object: obj,
                map: try typedField(obj, "env", [String: Any].self,
                    invalid: "Invalid Claude settings.json: \(url.path)") ?? [:]))
        } catch { return .failure(error) }
    }

    private static func claudeStatus(_ c: HarnessConnection,
                                     home: URL?) -> HarnessStatus {
        let envResult = claudeEnv(home)
        guard case .success(let parsed) = envResult else {
            return .unreadable("settings.json is not valid JSON")
        }
        guard let url = parsed.map["ANTHROPIC_BASE_URL"] as? String, !url.isEmpty
        else { return .notConfigured }
        return url == c.baseUrl ? .connected : .elsewhere(url)
    }

    private static func claudeConnect(_ c: HarnessConnection,
                                      home: URL?) throws -> String {
        switch claudeEnv(home) {
        case .failure(let error):
            throw error
        case .success(let parsed):
            var settings = parsed.object ?? [:]
            var e = parsed.map
            e["ANTHROPIC_BASE_URL"] = c.baseUrl
            // The server's key when it has one — Claude Code sends the
            // auth token as a Bearer credential — the "local"
            // placeholder a keyless server takes.
            e["ANTHROPIC_AUTH_TOKEN"] = c.apiKey ?? "local"
            for key in ["ANTHROPIC_MODEL", "ANTHROPIC_DEFAULT_OPUS_MODEL",
                        "ANTHROPIC_DEFAULT_SONNET_MODEL",
                        "ANTHROPIC_DEFAULT_HAIKU_MODEL",
                        "ANTHROPIC_SMALL_FAST_MODEL"] {
                e[key] = c.model
            }
            e["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = String(c.context)
            e["CLAUDE_CODE_AUTO_COMPACT_WINDOW"] = String(c.context)
            for key in ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX",
                        "CLAUDE_CODE_USE_FOUNDRY"] {
                e[key] = "0"
            }
            // A stored API key would steer Claude Code back to the cloud.
            e.removeValue(forKey: "ANTHROPIC_API_KEY")
            settings["env"] = e
            try writeAtomic(claudeSettingsURL(home), prettyJSON(settings))
            return "settings.json env → \(c.baseUrl)"
        }
    }

    // MARK: - codex

    private static func codexConfigURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".codex/config.toml")
    }

    /// Splits `lines` into the top-level region (before the first column-0
    /// `[table]` header) and the rest.
    private static func codexTopLevelEnd(_ lines: [String]) -> Int {
        lines.firstIndex { $0.hasPrefix("[") } ?? lines.count
    }

    /// The line range of `[table]`'s block: header to the next column-0
    /// `[` line or EOF. Blank lines are legal inside a table, so they belong
    /// to the block; trailing blank lines are backed off so a replace leaves
    /// the separator. Or nil when absent.
    private static func codexTableRange(_ table: String,
                                        in lines: [String]) -> Range<Int>? {
        guard let start = lines.firstIndex(where: {
            codexProviderName(header: $0) == table
        }) else { return nil }
        return tomlTableRange(from: start, in: lines)
    }

    /// The provider named by a `[model_providers.<name>]` header line,
    /// however the name is quoted; nil for any other line.
    private static func codexProviderName(header line: String) -> String? {
        guard let keys = tomlHeaderKeys(line), keys.count == 2,
              keys[0] == "model_providers" else { return nil }
        return keys[1]
    }

    private static func codexStatus(_ c: HarnessConnection,
                                    home: URL?) -> HarnessStatus {
        let url = codexConfigURL(home)
        let text: String?
        do { text = try readConfigText(url) }
        catch { return .unreadable("config.toml could not be read") }
        guard let text else { return .notConfigured }
        let lines = text.components(separatedBy: "\n")
        let topEnd = codexTopLevelEnd(lines)
        func topLevelValue(_ key: String) -> String? {
            guard let idx = lines[..<topEnd].firstIndex(
                where: { $0.hasPrefix(key + " ") || $0.hasPrefix(key + "=") }),
                let eq = lines[idx].firstIndex(of: "=") else { return nil }
            return stripScalarValue(lines[idx][lines[idx].index(after: eq)...])
        }
        // Follow the pointer: the harness points where model_provider
        // points, whichever splash* table that names.
        guard let selected = topLevelValue("model_provider"),
              selected.hasPrefix("splash"),
              let range = codexTableRange(selected, in: lines)
        else { return .notConfigured }
        guard let base = tomlValue("base_url", in: Array(lines[range])) else {
            return .notConfigured
        }
        return base == c.endpoint ? .connected : .elsewhere(base)
    }

    private static func codexConnect(_ c: HarnessConnection,
                                     home: URL?) throws -> String {
        let url = codexConfigURL(home)
        // A config that can't be read must not be treated as empty: the
        // rewrite below would overwrite whatever it holds.
        let text = try readConfigText(url) ?? ""
        var lines = text.components(separatedBy: "\n")
        if lines.isEmpty { lines = [""] }
        // Drop the single trailing empty line of a newline-terminated file
        // while we rebuild; we re-append the final newline at the end.
        if lines.last == "" { lines.removeLast() }

        let table = "[model_providers.\(c.providerName)]"
        let scalars: [(String, String)] = [
            ("model", tomlString(c.model)),
            ("model_provider", tomlString(c.providerName)),
            ("web_search", tomlString("disabled")),
            ("model_context_window", String(c.context)),
            ("model_auto_compact_token_limit", String(c.context * 9 / 10)),
        ]
        let topEnd = codexTopLevelEnd(lines)
        var inserts: [String] = []
        for (key, value) in scalars {
            if let idx = lines[..<topEnd].firstIndex(where: {
                $0.hasPrefix(key + " ") || $0.hasPrefix(key + "=")
            }) {
                lines[idx] = "\(key) = \(value)"
            } else {
                inserts.append("\(key) = \(value)")
            }
        }
        if !inserts.isEmpty {
            lines.insert(contentsOf: inserts, at: topEnd)
        }
        // Drop stale splash provider tables so the config points at one
        // server.
        var stale: [Range<Int>] = []
        for (i, line) in lines.enumerated() {
            if let name = codexProviderName(header: line),
               name.hasPrefix("splash"), name != c.providerName {
                stale.append(tomlTableRange(from: i, in: lines))
            }
        }
        stale.sort { $0.lowerBound > $1.lowerBound }
        for r in stale { lines.removeSubrange(r) }

        // Replace or append the provider table, built once for both.
        var block = [table,
                     "name = \"Splash\"",
                     "base_url = \(tomlString(c.endpoint))"]
        // Codex takes no key in its config: env_key names the variable
        // it reads the key from at run time — the same SPLASH_API_KEY
        // splash's own launcher uses, and the key is never saved. The
        // shell running codex must export it; the note says so.
        if c.apiKey != nil {
            block.append("env_key = \"SPLASH_API_KEY\"")
        }
        block.append("wire_api = \"responses\"")
        // splash 1.9.2's launcher advertises remote compaction on 200k+
        // context servers (see `codexRemoteCompaction`), so Codex compacts
        // from the cached conversation instead of the server re-reading it.
        if c.codexRemoteCompaction {
            block.append("capabilities = { remote_compaction = \"v2\" }")
        }
        if let range = codexTableRange(c.providerName, in: lines) {
            lines.replaceSubrange(range, with: block)
        } else {
            lines += [""]
            lines += block
        }
        try writeAtomic(url, lines.joined(separator: "\n") + "\n")
        var note = "config.toml → model_provider \(c.providerName), \(c.endpoint)"
        if c.apiKey != nil {
            note += " — export SPLASH_API_KEY in the shell running codex"
        }
        return note
    }

    // MARK: - pi

    private static func piModelsURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".pi/agent/models.json")
    }

    private static func piProviders(_ home: URL?)
        -> Result<ParsedConfig, Error> {
        let url = piModelsURL(home)
        do {
            guard let text = try readConfigText(url) else {
                return .success(ParsedConfig(object: [:], map: [:]))
            }
            let obj = try jsonObject(text, jsonc: true,
                invalid: "Invalid Pi models.json: \(url.path)")
            return .success(ParsedConfig(
                object: obj,
                map: try typedField(obj, "providers", [String: Any].self,
                    invalid: "Invalid Pi models.json: \(url.path)") ?? [:]))
        } catch { return .failure(error) }
    }

    private static func piStatus(_ c: HarnessConnection,
                                 home: URL?) -> HarnessStatus {
        let result = piProviders(home)
        guard case .success(let parsed) = result else {
            return .unreadable("models.json is not valid JSON")
        }
        let providers = parsed.map
        var fallback: String?
        for (name, value) in providers where name.hasPrefix("splash") {
            guard let entry = value as? [String: Any],
                  let base = entry["baseUrl"] as? String else { continue }
            if base == c.endpoint { return .connected }
            if fallback == nil { fallback = base }
        }
        return fallback.map { .elsewhere($0) } ?? .notConfigured
    }

    private static func piConnect(_ c: HarnessConnection,
                                  home: URL?) throws -> String {
        let parsed = try piProviders(home).get()
        var settings = parsed.object!
        var p = parsed.map
        // The app owns the splash namespace: stale splash* providers from
        // an earlier port would keep the harness pointing at two servers.
        for key in p.keys
            where key.hasPrefix("splash") && key != c.providerName {
            p.removeValue(forKey: key)
        }
        let input = c.modalities.contains("image") ? ["text", "image"] : ["text"]
        // splash 1.9.0+: /v1/models reports the served model's reasoning
        // efforts; pi offers each one the server lists, mapped to itself,
        // as splash 1.9.0's own pi config writer does. With none reported
        // — an older server, or a model that doesn't reason — the map
        // stays {"off": "none"}, exactly as Auto Connect always wrote it.
        var thinkingLevelMap: [String: String] = ["off": "none"]
        for effort in c.reasoningEfforts {
            thinkingLevelMap[effort] = effort
        }
        p[c.providerName] = [
            "baseUrl": c.endpoint,
            "api": "openai-completions",
            "apiKey": c.apiKey ?? "local",
            "models": [[
                "id": c.model,
                "reasoning": true,
                "thinkingLevelMap": thinkingLevelMap,
                "input": input,
                "contextWindow": c.context,
                "maxTokens": 32768,
            ]],
        ]
        settings["providers"] = p
        try writeAtomic(piModelsURL(home), prettyJSON(settings))
        return "models.json provider \(c.providerName) → \(c.endpoint)"
    }

    // MARK: - omp

    private static func ompModelsURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".omp/agent/models.yml")
    }

    /// The end (exclusive) of the YAML block opened at `lines[start]`: the
    /// next line that is neither blank (whitespace-only counts) nor a
    /// comment and is indented at most `indent` spaces, or `limit`. Blank
    /// lines and comments indented at most 2 spaces just before that end
    /// belong to whatever follows (a comment above the next provider, the
    /// separator before the next section), so they stay out of the block.
    private static func ompBlockEnd(after start: Int, indent: Int, limit: Int,
                                    in lines: [String]) -> Int {
        func isBlank(_ l: String) -> Bool {
            l.allSatisfy { $0 == " " || $0 == "\t" }
        }
        func isComment(_ l: String) -> Bool {
            l.drop { $0 == " " || $0 == "\t" }.hasPrefix("#")
        }
        func depth(_ l: String) -> Int { l.prefix { $0 == " " }.count }
        var end = limit
        if let i = lines[(start + 1)..<limit].firstIndex(where: {
            !isBlank($0) && !isComment($0) && depth($0) <= indent
        }) { end = i }
        while end > start + 1,
              isBlank(lines[end - 1]) || (isComment(lines[end - 1]) && depth(lines[end - 1]) <= 2) {
            end -= 1
        }
        return end
    }

    /// The `providers:` region of models.yml: its key line and the end of
    /// its entries (exclusive, where a new provider goes); nil when there
    /// is no `providers:` key.
    private static func ompRegion(in lines: [String]) -> (key: Int, end: Int)? {
        guard let key = lines.firstIndex(where: {
            $0 == "providers:" || $0.hasPrefix("providers:#")
        }) else { return nil }
        return (key, ompBlockEnd(after: key, indent: 1, limit: lines.count, in: lines))
    }

    /// The provider named by a `providers:` entry header line (2-space
    /// indent): a plain, `"…"` or `'…'` key, then a colon ending the key;
    /// nil for any other line.
    private static func ompProviderName(header line: String) -> String? {
        guard line.hasPrefix("  "), let first = line.dropFirst(2).first,
              first != " ", first != "\t", first != "#" else { return nil }
        var s = line.dropFirst(2)
        let key: String
        if first == "\"" || first == "'" {
            guard let quoted = scanQuotedKey(&s) else { return nil }
            key = quoted
            s = s.drop { $0 == " " || $0 == "\t" }
        } else {
            // A plain key runs to the first colon followed by a space or
            // the line end.
            guard let colon = s.indices.first(where: {
                guard s[$0] == ":" else { return false }
                let next = s.index(after: $0)
                return next == s.endIndex || s[next] == " " || s[next] == "\t"
            }) else { return nil }
            key = s[..<colon].trimmingCharacters(in: .whitespaces)
            s = s[colon...]
        }
        guard s.first == ":" else { return nil }
        let rest = s.dropFirst()
        return rest.isEmpty || rest.first == " " || rest.first == "\t" ? key : nil
    }

    /// The provider block of `name` in a `providers:` region: its range
    /// (header line to the next provider, section or comment that follows).
    private static func ompBlock(_ name: String, in lines: [String]) -> Range<Int>? {
        guard let (key, end) = ompRegion(in: lines),
              let start = ((key + 1)..<end).first(where: {
                  ompProviderName(header: lines[$0]) == name
              }) else { return nil }
        return start..<ompBlockEnd(after: start, indent: 2, limit: end, in: lines)
    }

    private static func ompConnect(_ c: HarnessConnection,
                                   home: URL?) throws -> String {
        let url = ompModelsURL(home)
        // A config that can't be read must not be treated as empty: the
        // rewrite below would overwrite whatever it holds.
        let text = try readConfigText(url) ?? ""
        var lines = text.components(separatedBy: "\n")
        if lines.isEmpty { lines = [""] }
        if lines.last == "" { lines.removeLast() }

        let input = c.modalities.contains("image") ? "[text, image]" : "[text]"
        let block = [
            "  \(c.providerName):",
            "    baseUrl: \(c.endpoint)",
            "    api: openai-completions",
            // omp takes no key in its config either: apiKey names the
            // variable it reads from at run time, so the key is never
            // saved. The shell running omp must export SPLASH_API_KEY;
            // the note says so. Without a key, auth stays none.
            c.apiKey != nil ? "    apiKey: SPLASH_API_KEY" : "    auth: none",
            "    discovery:",
            "      type: openai-models-list",
            "    modelOverrides:",
            "      \(yamlScalar(c.model)):",
            "        input: \(input)",
            "        contextWindow: \(c.context)",
            "        maxContextWindow: \(c.context)",
        ]
        // Drop stale splash provider blocks so the config points at one
        // server.
        if let (key, end) = ompRegion(in: lines) {
            var stale: [Range<Int>] = []
            var j = key + 1
            while j < end {
                guard let name = ompProviderName(header: lines[j]) else {
                    j += 1
                    continue
                }
                let blockEnd = ompBlockEnd(after: j, indent: 2, limit: end, in: lines)
                if name.hasPrefix("splash"), name != c.providerName {
                    stale.append(j..<blockEnd)
                }
                j = blockEnd
            }
            stale.sort { $0.lowerBound > $1.lowerBound }
            for r in stale { lines.removeSubrange(r) }
        }
        if let range = ompBlock(c.providerName, in: lines) {
            lines.replaceSubrange(range, with: block)
        } else if let region = ompRegion(in: lines) {
            lines.insert(contentsOf: block, at: region.end)
        } else {
            if !lines.isEmpty { lines.append("") }
            lines += ["providers:"] + block
        }
        try writeAtomic(url, lines.joined(separator: "\n") + "\n")
        var note = "models.yml provider \(c.providerName) → \(c.endpoint) (models listed from /v1/models)"
        if c.apiKey != nil {
            // The key rides in the config as a variable name, not a
            // value: omp reads SPLASH_API_KEY from its own environment.
            note += " — export SPLASH_API_KEY in the shell running omp"
        }
        return note
    }

    private static func ompStatus(_ c: HarnessConnection,
                                  home: URL?) -> HarnessStatus {
        let url = ompModelsURL(home)
        let text: String?
        do { text = try readConfigText(url) }
        catch { return .unreadable("models.yml could not be read") }
        guard let text else { return .notConfigured }
        let lines = text.components(separatedBy: "\n")
        guard let (key, end) = ompRegion(in: lines) else { return .notConfigured }
        var fallback: String?
        var i = key + 1
        while i < end {
            guard let name = ompProviderName(header: lines[i]) else {
                i += 1
                continue
            }
            let blockEnd = ompBlockEnd(after: i, indent: 2, limit: end, in: lines)
            if name.hasPrefix("splash"),
               let j = ((i + 1)..<blockEnd).first(where: {
                   lines[$0].hasPrefix("    baseUrl:")
               }),
               let v = yamlValue("baseUrl", indent: 4, in: lines, after: j - 1) {
                if v == c.endpoint { return .connected }
                if fallback == nil { fallback = v }
            }
            i = blockEnd
        }
        return fallback.map { .elsewhere($0) } ?? .notConfigured
    }

    // MARK: - hermes

    private static func hermesRoot(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".hermes")
    }

    /// The `model:` block of a profile config.yaml: its header line and the
    /// range of the 2-space-indented lines under it (to the next non-blank
    /// column-0 line).
    private static func hermesModelBlock(in lines: [String]) -> (Int, Range<Int>)? {
        guard let start = lines.firstIndex(where: {
            $0 == "model:" || $0.hasPrefix("model:#")
        }) else { return nil }
        var end = lines.count
        var i = start + 1
        while i < lines.count {
            let t = lines[i]
            let indent = t.prefix { $0 == " " }.count
            if !t.isEmpty && indent < 2 { end = i; break }
            i += 1
        }
        while end > start + 1, lines[end - 1].isEmpty { end -= 1 }
        return (start, start + 1..<end)
    }

    private static func hermesProfileStatus(_ home: URL,
                                            connection: HarnessConnection)
        -> HarnessStatus? {
        let profiles = hermesRoot(home).appendingPathComponent("profiles")
        guard let names = try? FileManager.default.contentsOfDirectory(
            atPath: profiles.path) else { return nil }
        var fallback: String?
        var unreadable = false
        for name in names.sorted() {
            let cfg = profiles.appendingPathComponent(name)
                .appendingPathComponent("config.yaml")
            // A profile whose config can't be read hides its state; note
            // it rather than skipping it silently.
            let text: String?
            do { text = try readConfigText(cfg) }
            catch { unreadable = true; continue }
            guard let text else { continue }
            let lines = text.components(separatedBy: "\n")
            guard let (_, range) = hermesModelBlock(in: lines),
                  let provider = yamlValue("provider", indent: 2,
                                           in: lines, after: range.lowerBound - 1),
                  provider == "custom" else { continue }
            guard let base = yamlValue("base_url", indent: 2,
                                       in: lines, after: range.lowerBound - 1)
            else { continue }
            if base == connection.endpoint { return .connected }
            if fallback == nil { fallback = base }
        }
        // An unreadable profile hides its state; surface it rather than
        // reporting a status derived only from the readable profiles.
        if unreadable { return .unreadable("profile config.yaml could not be read") }
        return fallback.map { .elsewhere($0) } ?? .notConfigured
    }

    private static func hermesStatus(_ c: HarnessConnection,
                                     home: URL?) -> HarnessStatus {
        hermesProfileStatus(homeDir(home), connection: c) ?? .notConfigured
    }

    private static func hermesProfileURL(_ home: URL,
                                         name: String) -> URL {
        hermesRoot(home).appendingPathComponent("profiles")
            .appendingPathComponent(name)
            .appendingPathComponent("config.yaml")
    }

    /// How long `hermes profile create` may run before the connector gives
    /// up on it and reaps the child. Overridable in tests.
    static var hermesProfileCreateTimeout: TimeInterval = 120

    /// Runs `<hermes> profile create <name> --no-alias`, as a user would —
    /// Hermes seeds the profile's files and lifts the mark `profile delete`
    /// leaves, without which Hermes refuses the profile.
    private static func hermesCreateProfile(_ binary: String, _ home: URL,
                                            name: String) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = ["profile", "create", name, "--no-alias"]
        p.environment = SplashProcess.childEnvironment()
        p.standardInput = FileHandle.nullDevice
        let err = Pipe()
        // Drain the pipe while the child runs: if it writes more than the
        // pipe buffer (64 KB) holds before exiting, it blocks on the full
        // pipe and the wait below times out, turning a success into a
        // failure.
        var errBuffer = Data()
        let errLock = NSLock()
        err.fileHandleForReading.readabilityHandler = { h in
            let data = h.availableData
            guard !data.isEmpty else {
                h.readabilityHandler = nil
                return
            }
            errLock.lock(); errBuffer.append(data); errLock.unlock()
        }
        p.standardError = err
        p.standardOutput = err
        do { try p.run() }
        catch {
            err.fileHandleForReading.readabilityHandler = nil
            throw NSError(domain: "HarnessConnector", code: 3,
                userInfo: [NSLocalizedDescriptionKey:
                    "Couldn't run \(binary): \(error.localizedDescription)"])
        }
        defer { err.fileHandleForReading.readabilityHandler = nil }
        let deadline = Date().addingTimeInterval(hermesProfileCreateTimeout)
        while p.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
        }
        if p.isRunning {
            // SIGTERM, then — after a short grace, for a child that
            // ignores it — SIGKILL, then reap. Throwing right after
            // terminate() would leave a zombie until app exit, and a
            // child ignoring SIGTERM would keep running while the app
            // reports failure.
            p.terminate()
            let grace = Date().addingTimeInterval(2)
            while p.isRunning, Date() < grace {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if p.isRunning {
                kill(p.processIdentifier, SIGKILL)
            }
            p.waitUntilExit()
            let tail = stderrTail(err, buffer: &errBuffer, lock: errLock)
            throw NSError(domain: "HarnessConnector", code: 4,
                userInfo: [NSLocalizedDescriptionKey:
                    "hermes profile create \(name) timed out"
                    + (tail.isEmpty ? "" : ": \(tail)")])
        }
        let homeDir = hermesRoot(home).appendingPathComponent("profiles")
            .appendingPathComponent(name)
        if p.terminationStatus != 0, !FileManager.default.fileExists(atPath: homeDir.path) {
            let tail = stderrTail(err, buffer: &errBuffer, lock: errLock)
            throw NSError(domain: "HarnessConnector", code: 5,
                userInfo: [NSLocalizedDescriptionKey:
                    "hermes profile create \(name) failed: \(tail)"])
        }
    }

    /// The tail of a finished child's stderr, for an error message. Stops
    /// the readability handler, then drains the pipe with a deadline-bounded
    /// catch-up read, so the tail can't race the handler and miss the last
    /// bytes; the deadline matters because a grandchild the child left
    /// behind holding the pipe's write end open would delay EOF
    /// indefinitely. Each read follows a poll that reported data, so it
    /// returns what is there instead of blocking for more.
    private static func stderrTail(_ err: Pipe, buffer: inout Data,
                                   lock: NSLock) -> String {
        let handle = err.fileHandleForReading
        handle.readabilityHandler = nil
        let deadline = Date().addingTimeInterval(0.5)
        var chunk = [UInt8](repeating: 0, count: 4096)
        while Date() < deadline {
            var pfd = pollfd(fd: handle.fileDescriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&pfd, 1, 50)
            if ready < 0 { if errno == EINTR { continue } else { break } }
            if ready == 0 { continue }
            // POLLHUP without POLLIN is EOF with nothing left to read; with
            // POLLIN the data is drained first and the read then returns 0.
            guard pfd.revents & Int16(POLLIN) != 0 else { break }
            let n = read(handle.fileDescriptor, &chunk, chunk.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { break }
            lock.lock(); buffer.append(contentsOf: chunk[..<n]); lock.unlock()
        }
        lock.lock()
        let data = buffer
        lock.unlock()
        return String(String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines).suffix(500))
    }

    private static func hermesConnect(_ h: AIHarness,
                                      connection c: HarnessConnection,
                                      home: URL?) throws -> String {
        let home = homeDir(home)
        let profiles = hermesRoot(home).appendingPathComponent("profiles")
        let profileDir = profiles.appendingPathComponent(c.providerName)
        var created = false
        if !FileManager.default.fileExists(atPath: profileDir.path) {
            guard let binary = SplashInstaller.locate(h.binary) else {
                throw NSError(domain: "HarnessConnector", code: 6,
                    userInfo: [NSLocalizedDescriptionKey:
                        "hermes is no longer on the PATH"])
            }
            try hermesCreateProfile(binary, home, name: c.providerName)
            created = true
        }
        let url = hermesProfileURL(home, name: c.providerName)
        var lines: [String] = []
        // A config that can't be read must not be treated as empty: the
        // rewrite below would overwrite whatever it holds.
        if let text = try readConfigText(url) {
            lines = text.components(separatedBy: "\n")
            if lines.last == "" { lines.removeLast() }
        }
        let output = min(32768, max(1, c.context / 4))
        let block = [
            "model:",
            "  default: \(yamlScalar(c.model))",
            "  provider: custom",
            "  base_url: \(c.endpoint)",
            "  api_key: \(yamlScalar(c.apiKey ?? "local"))",
            "  api_mode: chat_completions",
            "  supports_vision: \(c.modalities.contains("image") ? "true" : "false")",
            "  context_length: \(c.context)",
            "  max_tokens: \(output)",
        ]
        if let (headerIdx, range) = hermesModelBlock(in: lines) {
            // Keep keys of the model map we don't manage; ours are replaced.
            let managed = ["default", "provider", "base_url", "api_key",
                           "api_mode", "supports_vision", "context_length",
                           "max_tokens"]
            var kept: [String] = []
            var i = range.lowerBound
            while i < range.upperBound {
                let line = lines[i]
                guard line.hasPrefix("  "), !line.hasPrefix("    "),
                      let colon = line.firstIndex(of: ":"),
                      !managed.contains(line[line.startIndex..<colon]
                          .trimmingCharacters(in: .whitespaces))
                else {
                    i += 1
                    continue
                }
                // Keep the key and its whole indented sub-block, so a user's
                // nested keys under it survive the rewrite instead of
                // degrading to YAML null.
                kept.append(line)
                i += 1
                while i < range.upperBound,
                      lines[i].isEmpty || lines[i].hasPrefix("    ") {
                    kept.append(lines[i])
                    i += 1
                }
            }
            let tail = lines[range.upperBound...]
            lines = Array(lines[..<headerIdx]) + block + kept + Array(tail)
        } else {
            if !lines.isEmpty, !(lines.last?.isEmpty ?? true) {
                lines.append("")
            }
            lines += block
        }
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try writeAtomic(url, lines.joined(separator: "\n") + "\n")
        return String(localized: "profile \(c.providerName) → \(c.endpoint)")
            + (created ? String(localized: " (profile created)") : "")
    }

    // MARK: - opencode & kilo (one config shape, two files)

    /// Kilo's config is OpenCode's (its schema is opencode's): the same
    /// provider merge, its own file under ~/.config/kilo/.
    private static func opencodeFamilyURL(_ home: URL?, dir: String,
                                          base: String) -> URL {
        let d = homeDir(home).appendingPathComponent(dir)
        let json = d.appendingPathComponent(base + ".json")
        let jsonc = d.appendingPathComponent(base + ".jsonc")
        let fm = FileManager.default
        if fm.fileExists(atPath: json.path) { return json }
        if fm.fileExists(atPath: jsonc.path) { return jsonc }
        return json
    }

    private static func opencodeFamilyProviders(_ home: URL?, dir: String,
                                                base: String)
        -> Result<ParsedConfig, Error> {
        let url = opencodeFamilyURL(home, dir: dir, base: base)
        do {
            guard let text = try readConfigText(url) else {
                return .success(ParsedConfig(object: [:], map: [:]))
            }
            let obj = try jsonObject(text, jsonc: true,
                invalid: "Invalid \(base).json config: \(url.path)")
            return .success(ParsedConfig(
                object: obj,
                map: try typedField(obj, "provider", [String: Any].self,
                    invalid: "Invalid \(base).json config: \(url.path)") ?? [:]))
        } catch { return .failure(error) }
    }

    private static func opencodeFamilyStatus(_ c: HarnessConnection,
                                             home: URL?, dir: String,
                                             base: String) -> HarnessStatus {
        let result = opencodeFamilyProviders(home, dir: dir, base: base)
        guard case .success(let parsed) = result else {
            return .unreadable("\(base).json is not valid JSON")
        }
        let providers = parsed.map
        var fallback: String?
        for (name, value) in providers where name.hasPrefix("splash") {
            guard let entry = value as? [String: Any],
                  let options = entry["options"] as? [String: Any],
                  let base2 = options["baseURL"] as? String else { continue }
            if base2 == c.endpoint { return .connected }
            if fallback == nil { fallback = base2 }
        }
        return fallback.map { .elsewhere($0) } ?? .notConfigured
    }

    private static func opencodeFamilyConnect(_ c: HarnessConnection,
                                              home: URL?, dir: String,
                                              base: String) throws -> String {
        let parsed = try opencodeFamilyProviders(home, dir: dir, base: base).get()
        let url = opencodeFamilyURL(home, dir: dir, base: base)
        let invalid = "Invalid \(base).json config: \(url.path)"
        var cfg = parsed.object!
        let served = "\(c.providerName)/\(c.model)"
        cfg["model"] = served
        cfg["small_model"] = served
        // A wrong-shaped `agent` must not degrade to "absent": the merge
        // below would write over the user's agents.
        var agents = try typedField(cfg, "agent", [String: Any].self, invalid: invalid) ?? [:]
        for agent in ["build", "plan", "general", "explore", "title", "compaction"] {
            var a = agents[agent] as? [String: Any] ?? [:]
            a["model"] = served
            agents[agent] = a
        }
        cfg["agent"] = agents
        var p = parsed.map
        // The app owns the splash namespace: stale splash* providers from
        // an earlier port would keep the harness pointing at two servers.
        for key in p.keys
            where key.hasPrefix("splash") && key != c.providerName {
            p.removeValue(forKey: key)
        }
        let output = min(32768, max(1, c.context / 4))
        var variants: [String: [String: String]] = [:]
        for effort in ["none", "low", "medium", "high", "xhigh"] {
            variants[effort] = ["reasoningEffort": effort]
        }
        p[c.providerName] = [
            "npm": "@ai-sdk/openai-compatible",
            "name": "Splash",
            "options": ["baseURL": c.endpoint, "apiKey": c.apiKey ?? "local"],
            // Model names are the keys.
            "models": [
                c.model: [
                    "name": c.model,
                    "reasoning": true,
                    "variants": variants,
                    // Attachments are images and PDFs.
                    "attachment": c.modalities != ["text"],
                    "modalities": ["input": c.modalities, "output": ["text"]],
                    // The shared window includes the output allowance.
                    "limit": ["context": c.context,
                              "input": max(1, c.context - output),
                              "output": output],
                ],
            ],
        ]
        cfg["provider"] = p
        try writeAtomic(url, prettyJSON(cfg))
        return "\(base).json provider \(c.providerName) → \(c.endpoint)"
    }

    private static func opencodeStatus(_ c: HarnessConnection,
                                       home: URL?) -> HarnessStatus {
        opencodeFamilyStatus(c, home: home, dir: ".config/opencode",
                             base: "opencode")
    }

    private static func opencodeConnect(_ c: HarnessConnection,
                                        home: URL?) throws -> String {
        try opencodeFamilyConnect(c, home: home, dir: ".config/opencode",
                                  base: "opencode")
    }

    private static func kiloStatus(_ c: HarnessConnection,
                                   home: URL?) -> HarnessStatus {
        opencodeFamilyStatus(c, home: home, dir: ".config/kilo", base: "kilo")
    }

    private static func kiloConnect(_ c: HarnessConnection,
                                    home: URL?) throws -> String {
        try opencodeFamilyConnect(c, home: home, dir: ".config/kilo",
                                  base: "kilo")
    }

    // MARK: - copilot

    private static func copilotProvidersURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".copilot/providers.json")
    }

    /// nil object when the file is absent (created fresh); the two arrays
    /// empty when unset.
    private static func copilotParse(_ home: URL?)
        -> Result<([String: Any]?, [[String: Any]], [[String: Any]]), Error> {
        let url = copilotProvidersURL(home)
        do {
            guard let text = try readConfigText(url) else {
                return .success((nil, [], []))
            }
            let invalid = "Invalid Copilot providers.json: \(url.path)"
            let obj = try jsonObject(text, jsonc: false, invalid: invalid)
            return .success((obj,
                             try typedField(obj, "providers", [[String: Any]].self,
                                 invalid: invalid) ?? [],
                             try typedField(obj, "models", [[String: Any]].self,
                                 invalid: invalid) ?? []))
        } catch { return .failure(error) }
    }

    private static func copilotStatus(_ c: HarnessConnection,
                                      home: URL?) -> HarnessStatus {
        let parsed = copilotParse(home)
        switch parsed {
        case .failure:
            return .unreadable("providers.json is not valid JSON")
        case .success(let (_, providers, _)):
            var fallback: String?
            for p in providers
                where (p["name"] as? String)?.hasPrefix("splash") == true {
                guard let base = p["baseUrl"] as? String else { continue }
                if base == c.endpoint { return .connected }
                if fallback == nil { fallback = base }
            }
            return fallback.map { .elsewhere($0) } ?? .notConfigured
        }
    }

    private static func copilotConnect(_ c: HarnessConnection,
                                       home: URL?) throws -> String {
        let parsed = copilotParse(home)
        switch parsed {
        case .failure(let error):
            throw error
        case .success(let (obj, providers, models)):
            var settings = obj ?? [:]
            // The app owns the splash namespace: stale providers and their
            // models from an earlier port are dropped.
            var ps = providers
            ps.removeAll {
                ($0["name"] as? String)?.hasPrefix("splash") == true
            }
            ps.append([
                "name": c.providerName,
                "type": "openai",
                "baseUrl": c.endpoint,
                "apiKey": c.apiKey ?? "local",
            ])
            var ms = models
            ms.removeAll {
                ($0["provider"] as? String)?.hasPrefix("splash") == true
            }
            let output = min(32768, max(1, c.context / 4))
            ms.append([
                "id": c.model,
                "provider": c.providerName,
                "maxPromptTokens": max(1, c.context - output),
                "maxContextWindowTokens": c.context,
                "maxOutputTokens": output,
                "capabilities": ["supports": [
                    "vision": c.modalities.contains("image"),
                    "toolCalls": true,
                ]],
            ])
            settings["providers"] = ps
            settings["models"] = ms
            try writeAtomic(copilotProvidersURL(home), prettyJSON(settings))
            return "providers.json provider \(c.providerName) → \(c.endpoint) "
                + "(select \(c.providerName)/\(c.model) in /model)"
        }
    }

    // MARK: - droid

    private static func droidSettingsURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".factory/settings.json")
    }

    private static func droidParse(_ home: URL?)
        -> Result<([String: Any]?, [[String: Any]]), Error> {
        let url = droidSettingsURL(home)
        do {
            guard let text = try readConfigText(url) else {
                return .success((nil, []))
            }
            let obj = try jsonObject(text, jsonc: false,
                invalid: "Invalid Droid settings.json: \(url.path)")
            return .success((obj,
                             try typedField(obj, "customModels", [[String: Any]].self,
                                 invalid: "Invalid Droid settings.json: \(url.path)") ?? []))
        } catch { return .failure(error) }
    }

    private static func droidStatus(_ c: HarnessConnection,
                                    home: URL?) -> HarnessStatus {
        let parsed = droidParse(home)
        switch parsed {
        case .failure:
            return .unreadable("settings.json is not valid JSON")
        case .success(let (_, models)):
            // The app names its entries "\(providerName) · <model>".
            var fallback: String?
            for m in models
                where (m["displayName"] as? String)?.hasPrefix("splash") == true {
                guard let base = m["baseUrl"] as? String else { continue }
                if base == c.endpoint { return .connected }
                if fallback == nil { fallback = base }
            }
            return fallback.map { .elsewhere($0) } ?? .notConfigured
        }
    }

    private static func droidConnect(_ c: HarnessConnection,
                                     home: URL?) throws -> String {
        let parsed = droidParse(home)
        switch parsed {
        case .failure(let error):
            throw error
        case .success(let (obj, models)):
            var settings = obj ?? [:]
            var custom = models
            custom.removeAll {
                ($0["displayName"] as? String)?.hasPrefix("splash") == true
            }
            let output = min(32768, max(1, c.context / 4))
            custom.append([
                "model": c.model,
                "displayName": "\(c.providerName) · \(c.model)",
                "baseUrl": c.endpoint,
                // Some OpenAI-compatible servers want a non-empty key even
                // when they ignore it: the server's key when it has one,
                // the "local" placeholder otherwise.
                "apiKey": c.apiKey ?? "local",
                "provider": "generic-chat-completion-api",
                "maxContextLimit": c.context,
                "maxOutputTokens": output,
            ])
            settings["customModels"] = custom
            try writeAtomic(droidSettingsURL(home), prettyJSON(settings))
            return "settings.json custom model \(c.providerName) → \(c.endpoint)"
        }
    }

    // MARK: - grok

    private static func grokConfigURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".grok/config.toml")
    }

    private static func grokStatus(_ c: HarnessConnection,
                                   home: URL?) -> HarnessStatus {
        let url = grokConfigURL(home)
        let text: String?
        do { text = try readConfigText(url) }
        catch { return .unreadable("config.toml could not be read") }
        guard let text else { return .notConfigured }
        let lines = text.components(separatedBy: "\n")
        var fallback: String?
        for line in lines where line.hasPrefix("[model.")
            && line.hasSuffix("]") {
            let name = String(line.dropFirst("[model.".count).dropLast())
            guard name.hasPrefix("splash") else { continue }
            guard let range = tomlTableRange(line, in: lines),
                  let base = tomlValue("base_url", in: Array(lines[range]))
            else { continue }
            if base == c.endpoint { return .connected }
            if fallback == nil { fallback = base }
        }
        return fallback.map { .elsewhere($0) } ?? .notConfigured
    }

    private static func grokConnect(_ c: HarnessConnection,
                                    home: URL?) throws -> String {
        let url = grokConfigURL(home)
        // A config that can't be read must not be treated as empty: the
        // rewrite below would overwrite whatever it holds.
        let text = try readConfigText(url) ?? ""
        var lines = text.components(separatedBy: "\n")
        if lines.isEmpty { lines = [""] }
        if lines.last == "" { lines.removeLast() }

        // Drop stale splash model tables so the config points at one
        // server.
        var stale: [Range<Int>] = []
        for line in lines where line.hasPrefix("[model.")
            && line.hasSuffix("]") {
            let name = String(line.dropFirst("[model.".count).dropLast())
            if name.hasPrefix("splash"), name != c.providerName,
               let range = tomlTableRange(line, in: lines) {
                stale.append(range)
            }
        }
        stale.sort { $0.lowerBound > $1.lowerBound }
        for r in stale { lines.removeSubrange(r) }

        let output = min(32768, max(1, c.context / 4))
        let header = "[model.\(c.providerName)]"
        let block = [
            header,
            "model = \(tomlString(c.model))",
            "base_url = \(tomlString(c.endpoint))",
            "name = \"Splash\"",
            "api_key = \(tomlString(c.apiKey ?? "local"))",
            "api_backend = \"chat_completions\"",
            "context_window = \(c.context)",
            "max_completion_tokens = \(output)",
        ]
        if let range = tomlTableRange(header, in: lines) {
            lines.replaceSubrange(range, with: block)
        } else {
            if !lines.isEmpty { lines.append("") }
            lines += block
        }

        // New sessions start on the served model.
        let defaultLine = "default = \(tomlString(c.providerName))"
        if let range = tomlTableRange("[models]", in: lines) {
            let block = Array(lines[range])
            if let idx = block.firstIndex(where: {
                let t = $0.trimmingCharacters(in: .whitespaces)
                return t.hasPrefix("default=") || t.hasPrefix("default =")
            }) {
                lines[range.lowerBound + idx] = defaultLine
            } else {
                lines.insert(defaultLine, at: range.upperBound)
            }
        } else {
            if !lines.isEmpty { lines.append("") }
            lines += ["[models]", defaultLine]
        }

        try writeAtomic(url, lines.joined(separator: "\n") + "\n")
        return "config.toml model \(c.providerName) → \(c.endpoint)"
    }

    // MARK: - kimi

    private static func kimiConfigURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".kimi/config.toml")
    }

    private static func kimiStatus(_ c: HarnessConnection,
                                   home: URL?) -> HarnessStatus {
        let url = kimiConfigURL(home)
        let text: String?
        do { text = try readConfigText(url) }
        catch { return .unreadable("config.toml could not be read") }
        guard let text else { return .notConfigured }
        let lines = text.components(separatedBy: "\n")
        var fallback: String?
        for line in lines where line.hasPrefix("[providers.")
            && line.hasSuffix("]") {
            let name = String(line.dropFirst("[providers.".count).dropLast())
            guard name.hasPrefix("splash") else { continue }
            guard let range = tomlTableRange(line, in: lines),
                  let base = tomlValue("base_url", in: Array(lines[range]))
            else { continue }
            if base == c.endpoint { return .connected }
            if fallback == nil { fallback = base }
        }
        return fallback.map { .elsewhere($0) } ?? .notConfigured
    }

    private static func kimiConnect(_ c: HarnessConnection,
                                    home: URL?) throws -> String {
        let url = kimiConfigURL(home)
        // A config that can't be read must not be treated as empty: the
        // rewrite below would overwrite whatever it holds.
        let text = try readConfigText(url) ?? ""
        var lines = text.components(separatedBy: "\n")
        if lines.isEmpty { lines = [""] }
        if lines.last == "" { lines.removeLast() }

        // The selected model, at top level (before the first [table]).
        let topEnd = lines.firstIndex { $0.hasPrefix("[") } ?? lines.count
        let defaultLine = "default_model = \(tomlString(c.model))"
        if let idx = lines[..<topEnd].firstIndex(where: {
            $0.hasPrefix("default_model ") || $0.hasPrefix("default_model=")
        }) {
            lines[idx] = defaultLine
        } else {
            lines.insert(defaultLine, at: topEnd)
        }

        // Drop stale splash providers so the config points at one server.
        var stale: [Range<Int>] = []
        for line in lines where line.hasPrefix("[providers.")
            && line.hasSuffix("]") {
            let name = String(line.dropFirst("[providers.".count).dropLast())
            if name.hasPrefix("splash"), name != c.providerName,
               let range = tomlTableRange(line, in: lines) {
                stale.append(range)
            }
        }
        stale.sort { $0.lowerBound > $1.lowerBound }
        for r in stale { lines.removeSubrange(r) }

        let providerHeader = "[providers.\(c.providerName)]"
        let providerBlock = [
            providerHeader,
            "type = \"openai_legacy\"",
            "base_url = \(tomlString(c.endpoint))",
            "api_key = \(tomlString(c.apiKey ?? "local"))",
        ]
        if let range = tomlTableRange(providerHeader, in: lines) {
            lines.replaceSubrange(range, with: providerBlock)
        } else {
            if !lines.isEmpty { lines.append("") }
            lines += providerBlock
        }

        // Model entry keyed by the served model id (quoted: it carries
        // slashes and colons). Drop stale entries pointing at another
        // splash provider.
        let modelHeader = "[models.\(tomlKey(c.model))]"
        var staleModels: [Range<Int>] = []
        for line in lines where line.hasPrefix("[models.")
            && line.hasSuffix("]") {
            guard let range = tomlTableRange(line, in: lines),
                  let provider = tomlValue("provider", in: Array(lines[range])),
                  provider.hasPrefix("splash"), provider != c.providerName
            else { continue }
            staleModels.append(range)
        }
        staleModels.sort { $0.lowerBound > $1.lowerBound }
        for r in staleModels { lines.removeSubrange(r) }

        var capabilities = ["thinking"]
        if c.modalities.contains("image") { capabilities.append("image_in") }
        let capList = capabilities.map { "\"\($0)\"" }.joined(separator: ", ")
        let modelBlock = [
            modelHeader,
            "provider = \(tomlString(c.providerName))",
            "model = \(tomlString(c.model))",
            "max_context_size = \(c.context)",
            "capabilities = [\(capList)]",
        ]
        if let range = tomlTableRange(modelHeader, in: lines) {
            lines.replaceSubrange(range, with: modelBlock)
        } else {
            if !lines.isEmpty { lines.append("") }
            lines += modelBlock
        }

        try writeAtomic(url, lines.joined(separator: "\n") + "\n")
        return "config.toml provider \(c.providerName) → \(c.endpoint)"
    }

    // MARK: - mastracode

    private static func mastracodeSettingsURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(
            "Library/Application Support/mastracode/settings.json")
    }

    private static func mastracodeParse(_ home: URL?)
        -> Result<([String: Any]?, [[String: Any]]), Error> {
        let url = mastracodeSettingsURL(home)
        do {
            guard let text = try readConfigText(url) else {
                return .success((nil, []))
            }
            let obj = try jsonObject(text, jsonc: false,
                invalid: "Invalid Mastra Code settings.json: \(url.path)")
            return .success((obj,
                             try typedField(obj, "customProviders", [[String: Any]].self,
                                 invalid: "Invalid Mastra Code settings.json: \(url.path)") ?? []))
        } catch { return .failure(error) }
    }

    private static func mastracodeStatus(_ c: HarnessConnection,
                                         home: URL?) -> HarnessStatus {
        let parsed = mastracodeParse(home)
        switch parsed {
        case .failure:
            return .unreadable("settings.json is not valid JSON")
        case .success(let (_, providers)):
            var fallback: String?
            for p in providers
                where (p["name"] as? String)?.hasPrefix("splash") == true {
                guard let base = p["url"] as? String else { continue }
                if base == c.endpoint { return .connected }
                if fallback == nil { fallback = base }
            }
            return fallback.map { .elsewhere($0) } ?? .notConfigured
        }
    }

    private static func mastracodeConnect(_ c: HarnessConnection,
                                          home: URL?) throws -> String {
        let parsed = mastracodeParse(home)
        switch parsed {
        case .failure(let error):
            throw error
        case .success(let (obj, providers)):
            var settings = obj ?? [:]
            var custom = providers
            custom.removeAll {
                ($0["name"] as? String)?.hasPrefix("splash") == true
            }
            custom.append([
                "name": c.providerName,
                "url": c.endpoint,
                "apiKey": c.apiKey ?? "local",
                "models": [c.model],
            ])
            settings["customProviders"] = custom
            try writeAtomic(mastracodeSettingsURL(home),
                            prettyJSON(settings))
            return "settings.json provider \(c.providerName) → \(c.endpoint) "
                + "(pick the model in /models)"
        }
    }

    // MARK: - qwen

    /// The envKey that marks an app-managed modelProviders entry; the key
    /// value itself sits in the file's own env map, so the config is
    /// self-contained.
    private static let qwenEnvKey = "SPLASH_API_KEY"

    private static func qwenSettingsURL(_ home: URL?) -> URL {
        homeDir(home).appendingPathComponent(".qwen/settings.json")
    }

    private static func qwenParse(_ home: URL?)
        -> Result<([String: Any], [[String: Any]]), Error> {
        let url = qwenSettingsURL(home)
        do {
            guard let text = try readConfigText(url) else {
                return .success(([:], []))
            }
            let invalid = "Invalid Qwen settings.json: \(url.path)"
            let obj = try jsonObject(text, jsonc: false, invalid: invalid)
            let modelProviders = try typedField(obj, "modelProviders",
                                                [String: Any].self, invalid: invalid)
            let openai = try modelProviders.flatMap {
                try typedField($0, "openai", [[String: Any]].self, invalid: invalid)
            } ?? []
            return .success((obj, openai))
        } catch { return .failure(error) }
    }

    private static func qwenStatus(_ c: HarnessConnection,
                                   home: URL?) -> HarnessStatus {
        let parsed = qwenParse(home)
        switch parsed {
        case .failure:
            return .unreadable("settings.json is not valid JSON")
        case .success(let (_, entries)):
            var fallback: String?
            for e in entries where e["envKey"] as? String == qwenEnvKey {
                guard let base = e["baseUrl"] as? String else { continue }
                if base == c.endpoint { return .connected }
                if fallback == nil { fallback = base }
            }
            return fallback.map { .elsewhere($0) } ?? .notConfigured
        }
    }

    private static func qwenConnect(_ c: HarnessConnection,
                                    home: URL?) throws -> String {
        let parsed = qwenParse(home)
        switch parsed {
        case .failure(let error):
            throw error
        case .success(let (settings, entries)):
            let url = qwenSettingsURL(home)
            let invalid = "Invalid Qwen settings.json: \(url.path)"
            var cfg = settings
            // A wrong-shaped `env` or `model` must not degrade to
            // "absent": the merge below would write over the user's data.
            var env = try typedField(settings, "env", [String: Any].self,
                                     invalid: invalid) ?? [:]
            // The key's value rides in the file's own env map under the
            // marker key: the server's key when it has one, the
            // "local" placeholder otherwise.
            env[qwenEnvKey] = c.apiKey ?? "local"
            cfg["env"] = env
            var modelProviders = settings["modelProviders"] as? [String: Any]
                ?? [:]
            var openai = entries.filter {
                ($0["envKey"] as? String) != qwenEnvKey
            }
            openai.append([
                "id": c.model,
                "name": "\(c.model) (Splash)",
                "baseUrl": c.endpoint,
                "envKey": qwenEnvKey,
            ])
            modelProviders["openai"] = openai
            cfg["modelProviders"] = modelProviders
            var model = try typedField(settings, "model", [String: Any].self,
                                       invalid: invalid) ?? [:]
            model["name"] = c.model
            cfg["model"] = model
            try writeAtomic(url, prettyJSON(cfg))
            return "settings.json → \(c.model) at \(c.endpoint)"
        }
    }
}

/// Settings-window state for the AI harness field.
final class HarnessModel: ObservableObject {
    /// Every harness the app can connect (the picker lists all of them);
    /// the ones whose binary is on the PATH right now.
    var supported: [AIHarness] { AIHarnesses.all }
    @Published private(set) var installedIDs: Set<String> = []
    @Published var selectedID: String?
    @Published private(set) var status: HarnessStatus = .notConfigured
    @Published private(set) var busy = false
    /// The last connect result (the note on success, the error text on
    /// failure), or a hint when connect isn't possible.
    @Published private(set) var note: String?

    private let connectionProvider: () -> HarnessConnection?
    /// Counts status reads; only the newest one may publish its result.
    private var statusGeneration = 0

    /// The selected harness's binary is on the PATH.
    var selectedIsInstalled: Bool {
        selected.map { installedIDs.contains($0.id) } ?? false
    }

    init(connectionProvider: @escaping () -> HarnessConnection?) {
        self.connectionProvider = connectionProvider
        rescan()
    }

    var selected: AIHarness? {
        AIHarnesses.all.first { $0.id == selectedID }
    }

    /// Re-checks which harnesses are installed and refreshes the status
    /// of the selected one.
    func rescan() {
        installedIDs = Set(AIHarnesses.installed().map(\.id))
        if selectedID == nil || !AIHarnesses.all.contains(where: { $0.id == selectedID }) {
            // Prefer an installed harness; with none installed the first
            // supported one is selected (shown as "Not installed").
            selectedID = AIHarnesses.all.first(where: { installedIDs.contains($0.id) })?.id
                ?? AIHarnesses.all.first?.id
        }
        refreshStatus()
    }

    /// The user picked a different harness: the status shown belongs to
    /// the previous selection, and the note is the outcome of a connection
    /// attempt against it — re-derive both.
    func selectionChanged() {
        note = nil
        refreshStatus()
    }

    /// Connects the selected harness in the background; a no-op when
    /// nothing is selected, one is running, or no connection is available.
    func connect() {
        guard let sel = selected, !busy else { return }
        guard installedIDs.contains(sel.id) else {
            note = String(localized: "Install \(sel.name) first — Auto Connect writes its configuration.")
            return
        }
        guard let conn = connectionProvider() else {
            note = String(localized: "Start splash once first — Auto Connect needs the served model's name.")
            return
        }
        busy = true
        note = nil
        Task.detached(priority: .userInitiated) { [weak self] in
            // splash 1.9.0+: fetch the reasoning efforts the server
            // reports for the served model before writing the config —
            // pi's thinkingLevelMap maps each one. A server that can't
            // answer within the timeout, or one that predates the field,
            // leaves the list empty and the config as Auto Connect always
            // wrote it; the other harnesses don't read it at all, so they
            // skip the request (and its timeout against a stopped server).
            var connection = conn
            if sel.id == "pi" {
                connection.reasoningEfforts = await StatusClient.reasoningEfforts(
                    port: conn.port, apiKey: conn.apiKey)
            }
            let result: Result<String, Error>
            do {
                result = .success(try HarnessConnector.connect(sel, connection: connection))
            } catch {
                result = .failure(error)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.busy = false
                self.note = switch result {
                case .success(let note): note
                case .failure(let error): error.localizedDescription
                }
                self.refreshStatus()
            }
        }
    }

    private func refreshStatus() {
        statusGeneration += 1
        let generation = statusGeneration
        let sel = selected
        let installed = sel.map { installedIDs.contains($0.id) } ?? false
        let conn = connectionProvider()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let s: HarnessStatus
            if let sel {
                if installed, let conn {
                    s = HarnessConnector.status(sel, connection: conn)
                } else if installed {
                    s = .notConfigured
                } else {
                    s = .notInstalled
                }
            } else {
                s = .notConfigured
            }
            // A newer read may have overtaken this one (another selection,
            // or a connect's own refresh); drop the result so a slow, older
            // read can't overwrite the newer status.
            DispatchQueue.main.async {
                guard let self, self.statusGeneration == generation else { return }
                self.status = s
            }
        }
    }
}
