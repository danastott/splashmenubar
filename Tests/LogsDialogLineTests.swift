import XCTest
@testable import SplashMenuBar

/// The Logs dialog's server-channel seam: `LogsDialogView.LogLine.
/// serverLine(id:raw:)` classifies one raw buffer line (timestamp prefix
/// intact) into the display line the dialog renders, and `LogTimestamp`
/// owns the timestamp-prefix regex the store (crash lines,
/// lastOutputLine) and the dialog (render, export) both go through.
final class LogsDialogLineTests: XCTestCase {

    // MARK: - M13: timestamps survive ingest and split at render

    func testServerLineSplitsTimestampForTheTimeColumn() {
        let line = LogsDialogView.LogLine.serverLine(
            id: 7, raw: "12:34:56 Warning: disk nearly full")
        XCTAssertEqual(line.id, 7)
        XCTAssertEqual(line.time, "12:34:56", "the Time column's data path")
        XCTAssertEqual(line.text, "Warning: disk nearly full")
        XCTAssertEqual(line.raw, "12:34:56 Warning: disk nearly full",
                       "the filter matches the whole original line")
        XCTAssertEqual(line.formatted, "12:34:56 Warning: disk nearly full",
                       "copy/export carries the timestamp")
        XCTAssertTrue(line.isWarning)
    }

    func testServerLineWithoutTimestampHasNilTime() {
        let line = LogsDialogView.LogLine.serverLine(id: 1, raw: "plain output line")
        XCTAssertNil(line.time)
        XCTAssertEqual(line.text, "plain output line")
        XCTAssertEqual(line.raw, "plain output line")
        XCTAssertEqual(line.formatted, "plain output line")
    }

    func testLogTimestampSplitShape() {
        // The prefix must be followed by a space: a time-shaped body
        // without the separator is not a timestamp.
        XCTAssertEqual(LogTimestamp.split("09:05:03 hello").time, "09:05:03")
        XCTAssertNil(LogTimestamp.split("hello").time)
        XCTAssertNil(LogTimestamp.split("12:34:56hello").time)
        XCTAssertEqual(LogTimestamp.split("12:34:56hello").text, "12:34:56hello")
    }

    /// splash 1.9.3 prefixes lines with "YYYY-MM-DD HH:MM:SS "; the date
    /// is dropped so the Time column keeps showing the clock, and both
    /// formats strip through the one pattern.
    func testLogTimestampSplitDropsThe193Date() {
        XCTAssertEqual(LogTimestamp.split("2026-12-25 23:59:59 Done · request 1").time,
                       "23:59:59")
        XCTAssertEqual(LogTimestamp.split("2026-12-25 23:59:59 Done · request 1").text,
                       "Done · request 1")
        // The clock-only form is unchanged.
        XCTAssertEqual(LogTimestamp.split("23:59:59 Done · request 1").time, "23:59:59")
        XCTAssertEqual(LogTimestamp.split("23:59:59 Done · request 1").text,
                       "Done · request 1")
    }

    /// A date with no clock, a clock with no separating space, and a
    /// date-shaped pair later in the line are not a leading timestamp.
    func testLogTimestampSplitRejectsPartialTimestamps() {
        for line in ["2026-12-25 hello", "2026-12-25 23:59:59hello", "12:34:56hello",
                     "Done · 2026-12-25 23:59:59", "started 12:34:56 ago"] {
            XCTAssertNil(LogTimestamp.split(line).time, "\(line) is not a prefix")
            XCTAssertEqual(LogTimestamp.split(line).text, line)
        }
    }

    /// The dialog's data path on a splash 1.9.3 line: the Time column
    /// shows the clock, the row carries the stripped text, and the
    /// request classification still fires.
    func testServerLineOn193RequestLine() {
        let line = LogsDialogView.LogLine.serverLine(
            id: 9,
            raw: "2026-12-25 23:59:59 Done \u{B7} request 1 \u{B7} input 13 \u{B7} cached 0 "
                + "\u{B7} output 1 \u{B7} TTFT 0.4s \u{B7} 2.5 tok/s")
        XCTAssertEqual(line.time, "23:59:59")
        XCTAssertEqual(line.text,
                       "Done \u{B7} request 1 \u{B7} input 13 \u{B7} cached 0 "
                           + "\u{B7} output 1 \u{B7} TTFT 0.4s \u{B7} 2.5 tok/s")
        XCTAssertTrue(line.isRequest)
    }

