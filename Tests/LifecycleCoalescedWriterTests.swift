import XCTest
@testable import SplashMenuBar

/// The pinned flyout's drag coalescing: a burst of move events must
/// produce one write after the last one — not one per move event — and a
/// flush (the flyout closing) must write a pending burst immediately.
final class CoalescedWriterTests: XCTestCase {
    func testEventsWithinTheDelayDoNotWrite() {
        var writes = 0
        let writer = CoalescedWriter(delay: 5) { writes += 1 }
        for _ in 0..<10 { writer.event() }
        XCTAssertTrue(writer.pending)
        // The long delay keeps the timer from firing under any load; a
        // drag's burst must not write before it elapses.
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(writes, 0)
    }

    func testBurstCoalescesToASingleWriteAfterTheDelay() {
        var writes = 0
        let writer = CoalescedWriter(delay: 0.05) { writes += 1 }
        for _ in 0..<10 { writer.event() }
        // Generously past the delay: the whole burst wrote exactly once.
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        XCTAssertEqual(writes, 1)
        XCTAssertFalse(writer.pending)
    }

    func testFlushWritesAPendingBurstImmediately() {
        var writes = 0
        let writer = CoalescedWriter(delay: 5) { writes += 1 }
        writer.event()
        writer.event()
        writer.flush()
        XCTAssertEqual(writes, 1)
        XCTAssertFalse(writer.pending)
        // The cancelled timer never fires: no second write.
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(writes, 1)
    }

    func testFlushBetweenBurstsDoesNothing() {
        var writes = 0
        let writer = CoalescedWriter(delay: 0.05) { writes += 1 }
        writer.flush()
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(writes, 0)
        XCTAssertFalse(writer.pending)
    }

    func testSuccessiveBurstsWriteSeparately() {
        var writes = 0
        let writer = CoalescedWriter(delay: 0.05) { writes += 1 }
        writer.event()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(writes, 1)
        writer.event()
        writer.event()
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(writes, 2)
    }
}
