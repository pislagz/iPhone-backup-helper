import XCTest
@testable import BackupCore

final class ReminderPlannerTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Warsaw")!
        return c
    }()
    private let t0 = Date(timeIntervalSince1970: 1_796_000_000)

    private func passcode(_ udid: String = "A", attempt: Double = 0, automatic: Bool = true) -> Reminder {
        Reminder(kind: .passcode(automatic: automatic), udid: udid, text: "pass \(udid)", key: "p|\(udid)|\(attempt)")
    }
    private func trust(_ udid: String = "A") -> Reminder {
        Reminder(kind: .trust, udid: udid, text: "trust \(udid)", key: "t|\(udid)")
    }
    private func blocked(_ udid: String = "A", _ reason: RuleEngine.BlockReason = .battery) -> Reminder {
        Reminder(kind: .blocked(reason), udid: udid, text: "block \(udid)", key: "b|\(udid)|\(reason.rawValue)")
    }
    private func planner(_ ledger: DailyReminderLedger = DailyReminderLedger(fileURL: nil)) -> ReminderPlanner {
        ReminderPlanner(ledger: ledger, calendar: calendar)
    }
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }

    func testPasscodeShowsHidesAfter30sAndComesBackOnTheNextAttempt() {
        var p = planner()
        XCTAssertEqual(p.update(now: at(0), reminders: [passcode(attempt: 1)], suppressed: false), .show(text: "pass A", udid: "A"))
        XCTAssertNil(p.update(now: at(10), reminders: [passcode(attempt: 1)], suppressed: false))
        XCTAssertEqual(p.hideDeadline, at(30))
        XCTAssertEqual(p.update(now: at(30), reminders: [passcode(attempt: 1)], suppressed: false), .hide)
        XCTAssertNil(p.update(now: at(120), reminders: [passcode(attempt: 1)], suppressed: false), "same attempt: not again")
        // The retry (3 min later) is a new attempt.
        XCTAssertEqual(p.update(now: at(180), reminders: [passcode(attempt: 2)], suppressed: false), .show(text: "pass A", udid: "A"))
    }

    func testClosesAtOnceWhenTheBackupStartsOrTheDeviceDisappears() {
        var p = planner()
        _ = p.update(now: at(0), reminders: [passcode()], suppressed: false)
        XCTAssertEqual(p.update(now: at(5), reminders: [], suppressed: false), .hide)
        XCTAssertFalse(p.isShowing)
    }

    func testSuppressedHidesAndConsumesNothing() {
        var p = planner()
        XCTAssertNil(p.update(now: at(0), reminders: [passcode()], suppressed: true))
        // Unsuppressed within the same attempt: shown now.
        XCTAssertNotNil(p.update(now: at(10), reminders: [passcode()], suppressed: false))
        XCTAssertEqual(p.update(now: at(12), reminders: [passcode()], suppressed: true), .hide)
    }

    func testOnlyOneMessageAtATimeWithPriority() {
        var p = planner()
        XCTAssertEqual(p.update(now: at(0), reminders: [blocked("B"), trust("T")], suppressed: false), .show(text: "trust T", udid: "T"))
        XCTAssertNil(p.update(now: at(1), reminders: [blocked("B"), trust("T")], suppressed: false), "blocked waits")
        // A passcode request replaces the trust message.
        XCTAssertEqual(
            p.update(now: at(2), reminders: [passcode("P"), blocked("B"), trust("T")], suppressed: false),
            .show(text: "pass P", udid: "P"))
        // Passcode done: the lower ones are not shown again at once (trust waits for its repeat).
        XCTAssertEqual(p.update(now: at(3), reminders: [blocked("B"), trust("T")], suppressed: false), .show(text: "block B", udid: "B"))
    }

    func testTrustRepeatsEveryThreeMinutesWhileNeeded() {
        var p = planner()
        XCTAssertNotNil(p.update(now: at(0), reminders: [trust()], suppressed: false))
        XCTAssertEqual(p.update(now: at(30), reminders: [trust()], suppressed: false), .hide)
        XCTAssertNil(p.update(now: at(100), reminders: [trust()], suppressed: false))
        XCTAssertNotNil(p.update(now: at(180), reminders: [trust()], suppressed: false))
    }

    func testBlockedReasonOncePerDayPerDevice() {
        let ledger = DailyReminderLedger(fileURL: nil)
        var p = planner(ledger)
        XCTAssertNotNil(p.update(now: at(0), reminders: [blocked("A"), blocked("B")], suppressed: false))
        XCTAssertEqual(p.update(now: at(30), reminders: [blocked("A"), blocked("B")], suppressed: false),
                       .show(text: "block B", udid: "B"), "the other device has its own once-a-day message")
        XCTAssertEqual(p.update(now: at(60), reminders: [blocked("A"), blocked("B")], suppressed: false), .hide)
        XCTAssertNil(p.update(now: at(600), reminders: [blocked("A"), blocked("B")], suppressed: false))
        // Next day: again.
        XCTAssertNotNil(p.update(now: at(86_400), reminders: [blocked("A")], suppressed: false))
    }

    func testBlockedReminderSurvivesARelaunchWithoutRepeating() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("reminders.json")
        var first = planner(DailyReminderLedger(fileURL: file))
        XCTAssertNotNil(first.update(now: at(0), reminders: [blocked()], suppressed: false))
        var second = planner(DailyReminderLedger(fileURL: file))
        XCTAssertNil(second.update(now: at(60), reminders: [blocked()], suppressed: false))
        XCTAssertNotNil(second.update(now: at(86_400), reminders: [blocked()], suppressed: false))
    }

    func testSuppressedBlockedReminderIsNotUsedUp() {
        var p = planner()
        XCTAssertNil(p.update(now: at(0), reminders: [blocked()], suppressed: true))
        XCTAssertNotNil(p.update(now: at(60), reminders: [blocked()], suppressed: false))
    }

    func testDifferentReasonsOnTheSameDeviceAreSeparate() {
        var p = planner()
        XCTAssertNotNil(p.update(now: at(0), reminders: [blocked("A", .battery)], suppressed: false))
        XCTAssertEqual(p.update(now: at(40), reminders: [blocked("A", .diskSpace)], suppressed: false),
                       .show(text: "block A", udid: "A"))
    }

    func testDismissAfterClick() {
        var p = planner()
        _ = p.update(now: at(0), reminders: [passcode()], suppressed: false)
        p.dismiss()
        XCTAssertFalse(p.isShowing)
        XCTAssertNil(p.update(now: at(1), reminders: [passcode()], suppressed: false), "not re-shown for the same attempt")
    }
}
