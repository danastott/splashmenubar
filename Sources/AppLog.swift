import Combine
import Foundation

/// In-memory buffer of events the app itself has done, shown in the
/// Logs dialog as the "App" channel. Action handlers elsewhere
/// call `AppLog.shared.log(...)` (e.g. "Copied endpoint", "Freed
/// memory", "Restart requested") and the dialog renders the buffer.
///
/// Like `MetricsStore.logLines`, the buffer is in memory only and drops
/// the oldest lines at the cap — persistent logging is deferred. Mutate
/// on the main thread only, like `MetricsStore` (the action handlers run
/// there).
final class AppLog: ObservableObject {
    static let shared = AppLog()

    enum Level {
        case info
        case warning
        case error
    }

    struct Line: Identifiable {
        /// Globally increasing, so `ForEach` identity stays stable while
        /// the oldest lines are dropped off the front.
        let id: Int
        let date: Date
        let text: String
        let level: Level
    }

    /// The cap, in lines; the oldest are dropped past it (the same shape
    /// as `MetricsStore.logLines`, which keeps the last 400).
    static let cap = 1_000

    @Published private(set) var lines: [Line] = []

    private var nextID = 1

    private init() {}

    /// Records one event. Call from the main thread; the buffer publishes
    /// to the Logs tab's App channel.
    func log(_ text: String, level: Level = .info) {
        lines.append(Line(id: nextID, date: Date(), text: text, level: level))
        nextID += 1
        if lines.count > Self.cap {
            lines.removeFirst(lines.count - Self.cap)
        }
    }
}
