import XCTest
@testable import BackupCore

final class SpinnerClockTests: XCTestCase {
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

    func testAngleIsContinuousAndTurnsOnceASecond() {
        XCTAssertEqual(SpinnerClock.period, 1)
        XCTAssertEqual(SpinnerClock.angle(at: at(0)), 0, accuracy: 1e-9)
        XCTAssertEqual(SpinnerClock.angle(at: at(0.25)), 90, accuracy: 1e-9)
        XCTAssertEqual(SpinnerClock.angle(at: at(0.5)), 180, accuracy: 1e-9)
        XCTAssertEqual(SpinnerClock.angle(at: at(0.999)), 359.64, accuracy: 1e-6)
        XCTAssertEqual(SpinnerClock.angle(at: at(7.0)), 0, accuracy: 1e-9, "wraps every second")
        XCTAssertEqual(SpinnerClock.angle(at: at(7.1)), SpinnerClock.angle(at: at(0.1)), accuracy: 1e-6)
    }

    func testPhaseIsTheAngleAsAFractionOfATurn() {
        XCTAssertEqual(SpinnerClock.phase(at: at(12.75)), 0.75, accuracy: 1e-9)
    }

    func testEveryoneAskingAtTheSameMomentGetsTheSameAngle() {
        let moment = at(123_456.37)
        XCTAssertEqual(SpinnerClock.angle(at: moment), SpinnerClock.angle(at: moment))
    }

    func testDatesBeforeTheReferenceDateStayInRange() {
        for t in stride(from: -10.0, to: 0.0, by: 0.13) {
            let angle = SpinnerClock.angle(at: at(t))
            XCTAssertTrue(angle >= 0 && angle < 360, "\(t) -> \(angle)")
        }
        XCTAssertEqual(SpinnerClock.phase(at: at(-0.25)), 0.75, accuracy: 1e-9)
    }
}
