import XCTest
@testable import MixduoEngine
@testable import MixduoIMK

final class SymbolMenuTests: XCTestCase {
    private func type(_ keys: String, into engine: DualTrackEngine) {
        for ch in keys { _ = engine.handleInput(char: ch) }
    }

    func testFirstPagesAreTheOriginalMenuInTheOriginalOrder() {
        let engine = DualTrackEngine()
        type("`", into: engine)
        XCTAssertEqual(engine.activeCandidates, [
            "，", "。", "、", "；", "：", "？", "！", "「」", "『』", "（）", "……", "—", "～", "・", "《》", "〈〉", "【】", "±",
            "×", "÷", "→", "←", "↑", "↓", "★", "☆", "✓",
        ])
        type(" 2", into: engine)
        XCTAssertEqual(engine.committedChineseSegments, ["……"])
        XCTAssertNil(engine.symbolCategoryName)
    }

    func testBacktickWalksTheCategoriesAndWrapsAround() {
        let engine = DualTrackEngine()
        var names: [String] = []
        for _ in PunctuationAndSymbolTable.symbolCategories {
            type("`", into: engine)
            names.append(engine.symbolCategoryName ?? "")
            XCTAssertEqual(engine.selectedCandidateIndex, 0)
        }
        XCTAssertEqual(names, ["常用", "標點", "括號", "數學與單位", "箭頭與圖形", "注音", "表情"])
        type("`", into: engine)
        XCTAssertEqual(engine.symbolCategoryName, "常用")
    }

    func testPickFromALaterCategoryIntoTheSentence() {
        let engine = DualTrackEngine()
        type("ji3", into: engine)
        type("``````` 1", into: engine)  // 表情, second page
        XCTAssertEqual(engine.committedChineseSegments, ["我", "👍"])
        type("```````1", into: engine)
        guard case .commitText(let text)? = engine.handleEnter()?.type else { return XCTFail("no commit") }
        XCTAssertEqual(text, "我👍😀")
    }

    func testEveryCategoryHasUniqueSingleSymbols() {
        for (name, symbols) in PunctuationAndSymbolTable.symbolCategories {
            XCTAssertEqual(Set(symbols).count, symbols.count, name)
            XCTAssertTrue(symbols.allSatisfy { (1...2).contains($0.count) }, name)
        }
    }

    func testAfterEscTheArrowListsHomophonesNotSymbols() {
        let engine = DualTrackEngine()
        type("ji3`", into: engine)
        _ = engine.handleEscape()
        _ = engine.handleDownArrow()
        XCTAssertNil(engine.symbolCategoryName)
        XCTAssertEqual(engine.selectingTargetIndex, 0)
        type("`", into: engine)
        XCTAssertEqual(engine.symbolCategoryName, "常用", "` from the candidate list opens the menu at its start")
    }

    func testAfterBackspaceTheArrowListsHomophonesNotSymbols() {
        let engine = DualTrackEngine()
        type("ji3ji3`", into: engine)
        _ = engine.handleBackspace()
        _ = engine.handleDownArrow()
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertNil(engine.symbolCategoryName)
    }

    private func punctuated(_ keys: [(Character, Bool)], halfWidth: Bool) -> String {
        let engine = DualTrackEngine()
        engine.halfWidthPunctuation = halfWidth
        type("ji3", into: engine)
        for (key, shift) in keys {
            if case .commitText(let text) = engine.handleInput(char: key, isShiftPressed: shift).type { return "sent " + text }
        }
        return engine.committedChineseSegments.joined()
    }

    func testHalfWidthPunctuationIsOptionalAndChangesNothingElse() {
        XCTAssertEqual(punctuated([("<", true), (":", true), ("(", true), (")", true), ("'", false), ("[", false)], halfWidth: false), "我，：（）、「")
        XCTAssertEqual(punctuated([("<", true), (":", true), ("(", true), (")", true), ("'", false), ("[", false)], halfWidth: true), "我,:()、「")
        for (key, full, half) in [(">", "我。", "我."), ("?", "我？", "我?"), ("!", "我！", "我!")] as [(Character, String, String)] {
            XCTAssertEqual(punctuated([(key, true)], halfWidth: false), "sent " + full)
            XCTAssertEqual(punctuated([(key, true)], halfWidth: true), "sent " + half, "a sentence still ends")
        }
    }

    func testSettingReachesTheEngineAndOlderDataLoads() throws {
        var settings = try JSONDecoder().decode(MixduoSettings.self, from: Data(#"{"autoPairBrackets":true}"#.utf8))
        XCTAssertTrue(settings.autoPairBrackets && !settings.halfWidthPunctuation)
        settings.halfWidthPunctuation = true
        let engine = DualTrackEngine()
        settings.apply(to: engine, shiftDetector: ShiftTapDetector(policy: .off), floatingController: FloatingCandidateController())
        XCTAssertTrue(engine.halfWidthPunctuation)
    }
}
