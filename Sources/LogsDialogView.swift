import AppKit
import Combine
import Foundation
import SwiftUI

/// The Logs window: two channels (App / Server), a case-insensitive
/// filter, a category filter (All / Requests / Warnings & Errors /
/// Memory), follow-tail, and copy/export of the filtered buffer.
///
/// Both channels are in memory — the app keeps no log files:
/// - Server channel: `MetricsStore.logLines` — the last 400 lines of
///   splash output captured while the app runs the server. A server the
///   app only *adopted* (started outside it) has no such log, so the
///   window says so instead of showing an empty box.
/// - App channel: `AppLog.shared.lines` — events the app's own actions
///   log.
///
/// View-local state lives in `LogsDialogState` rather than `@State`:
/// the app builds with plain swiftc, which can't expand SwiftUI's state
/// macros (same reason `DashboardTabSelection` was shared in the old
/// dashboard).
struct LogsDialogView: View {
    @ObservedObject var store: MetricsStore
    @ObservedObject private var appLog: AppLog
    @ObservedObject private var state: LogsDialogState

    init(store: MetricsStore) {
        self.store = store
        self.appLog = AppLog.shared
        self.state = LogsDialogState.shared
    }

    var body: some View {
        // Classify the channel's lines once per body evaluation: the
        // category label, the empty message and the row list all read the
        // same pass. The store republishes on every poll and every
        // captured line, and the old shape re-ran the full classification
        // (a regex match, lowercased() and ~6 contains scans per server
        // line, a DateFormatter pass per app line) once per subview that
        // touched it — up to three times per evaluation.
        let channelLines = self.channelLines
        let visibleLines = self.visibleLines(channelLines)
        return VStack(spacing: 8) {
            channelRow
            filterField
            categoryRow(visibleLineCount: visibleLines.count)
            logArea(channelLines: channelLines, visibleLines: visibleLines)
            actionsRow
        }
        .padding(12)
        // Wide enough for the longest lines ("Decode step costs of N lanes
        // as an earlier start measured them: …", ~155 chars) to fit on one
        // row at 11pt monospaced: wrapping mid-line is worse than a wide
        // window.
        .frame(width: 1100, height: 520)
    }

    // MARK: - State

    private final class LogsDialogState: ObservableObject {
        static let shared = LogsDialogState()

        enum Channel: Hashable {
            case app
            case server
        }

        enum Category: Hashable {
            case all
            case requests
            case warnings
            case memory
        }

        @Published var channel: Channel = .server
        @Published var filter = ""
        @Published var category: Category = .all
        /// Follow the tail: the newest line stays in view as the log
        /// grows. Default on — a log viewer that pauses on its own
        /// confuses more than it helps.
        @Published var follow = true

        private init() {}
    }

    /// One visible log line, from either channel.
    struct LogLine: Identifiable {
        let id: Int
        /// The clock's "HH:MM:SS" (splash 1.9.3's "YYYY-MM-DD " date is
        /// dropped), or nil when the line carries no timestamp.
        let time: String?
        /// The line without its leading timestamp (display and export).
        let text: String
        /// The original line, for searching (so a filter can also match
        /// a line's timestamp).
        let raw: String
        /// A warn- or error-severity line (the "Warnings & Errors"
        /// category).
        let isWarning: Bool
        /// An error-severity line, for the red tint (orange covers the
        /// warning-severity rest of `isWarning`).
        let isError: Bool
        let isRequest: Bool
        let isMemory: Bool

        /// Display/export form: the original line, or "time text".
        var formatted: String {
            time.map { "\($0) \(text)" } ?? text
        }
    }

    // MARK: - Controls

    private var channelRow: some View {
        HStack(spacing: 12) {
            Segments(
                titles: ["App", "Server"],
                tags: [LogsDialogState.Channel.app, .server],
                selection: $state.channel
            )
            .help("App: events logged by Splash Menu Bar itself. Server: the splash output the app captured while it ran the server.")
            Spacer()
        }
    }

