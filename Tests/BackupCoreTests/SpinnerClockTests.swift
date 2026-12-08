import XCTest
@testable import BackupCore

final class SpinnerClockTests: XCTestCase {
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

    func testFrameFollowsTheWallClockInQuarterSeconds() {
        XCTAssertEqual(SpinnerClock.frame(at: at(0)), 0)
        XCTAssertEqual(SpinnerClock.frame(at: at(0.249)), 0)
        XCTAssertEqual(SpinnerClock.frame(at: at(0.25)), 1)
        XCTAssertEqual(SpinnerClock.frame(at: at(1.75)), 7)
        XCTAssertEqual(SpinnerClock.frame(at: at(2.0)), 0, "wraps after 8 frames")
        XCTAssertEqual(SpinnerClock.frame(at: at(1_000_000.6)), SpinnerClock.frame(at: at(1_000_000.7)))
    }

    func testEveryoneAskingAtTheSameMomentGetsTheSameFrame() {
        let moment = at(123_456.37)
        XCTAssertEqual(SpinnerClock.frame(at: moment), SpinnerClock.frame(at: moment.addingTimeInterval(0.01)))
    }

    func testDatesBeforeTheReferenceDateStayInRange() {
        for t in stride(from: -10.0, to: 0.0, by: 0.13) {
            let frame = SpinnerClock.frame(at: at(t))
            XCTAssertTrue((0..<SpinnerClock.frames).contains(frame))
        }
    }

    func testNextTickIsTheNextBoundary() {
        XCTAssertEqual(SpinnerClock.nextTick(after: at(0.1)), at(0.25))
        XCTAssertEqual(SpinnerClock.nextTick(after: at(0.25)), at(0.5))
    }
}
