import XCTest
@testable import BilingualBopomofoEngine

final class TraditionalIMEMechanicsTests: XCTestCase {
    private func typeKeys(_ keys: String, into engine: DualTrackEngine) -> EngineAction? {
        var lastAction: EngineAction?
        for ch in keys {
            lastAction = engine.handleInput(char: ch)
        }
        return lastAction
    }

    func testInCompositionCursorNavigationAndMidSentenceCandidateReplacement() {
        let engine = DualTrackEngine()
        // 輸入「測試輸入法」：hk4 g4 gj bj4 z83
        _ = typeKeys("hk4g4gj bj4z83", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試輸入法")
        XCTAssertEqual(engine.cursorIndex, 5)

        // 使用 ← 游標往左移 3 格，將游標停在「試」（index 1，即 cursorIndex = 2）後面
        _ = engine.handleLeftArrow()
        _ = engine.handleLeftArrow()
        _ = engine.handleLeftArrow()
        XCTAssertEqual(engine.cursorIndex, 2)

        // 按 ↓ 開啟「試」（ㄕˋ）的選字模式
        let downAction = engine.handleDownArrow()
        XCTAssertNotNil(downAction)
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertEqual(engine.selectingTargetIndex, 1)

        // 確認「事」或「是」在候選清單中，並手動選取「是」替換中間第 2 個字，而後方的「輸入法」保持完整
        if let shiIndex = engine.activeCandidates.firstIndex(of: "是") {
            _ = engine.selectCandidateByIndex(shiIndex, exitSelectingMode: true)
        }
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測是輸入法")
        XCTAssertEqual(engine.mode, .bilingual)
    }

    func testMultiPageCandidatePaginationWithSpaceKey() {
        let engine = DualTrackEngine()
        // 輸入「ㄕˋ」(g4)，同音字超過 25 個，必分多頁（每頁 9 字）
        _ = typeKeys("g4", into: engine)
        XCTAssertGreaterThan(engine.activeCandidates.count, 18)
        XCTAssertGreaterThanOrEqual(engine.totalCandidatePages, 3)

        // 按 ↓ 進入選字模式
        _ = engine.enterCandidateSelectingMode()
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertEqual(engine.candidatePageIndex, 0)

        // 在選字模式中按空白鍵 Space -> 翻到第 2 頁 (pageIndex == 1, selectedCandidateIndex == 9)
        let page2Action = engine.handleInput(char: " ")
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertEqual(engine.candidatePageIndex, 1)
        XCTAssertEqual(engine.selectedCandidateIndex, 9)
        XCTAssertEqual(page2Action.displayText, engine.activeCandidates[9])

        // 在第 2 頁按數字鍵 "2" -> 選取第 2 頁第 2 個字 (global index = 10) 並退出選字模式
        let expectedChar = engine.activeCandidates[10]
        let pickAction = engine.handleInput(char: "2")
        XCTAssertEqual(engine.mode, .bilingual)
        XCTAssertEqual(pickAction.displayText, expectedChar)
    }

    func testHomeRowASDFGHJKLCandidateSelection() {
        let engine = DualTrackEngine()
        engine.useHomeRowSelectionKeys = true
        _ = typeKeys("g4", into: engine)
        _ = engine.enterCandidateSelectingMode()
        XCTAssertEqual(engine.mode, .candidateSelecting)

        // 按 'd' 對應第 3 順位候選字 (index 2)
        let expected = engine.activeCandidates[2]
        let action = engine.handleInput(char: "d")
        XCTAssertEqual(engine.mode, .bilingual)
        XCTAssertEqual(action.displayText, expected)
    }

    func testFullWidthChinesePunctuationAndSentenceEndingAutoCommit() {
        let engine = DualTrackEngine()
        // 輸入「測試」
        _ = typeKeys("hk4g4", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試")

        // Shift + , -> 全形逗號「，」（留在組字區不強制上屏）
        let commaAction = engine.handleInput(char: ",", isShiftPressed: true)
        XCTAssertEqual(commaAction.displayText, "測試，")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試，")

        // 輸入「開始」(d9 g3)
        _ = typeKeys("d9 g3", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試，開始")

        // Shift + . -> 全形句號「。」（句尾標點自動觸發整句上屏！）
        let periodAction = engine.handleInput(char: ".", isShiftPressed: true)
        XCTAssertEqual(periodAction.type, .commitText("測試，開始。"))
        XCTAssertTrue(engine.committedChineseSegments.isEmpty)
    }

    func testCornerBracketsAndBacktickSymbolPalette() {
        let engine = DualTrackEngine()
        // 按 [ 與 ] 直接輸入「 與 」
        _ = engine.handleInput(char: "[")
        _ = typeKeys("hk4g4", into: engine)
        _ = engine.handleInput(char: "]")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "「測試」")

        // 按反引號 ` 開啟 27 個常用標點符號表，並翻到第 2 頁選第 1 個符號「（）」
        let paletteAction = engine.handleInput(char: "`")
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertEqual(paletteAction.chineseCandidates.count, 27)

        _ = engine.handleInput(char: " ") // 翻到第 2 頁
        XCTAssertEqual(engine.candidatePageIndex, 1)
        let symbolAction = engine.handleInput(char: "1") // 選第 2 頁第 1 個：「（）」
        XCTAssertEqual(symbolAction.displayText, "「測試」（）")
    }

    func testThreeLevelHierarchicalEscapeBehavior() {
        let engine = DualTrackEngine()
        _ = typeKeys("hk4g4", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試")

        // 1. 進入選字模式後按 Esc -> 只關掉選字模式，保留「測試」
        _ = engine.enterCandidateSelectingMode()
        XCTAssertEqual(engine.mode, .candidateSelecting)
        let esc1 = engine.handleEscape()
        XCTAssertEqual(engine.mode, .bilingual)
        XCTAssertEqual(esc1?.displayText, "測試")

        // 2. 接著打一半未完成注音 "g" (ㄕ)，按 Esc -> 只清除未完成的 "g"，保留「測試」
        _ = engine.handleInput(char: "g")
        XCTAssertFalse(engine.rawInputBuffer.isEmpty)
        let esc2 = engine.handleEscape()
        XCTAssertTrue(engine.rawInputBuffer.isEmpty)
        XCTAssertEqual(esc2?.displayText, "測試")

        // 3. 再按一次 Esc -> 清空整個組字緩衝區
        let esc3 = engine.handleEscape()
        XCTAssertEqual(esc3?.displayText, "")
        XCTAssertTrue(engine.committedChineseSegments.isEmpty)
    }

    func testShiftArrowInlineCustomPhraseMarking() {
        let engine = DualTrackEngine()
        // 輸入「測試沙盒」：hk4 g4 g8 ck6
        _ = typeKeys("hk4g4g8 ck6", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試沙盒")

        // 按住 Shift + ← 兩次圈選最後兩個字「沙盒」
        _ = engine.handleLeftArrow(isShiftPressed: true)
        _ = engine.handleLeftArrow(isShiftPressed: true)
        XCTAssertEqual(engine.selectionRange, 2..<4)

        // 按 Enter 確認圈詞 -> 自動把「沙盒」(ㄕㄚㄏㄜˊ) 加入 CustomPhraseManager，且句子仍留在組字區
        let enterAction = engine.handleEnter()
        XCTAssertNotNil(enterAction)
        XCTAssertEqual(engine.lastAddedCustomPhrase, "沙盒")
        XCTAssertNil(engine.selectionRange)
        XCTAssertTrue(engine.customPhraseManager.lookupChinesePhrases(reading: "ㄕㄚㄏㄜˊ").contains("沙盒"))
    }
}