    private var filterField: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            TextField("filter — e.g. error, fail, denied, 400", text: $state.filter)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
            if !state.filter.isEmpty {
                Button {
                    state.filter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
                .help("Clear the filter.")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
        .help("Hide lines that don't contain this text (case-insensitive).")
    }

    private func categoryRow(visibleLineCount: Int) -> some View {
        HStack(spacing: 12) {
            Segments(
                titles: [
                    "All",
                    "Requests",
                    "Warnings & Errors",
                    "Memory",
                ],
                tags: [
                    LogsDialogState.Category.all,
                    .requests,
                    .warnings,
                    .memory,
                ],
                selection: $state.category
            )
            .help("Narrow to one kind of line: requests, warnings and errors, or memory activity.")
            Spacer()
            Button {
                state.follow.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: state.follow ? "arrow.down.to.line" : "pause.circle")
                        .font(.system(size: 10))
                    Text(state.follow
                        ? String(format: String(localized: "Following tail · %lld lines"), visibleLineCount)
                        : String(format: String(localized: "Showing %lld lines"), visibleLineCount))
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            }
            .buttonStyle(.plain)
            .help("Keep the newest line in view as the log grows. Click to pause or resume following.")
        }
    }

    // MARK: - Log area

    /// The raw lines of the channel shown, oldest → newest.
    private var channelLines: [LogLine] {
        switch state.channel {
        case .server:
            // The buffer assigns each line a stable id at ingest (like
            // `AppLog.Line`), so the rows keep their ForEach identity
            // while the cap drops the oldest lines off the front.
            return store.logLines.map { LogLine.serverLine(id: $0.id, raw: $0.text) }
        case .app:
            return appLog.lines.map { line in
                LogLine(
                    id: line.id,
                    time: Self.timeFormatter.string(from: line.date),
                    text: line.text,
                    raw: line.text,
                    isWarning: line.level != .info,
                    isError: line.level == .error,
                    isRequest: false,
                    isMemory: false
                )
            }
        }
    }

    /// The channel's lines after the category and filter, oldest → newest.
    private func visibleLines(_ channel: [LogLine]) -> [LogLine] {
        channel.filter { line in
            switch state.category {
            case .all:
                break
            case .requests:
                if !line.isRequest { return false }
            case .warnings:
                if !line.isWarning { return false }
            case .memory:
                if !line.isMemory { return false }
            }
            if !state.filter.isEmpty,
               !line.raw.localizedCaseInsensitiveContains(state.filter) {
                return false
            }
            return true
        }
    }

    /// The channel's line count — follow-tail's scroll trigger.
    private var channelCount: Int {
        state.channel == .server ? store.logLines.count : appLog.lines.count
    }

    /// The empty-state message for the log area, or nil when lines show.
    private func emptyMessage(channel: [LogLine], visible: [LogLine]) -> String? {
        if state.channel == .server && store.isExternalServer {
            // The same limitation the flyout's request notifications
            // explain: an adopted server's output went to its own
            // terminal, not through the app.
            return "A server started outside the app has no log for the app to read."
        } else if channel.isEmpty {
            return "No output yet."
        } else if visible.isEmpty {
            return "No matching lines."
        }
        return nil
    }

