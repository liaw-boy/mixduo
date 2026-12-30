import XCTest
@testable import MixduoEngine

/// Candidate window behaves like Apple Zhuyin: browsing never changes the text, Enter or a number picks, Esc cancels.
final class CandidateWindowTests: XCTestCase {
    private func typed(_ keys: String) -> DualTrackEngine {
        let engine = DualTrackEngine()
        for ch in keys { _ = engine.handleInput(char: ch) }
        return engine
    }

    func testDownArrowHighlightsWhatIsShownAndDoesNotChangeIt() {
        let engine = typed("hk4g4")  // 測試
        _ = engine.handleDownArrow()
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertEqual(engine.activeCandidates[engine.selectedCandidateIndex], "測試", "the shown word is highlighted")
        XCTAssertEqual(engine.activeCandidates.first, "測試", "whole words come before single characters")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試")
    }

    func testBrowsingKeepsTextAndEscCancels() {
        let engine = typed("hk4g4")
        _ = engine.handleDownArrow()
        _ = engine.handleDownArrow()
        _ = engine.handleRightArrow()
        _ = engine.nextCandidatePage()
        _ = engine.previousCandidatePage()
        _ = engine.handleUpArrow()
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試")
        _ = engine.handleEscape()
        XCTAssertEqual(engine.mode, .bilingual)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試")
    }

    func testEnterPicksTheHighlightedCandidateThenSecondEnterCommits() {
        let engine = typed("ji3ul4")  // 我要
        _ = engine.handleDownArrow()
        let single = try! XCTUnwrap(engine.activeCandidates.firstIndex(of: "藥"))
        for _ in 0..<(single - engine.selectedCandidateIndex) { _ = engine.handleDownArrow() }
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我要", "not applied while browsing")
        _ = engine.handleEnter()
        XCTAssertEqual(engine.mode, .bilingual)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我藥")
        guard let action = engine.handleEnter(), case .commitText(let text) = action.type else { return XCTFail("second Enter commits") }
        XCTAssertEqual(text, "我藥")
    }

    func testNumberKeyPicksOnCurrentPage() {
        let engine = typed("g4")  // 是
        _ = engine.handleDownArrow()
        let third = engine.activeCandidates[2]
        _ = engine.handleInput(char: "3")
        XCTAssertEqual(engine.mode, .bilingual)
        XCTAssertEqual(engine.committedChineseSegments.joined(), third)
    }
}

/// Enter always commits; unfinished bopomofo is dropped instead of leaking its key letters.
final class EnterKeyTests: XCTestCase {
    private func run(_ keys: String) -> String { MixedTypingEvalTests.run(keys) }

    func testUnfinishedBopomofoIsDroppedOnEnter() {
        XCTAssertEqual(run("ji3e"), "我")     // ㄍ
        XCTAssertEqual(run("ji3ej"), "我")    // ㄍㄨ
        XCTAssertEqual(run("ji3."), "我")     // ㄡ
        XCTAssertEqual(run("ji"), "")         // ㄨㄛ alone: nothing to send
    }

    func testEnglishAndNumbersStillCommitOnEnter() {
        XCTAssertEqual(run("hel"), "hel")
        XCTAssertEqual(run("hello"), "hello")
        XCTAssertEqual(run("ji3hel"), "我 hel")
        XCTAssertEqual(run("ok"), "ok")
        XCTAssertEqual(run("123"), "123")
        XCTAssertEqual(run("5"), "5")
        XCTAssertEqual(run("capslock"), "capslock")
    }

    func testEnterWithOnlyAFragmentIsConsumedNotPassedToTheApp() {
        let engine = DualTrackEngine()
        _ = engine.handleInput(char: "j")
        let action = engine.handleEnter()
        XCTAssertNotNil(action, "nil would let the app receive a newline")
        XCTAssertTrue(engine.rawInputBuffer.isEmpty)
    }
}

