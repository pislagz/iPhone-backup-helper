import XCTest
@testable import BackupCore

final class ProgressEstimatorTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    func testNoEstimateInTheFirst30Seconds() {
        var e = ProgressEstimator()
        for s in stride(from: 0.0, through: 29, by: 1) { e.add(fraction: s / 600, at: at(s)) }
        XCTAssertNil(e.remaining(at: at(29)))
    }

    func testSteadyProgressGivesAnAccurateEstimate() throws {
        var e = ProgressEstimator()
        for s in stride(from: 0.0, through: 40, by: 1) { e.add(fraction: s / 400, at: at(s)) } // 10 % in 40 s
        let remaining = try XCTUnwrap(e.remaining(at: at(40)))
        XCTAssertEqual(remaining, 360, accuracy: 10)
        XCTAssertEqual(ProgressEstimator.text(remaining: remaining), "about 6 min left")
    }

    func testBurstsAreSmoothed() throws {
        var e = ProgressEstimator()
        for s in stride(from: 0.0, through: 60, by: 1) { e.add(fraction: s / 1000, at: at(s)) }
        let before = try XCTUnwrap(e.remaining(at: at(60)))
        e.add(fraction: 0.06 + 0.05, at: at(61)) // a burst: 5 % in one second
        let after = try XCTUnwrap(e.remaining(at: at(61)))
        XCTAssertGreaterThan(after, before * 0.7, "one burst must not halve the estimate")
    }

    func testProgressNeverGoesBackwardsAndNothingMovingMeansNoEstimate() {
        var e = ProgressEstimator()
        e.add(fraction: 0.5, at: at(0))
        e.add(fraction: 0.4, at: at(10))
        XCTAssertEqual(e.fraction, 0.5)
        for s in stride(from: 11.0, through: 60, by: 1) { e.add(fraction: 0.5, at: at(s)) }
        XCTAssertNil(e.remaining(at: at(60)))
    }

    func testTexts() {
        XCTAssertEqual(ProgressEstimator.text(remaining: 20), "less than a minute left")
        XCTAssertEqual(ProgressEstimator.text(remaining: 59), "less than a minute left")
        XCTAssertEqual(ProgressEstimator.text(remaining: 90), "about 2 min left")
        XCTAssertEqual(ProgressEstimator.text(remaining: 3_000), "about 50 min left")
        XCTAssertEqual(ProgressEstimator.text(remaining: 5_700), "about 1 h 35 min left")
    }

    private func job(_ phase: BackupPhase, _ fraction: Double?, remaining: TimeInterval? = nil) -> BackupJob {
        BackupJob(udid: "u", deviceName: "n", phase: phase, fraction: fraction, message: "Connecting…", startedAt: t0, remaining: remaining)
    }

    func testRowText() {
        XCTAssertEqual(ProgressText.text(job: job(.transferring, 0.42)), "42%")
        XCTAssertEqual(ProgressText.text(job: job(.transferring, 0.42, remaining: 360)), "42% · about 6 min left")
        XCTAssertEqual(ProgressText.text(job: job(.waitingForPasscode, nil)), "Enter the passcode on your iPhone…")
        XCTAssertEqual(ProgressText.text(job: job(.waitingForPasscode, nil), deviceKind: "iPad"), "Enter the passcode on your iPad…")
        XCTAssertEqual(ProgressText.text(job: job(.connecting, nil)), "Connecting…")
    }
}