    /// Structurally stable: the ScrollView is always present and only its
    /// content changes. Swapping the whole log area between an empty card
    /// and a scroll view (as a category crossing the empty boundary did)
    /// re-lays out the parent VStack, which transiently corrupted the
    /// segmented pickers above it.
    private func logArea(channelLines: [LogLine], visibleLines: [LogLine]) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if let message = emptyMessage(channel: channelLines, visible: visibleLines) {
                        Text(message)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            ForEach(visibleLines) { line in
                                lineRow(line)
                            }
                            Color.clear
                                .frame(height: 1)
                                .id(Self.bottomAnchor)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.25)))
            .onAppear {
                if state.follow {
                    proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
            .onChange(of: state.channel) { _ in followIfNeeded(proxy) }
            .onChange(of: state.category) { _ in followIfNeeded(proxy) }
            .onChange(of: state.filter) { _ in followIfNeeded(proxy) }
            .onChange(of: channelCount) { _ in followIfNeeded(proxy) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func lineRow(_ line: LogLine) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let time = line.time {
                Text(time)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Text(line.text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(lineColor(line))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)   // one stop per line, not per fragment
    }

    private func lineColor(_ line: LogLine) -> Color {
        if line.isError { return .red }
        if line.isWarning { return .orange }
        return .primary
    }

    private func followIfNeeded(_ proxy: ScrollViewProxy) {
        guard state.follow else { return }
        proxy.scrollTo(Self.bottomAnchor, anchor: .bottom)
    }

    private static let bottomAnchor = "logs-dialog-bottom"

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    // MARK: - Actions

    private var actionsRow: some View {
        HStack(spacing: 8) {
            Text(state.channel == .server
                ? String(localized: "The last 400 lines of splash output, captured while the app runs the server.")
                : String(localized: "Events logged by Splash Menu Bar itself."))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Spacer()
            Button("Copy filtered") { copyFiltered() }
                .help("Copy the lines currently shown (after the filter and category) to the clipboard.")
            Button("Export…") { export() }
                .help("Write the lines currently shown (after the filter and category) to a text file.")
        }
    }

    /// The filtered buffer in display form: each line with its timestamp.
    private func exportText(_ lines: [LogLine]) -> String {
        let texts = lines.map { $0.formatted }
        guard !texts.isEmpty else { return "" }
        return texts.joined(separator: "\n") + "\n"
    }

    private func copyFiltered() {
        let visible = visibleLines(channelLines)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(exportText(visible), forType: .string)
        AppLog.shared.log(String(
            format: String(localized: "Copied %lld filtered lines"),
            visible.count))
    }

    private func export() {
        let lines = visibleLines(channelLines)
        let text = exportText(lines)
        let count = lines.count
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "splash-menubar-logs.txt"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                AppLog.shared.log(String(
                    format: String(localized: "Exported %lld lines to %@"),
                    count, url.lastPathComponent))
            } catch {
                AppLog.shared.log(String(
                    format: String(localized: "Export failed: %@"),
                    error.localizedDescription), level: .error)
            }
        }
    }
}

// MARK: - Line classification

/// A small segmented control drawn in pure SwiftUI. The native
/// `.segmented` picker's NSSegmentedControl corrupts its own drawing on a
/// selection change — the first segment's label and the container box
/// vanish until some unrelated redraw happens (the next log poll in
/// practice, which is why the "All" tab appeared to come and go) — so
/// this dialog draws its own.
fileprivate struct Segments<T: Hashable>: View {
    let titles: [LocalizedStringKey]
    let tags: [T]
    @Binding var selection: T

    var body: some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { i in
                let tag = tags[i]
                Button {
                    selection = tag
                } label: {
                    Text(titles[i])
                        .font(.system(size: 12))
                        .foregroundColor(selection == tag ? .white : .primary)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 5)
                                .fill(selection == tag ? Color.accentColor : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == tag ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
    }
}

extension LogsDialogView.LogLine {
    /// Classify one raw server buffer line — timestamp prefix intact —
    /// into the display line the dialog renders: `LogTimestamp.split`
    /// feeds the Time column and the export form, the keyword scans feed
    /// the category filters. Internal so the server channel's data path
    /// is testable without a running UI.
    static func serverLine(id: Int, raw: String) -> LogsDialogView.LogLine {
        let (time, text) = LogTimestamp.split(raw)
        let lower = raw.lowercased()
        return LogsDialogView.LogLine(
            id: id,
            time: time,
            text: text,
            raw: raw,
            isWarning: lower.contains("warn")
                || lower.contains("error")
                || lower.contains("fatal")
                || lower.contains("crash"),
            isError: lower.contains("error")
                || lower.contains("fatal")
                || lower.contains("crash"),
            isRequest: isRequestLine(text),
            isMemory: lower.contains("memory")
                || lower.contains("evict")
                || lower.contains("pressure")
        )
    }

    /// The request-line shape `SplashParser` recognizes: at least two
    /// "·" segments, the first carrying a "Started"/"Done" kind — a bare
    /// "Started"/"Done" in splash 1.7+, "… request N Started"/"Done" in
    /// older versions (a "Ready …" first segment is a startup line,
    /// handled before the request branch).
    static func isRequestLine(_ text: String) -> Bool {
        let segments = text.components(separatedBy: "·")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard segments.count >= 2, let head = segments.first else { return false }
        let words = head.split(separator: " ").map(String.init)
        guard let kind = words.last, kind == "Started" || kind == "Done" else { return false }
        return !words.contains("Ready")
    }
}