/// Ctrl+Enter commits the readings.
final class BopomofoCommitTests: XCTestCase {
    private func run(_ keys: String) -> String? {
        let engine = DualTrackEngine()
        for ch in keys { _ = engine.handleInput(char: ch) }
        guard case .commitText(let text)? = engine.handleBopomofoCommit()?.type else { return nil }
        XCTAssertTrue(engine.rawInputBuffer.isEmpty && engine.committedChineseSegments.isEmpty)
        return text
    }

    func testReadingsAreCommittedInsteadOfCharacters() {
        XCTAssertEqual(run("ji394"), "ㄨㄛˇ ㄞˋ")
        XCTAssertEqual(run("hk4g4"), "ㄘㄜˋ ㄕˋ")
        XCTAssertEqual(run("rup wu0 "), "ㄐㄧㄣ ㄊㄧㄢ", "the first tone has no mark")
    }

    func testUnresolvedKeysBecomeTheirSymbolsInTypedOrder() {
        XCTAssertEqual(run("1"), "ㄅ")
        XCTAssertEqual(run("1qa"), "ㄅㄆㄇ")
        XCTAssertEqual(run("ji3e"), "ㄨㄛˇ ㄍ")
        XCTAssertEqual(run("ji31q"), "ㄨㄛˇ ㄅㄆ")
    }

    func testNumbersEnglishAndSnippetTriggersStayAsTyped() {
        XCTAssertEqual(run("ji325 e"), "ㄨㄛˇ 25 ㄍ")
        XCTAssertEqual(run("~~mail"), "~~mail")
        XCTAssertEqual(run("ji3184187"), "ㄨㄛˇ ㄅㄚˋ ㄅㄚ˙")
        let engine = DualTrackEngine()
        for ch in "ji3" { _ = engine.handleInput(char: ch) }
        _ = engine.handleInput(char: "M", isShiftPressed: true)
        for ch in "ac" { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.handleBopomofoCommit()?.type, .commitText("ㄨㄛˇ Mac"))
    }

    func testNothingComposedLeavesTheKeyToTheApp() { XCTAssertNil(run("")) }
}

/// Focus changes and mode switches end the composition through flushComposition.
final class FlushCompositionTests: XCTestCase {
    func testFlushCommitsEvenWithCandidateWindowOpen() {
        let engine = DualTrackEngine()
        for ch in "hk4g4" { _ = engine.handleInput(char: ch) }
        _ = engine.handleDownArrow()
        XCTAssertEqual(engine.flushComposition(), "測試")
        XCTAssertEqual(engine.mode, .bilingual)
        XCTAssertTrue(engine.committedChineseSegments.isEmpty)
    }

    func testFlushOfOnlyAFragmentReturnsEmptyTextSoMarkedTextIsCleared() {
        let engine = DualTrackEngine()
        _ = engine.handleInput(char: "e")
        XCTAssertEqual(engine.flushComposition(), "")
        XCTAssertNil(engine.flushComposition(), "nothing left")
    }

    func testFlushClosesASymbolMenuOpenedWithNothingComposed() {
        let engine = DualTrackEngine()
        _ = engine.handleInput(char: "`")
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertNil(engine.flushComposition())
        XCTAssertEqual(engine.mode, .bilingual)
        _ = engine.handleInput(char: "5")
        XCTAssertEqual(engine.rawInputBuffer, "5", "typed, not picked from a list nobody sees")
    }

    func testSelectionWithReadinglessSegmentIsNotSavedAsPhrase() {
        let engine = DualTrackEngine(customPhraseManager: CustomPhraseManager())
        for ch in "hk4" { _ = engine.handleInput(char: ch) }
        _ = engine.handleInput(char: "`")            // symbol palette
        _ = engine.selectCandidateByIndex(0)          // inserts a symbol, which has no reading
        for ch in "g4" { _ = engine.handleInput(char: ch) }
        XCTAssertTrue(engine.committedReadings.contains(""), "symbol is a reading-less segment: \(engine.committedChineseSegments)")
        for _ in 0..<engine.committedChineseSegments.count { _ = engine.handleLeftArrow(isShiftPressed: true) }
        XCTAssertNil(engine.addSelectionAsPhrase())
    }
}