    func testStoreKeepsServerLinesRawWithTimestamps() {
        // The buffer no longer strips at ingest — the dialog owns the
        // split — while lastOutputLine keeps its prefix-free form (the
        // startup card shows elapsed time itself).
        let store = MetricsStore()
        store.handle(line: "12:34:56 Warning: disk nearly full")
        store.handle(line: "plain line without a prefix")
        XCTAssertEqual(store.logLines.map(\.text),
                       ["12:34:56 Warning: disk nearly full",
                        "plain line without a prefix"])
        XCTAssertEqual(store.lastOutputLine, "plain line without a prefix")
    }

    func testCrashLinesStayPrefixFree() {
        // The crash card carries the timing itself: its lines stay as
        // they always were — no "HH:MM:SS " prefix.
        let store = MetricsStore()
        store.handle(line: "12:34:56 Traceback (most recent call last):")
        store.handle(line: "12:34:56 ValueError: bad token")
        XCTAssertEqual(store.crashLines,
                       ["Traceback (most recent call last):",
                        "ValueError: bad token"])
    }

    // MARK: - M12: classification and identity across the overflow

    func testServerLineClassifiesCategories() {
        func classify(_ raw: String) -> LogsDialogView.LogLine {
            LogsDialogView.LogLine.serverLine(id: 1, raw: raw)
        }
        XCTAssertTrue(classify("12:00:00 WARNING: something odd").isWarning)
        XCTAssertTrue(classify("12:00:00 error: engine fell back").isError)
        XCTAssertTrue(classify("12:00:00 metal crash report").isError)
        XCTAssertTrue(classify("12:00:00 memory pressure rising").isMemory)
        XCTAssertTrue(classify("12:00:00 evicting 12 blocks").isMemory)
        XCTAssertFalse(classify("12:00:00 plain output line").isWarning)
        XCTAssertFalse(classify("12:00:00 plain output line").isMemory)
    }

    func testServerLineRequestShape() {
        // A Done line classifies as a request with the timestamp split
        // off first; a Ready line is a startup line, not a request.
        let done = LogsDialogView.LogLine.serverLine(
            id: 2,
            raw: "12:00:30 Done \u{B7} request 7 \u{B7} input 1200 \u{B7} output 2000 \u{B7} TTFT 0.31s \u{B7} 80 tok/s")
        XCTAssertTrue(done.isRequest)
        XCTAssertEqual(done.time, "12:00:30")
        let ready = LogsDialogView.LogLine.serverLine(
            id: 3,
            raw: "12:00:01 Ready \u{B7} Qwen \u{B7} context 256K \u{B7} http://127.0.0.1:8081")
        XCTAssertFalse(ready.isRequest)
    }

    func testServerLinesKeepIdentityAndClassificationAcrossOverflow() {
        // The buffer caps at 400 and drops the oldest off the front; the
        // dialog's server channel maps the survivors through serverLine —
        // ids and classification both survive the overflow.
        let store = MetricsStore()
        for i in 0..<450 {
            store.handle(line: "12:00:00 plain output line \(i)")
        }
        let classified = store.logLines.map {
            LogsDialogView.LogLine.serverLine(id: $0.id, raw: $0.text)
        }
        XCTAssertEqual(classified.count, 400)
        // Ids pass through from ingest: the first 50 lines were dropped,
        // and the survivors kept their original ids.
        XCTAssertEqual(classified.map(\.id), Array(51...450))
        let newest = classified.last!
        XCTAssertEqual(newest.id, 450)
        XCTAssertEqual(newest.raw, "12:00:00 plain output line 449")
        XCTAssertEqual(newest.time, "12:00:00")
        XCTAssertEqual(newest.text, "plain output line 449")
    }
}
