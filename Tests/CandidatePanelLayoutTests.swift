import XCTest
@testable import MixduoEngine
@testable import MixduoIMK

final class CandidatePanelLayoutTests: XCTestCase {
    private typealias Screen = CandidatePanelPlacement.Screen
    private let main = Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visible: CGRect(x: 0, y: 70, width: 1440, height: 805))
    private let left = Screen(frame: CGRect(x: -1920, y: -200, width: 1920, height: 1080), visible: CGRect(x: -1920, y: -200, width: 1920, height: 1055))
    private let size = CGSize(width: 400, height: 40)

    private func place(_ x: CGFloat, _ y: CGFloat, size: CGSize? = nil, lineHeight: CGFloat = 18) -> CGRect {
        CandidatePanelPlacement.frame(size: size ?? self.size, caret: CGRect(x: x, y: y, width: 1, height: lineHeight),
                                      current: .zero, screens: [main, left])
    }

    func testBelowTheCaretWhenThereIsRoom() {
        XCTAssertEqual(place(500, 500), CGRect(x: 500, y: 454, width: 400, height: 40))
    }

    func testStaysInsideTheVisibleAreaOnEveryEdge() {
        for (x, y) in [(1430.0, 500.0), (0, 500), (500, 72), (500, 899), (1440, 900), (0, 0), (-1920, -200), (-1, 879), (-5, 300)] {
            let frame = place(x, y)
            let visible = x < 0 ? left.visible : main.visible
            XCTAssertTrue(visible.contains(frame), "caret (\(x), \(y)) gave \(frame)")
        }
    }

    func testAboveTheLineNearTheBottomEvenWithLargeText() {
        XCTAssertEqual(place(500, 80).minY, 104)
        XCTAssertGreaterThanOrEqual(place(500, 80, lineHeight: 60).minY, 140, "must not cover the line being typed")
    }

    func testOversizedWindowIsCutToTheScreen() {
        let frame = place(900, 500, size: CGSize(width: 5000, height: 2000))
        XCTAssertTrue(main.visible.contains(frame), "\(frame)")
    }

    func testUnusableCaretStillLandsOnAScreen() {
        for caret in [CGRect(x: 1e9, y: -1e9, width: 1, height: 18), CGRect(x: CGFloat.nan, y: 5, width: 1, height: 18), nil] {
            let frame = CandidatePanelPlacement.frame(size: size, caret: caret, current: CGPoint(x: 300, y: 300), screens: [main, left])
            XCTAssertTrue(main.visible.contains(frame), "\(frame)")
        }
    }

    func testNoCaretKeepsThePosition() {
        let unplaced = CandidatePanelPlacement.frame(size: size, caret: nil, current: nil, screens: [main, left])
        XCTAssertEqual(unplaced.midX, main.visible.midX, accuracy: 1)
        XCTAssertTrue(main.visible.contains(unplaced))
        let frame = CandidatePanelPlacement.frame(size: size, caret: nil, current: CGPoint(x: 300, y: 300), screens: [main])
        XCTAssertEqual(frame.origin, CGPoint(x: 300, y: 300))
    }

    func testLabelsAreTheKeysThatPick() {
        for homeRow in [false, true] {
            var style = CandidateStyle()
            style.homeRowKeys = homeRow
            for position in 0..<DualTrackEngine.candidatePageSize {
                let label = style.keyLabel(at: position)
                XCTAssertEqual(PunctuationAndSymbolTable.candidateIndex(for: Character(label), enableHomeRow: homeRow), position, label)
            }
        }
        var style = CandidateStyle()
        style.homeRowKeys = true
        XCTAssertEqual(style.keyLabel(at: 0), "a")
        XCTAssertEqual(PunctuationAndSymbolTable.homeRowCandidateIndex(for: "L"), 8)
    }

    func testClickPicksLikeTheNumberKeyAndIgnoresAChangedList() {
        let engine = DualTrackEngine()
        for ch in "g4" { _ = engine.handleInput(char: ch) }  // 是
        let shown = engine.activeCandidates
        XCTAssertNil(engine.selectClickedCandidate(at: 2, showing: shown[2]), "the list is not open")
        _ = engine.handleDownArrow()
        XCTAssertNil(engine.selectClickedCandidate(at: 2, showing: "不在"))
        XCTAssertNil(engine.selectClickedCandidate(at: 9999, showing: "是"))
        let third = engine.activeCandidates[2]
        XCTAssertNotNil(engine.selectClickedCandidate(at: 2, showing: third))
        XCTAssertEqual(engine.committedChineseSegments.joined(), third)
        XCTAssertEqual(engine.mode, .bilingual)
    }
}
