import CoreGraphics
import XCTest
@testable import BackupCore

final class MenuBarIconVisibilityTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    private let notch: ClosedRange<CGFloat> = 656...856

    func testNormalVisible() {
        let o = MenuBarIconObservation(
            hasWindow: true, itemFrame: CGRect(x: 1200, y: 960, width: 24, height: 22),
            screenFrame: screen, notchGap: notch)
        XCTAssertEqual(MenuBarIconVisibility.evaluate(o), .visible)
    }

    func testNoNotchScreenIgnoresGap() {
        let o = MenuBarIconObservation(
            hasWindow: true, itemFrame: CGRect(x: 700, y: 960, width: 24, height: 22), screenFrame: screen)
        XCTAssertEqual(MenuBarIconVisibility.evaluate(o), .visible)
    }

    func testNilWindowIsHidden() {
        XCTAssertTrue(MenuBarIconVisibility.evaluate(MenuBarIconObservation(hasWindow: false)).isHidden)
    }

    func testNotVisibleItemIsHidden() {
        let o = MenuBarIconObservation(
            hasWindow: true, itemVisible: false, itemFrame: CGRect(x: 1200, y: 960, width: 24, height: 22),
            screenFrame: screen)
        XCTAssertTrue(MenuBarIconVisibility.evaluate(o).isHidden)
    }

    func testOccludedIsHidden() {
        let o = MenuBarIconObservation(
            hasWindow: true, occlusionVisible: false, itemFrame: CGRect(x: 1200, y: 960, width: 24, height: 22),
            screenFrame: screen)
        XCTAssertTrue(MenuBarIconVisibility.evaluate(o).isHidden)
    }

    func testFullyOffScreenIsHidden() {
        for x in [CGFloat(-3000), -24, 1600] {
            let o = MenuBarIconObservation(
                hasWindow: true, itemFrame: CGRect(x: x, y: 960, width: 24, height: 22), screenFrame: screen)
            XCTAssertTrue(MenuBarIconVisibility.evaluate(o).isHidden, "x=\(x)")
        }
    }

    func testWindowOnNoScreenIsHidden() {
        let o = MenuBarIconObservation(
            hasWindow: true, itemFrame: CGRect(x: 1200, y: 960, width: 24, height: 22), screenFrame: nil)
        XCTAssertTrue(MenuBarIconVisibility.evaluate(o).isHidden)
    }

    func testPartlyUnderNotchIsHidden() {
        let o = MenuBarIconObservation(
            hasWindow: true, itemFrame: CGRect(x: 640, y: 960, width: 24, height: 22),
            screenFrame: screen, notchGap: notch)
        guard case .hidden(let reasons) = MenuBarIconVisibility.evaluate(o) else { return XCTFail() }
        XCTAssertTrue(reasons.contains("frame overlaps the notch"))
    }

    func testRightNextToNotchIsVisible() {
        let left = MenuBarIconObservation(
            hasWindow: true, itemFrame: CGRect(x: 632, y: 960, width: 24, height: 22),
            screenFrame: screen, notchGap: notch)
        let right = MenuBarIconObservation(
            hasWindow: true, itemFrame: CGRect(x: 856, y: 960, width: 24, height: 22),
            screenFrame: screen, notchGap: notch)
        XCTAssertEqual(MenuBarIconVisibility.evaluate(left), .visible)
        XCTAssertEqual(MenuBarIconVisibility.evaluate(right), .visible)
    }

    func testStateHelpers() {
        XCTAssertFalse(MenuBarIconState.unknown.isHidden)
        XCTAssertFalse(MenuBarIconState.visible.isHidden)
    }
}
