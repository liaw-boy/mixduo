import XCTest
@testable import MixduoEngine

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
        // Paging only moves the highlight; the composition keeps its character until one is picked.
        XCTAssertEqual(page2Action.displayText, "是")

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
        // 輸入「測試開始」：hk4 g4 d9 g3
        _ = typeKeys("hk4g4d9 g3", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試開始")

        // 按住 Shift + ← 兩次圈選最後兩個字「開始」
        _ = engine.handleLeftArrow(isShiftPressed: true)
        _ = engine.handleLeftArrow(isShiftPressed: true)
        XCTAssertEqual(engine.selectionRange, 2..<4)

        // 按 Shift+Enter 確認圈詞 -> 把「開始」(ㄎㄞㄕˇ) 加入 CustomPhraseManager，且句子仍留在組字區
        let addAction = engine.addSelectionAsPhrase()
        XCTAssertNotNil(addAction)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試開始")
        XCTAssertEqual(engine.lastAddedCustomPhrase, "開始")
        XCTAssertNil(engine.selectionRange)
        XCTAssertTrue(engine.customPhraseManager.lookupChinesePhrases(reading: "ㄎㄞㄕˇ").contains("開始"))

        // Plain Enter with a selection commits the text instead of silently adding a phrase.
        _ = engine.handleLeftArrow(isShiftPressed: true)
        guard let enter = engine.handleEnter(), case .commitText(let text) = enter.type else { return XCTFail("Enter must commit") }
        XCTAssertEqual(text, "測試開始")
    }

    func testInlineDisplayTextHasNoBracketsOrParens() {
        let engine = DualTrackEngine()
        let bopoAction = typeKeys("su", into: engine)
        XCTAssertEqual(bopoAction?.displayText, "ㄋㄧ")

        engine.reset()
        let mixedBopoAction = typeKeys("ji3su", into: engine)
        XCTAssertEqual(mixedBopoAction?.displayText, "我ㄋㄧ")

        engine.reset()
        let englishAction = typeKeys("hel", into: engine)
        XCTAssertEqual(englishAction?.displayText, "hel")
        XCTAssertNotNil(englishAction?.englishPrediction)

        let afterBackspace = engine.handleBackspace()
        XCTAssertEqual(afterBackspace.displayText, "he")

        engine.reset()
        let mixedEnglishAction = typeKeys("ji3hel", into: engine)
        XCTAssertEqual(mixedEnglishAction?.displayText, "我hel")

        let enterAction = engine.handleEnter()
        XCTAssertEqual(enterAction?.type, .commitText("我 hel"))
    }

    func testSymbolPaletteAndPunctuationEdgeCases() {
        let engine = DualTrackEngine()

        // 1. 反引號 ` 呼叫 27 個符號表，按數字鍵 3 選取「、」
        let paletteAction = engine.handleInput(char: "`")
        XCTAssertEqual(paletteAction.chineseCandidates.count, 27)
        XCTAssertEqual(engine.mode, .candidateSelecting)
        let picked = engine.handleInput(char: "3")
        XCTAssertEqual(picked.displayText, "、")
        XCTAssertEqual(engine.mode, .bilingual)

        // 2. Ctrl+; -> 全形「；」、Shift+; -> 「：」
        engine.reset()
        _ = typeKeys("ji3", into: engine) // 我
        let semi = engine.handleInput(char: ";", isCtrlPressed: true)
        XCTAssertEqual(semi.displayText, "我；")
        let colon = engine.handleInput(char: ":", isShiftPressed: true)
        XCTAssertEqual(colon.displayText, "我；：")

        // 3. 有中文前文時 ( 自動轉全形「（」；無中文前文時保留半形「(」
        let fullParen = engine.handleInput(char: "(", isShiftPressed: true)
        XCTAssertTrue(fullParen.displayText.contains("（"))

        engine.reset()
        let halfParen = engine.handleInput(char: "(", isShiftPressed: true)
        XCTAssertTrue(halfParen.displayText.contains("("))
        XCTAssertFalse(halfParen.displayText.contains("（"))

        // 4. 連續 Backspace 刪空組字區後狀態完全歸零
        _ = typeKeys("ji3su3", into: engine) // 我你
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我你")
        _ = engine.handleBackspace()
        let cleared = engine.handleBackspace()
        XCTAssertEqual(cleared.displayText, "")
        XCTAssertTrue(engine.committedChineseSegments.isEmpty)
        XCTAssertTrue(engine.rawInputBuffer.isEmpty)
    }

    func testShiftUppercaseEnglishAndAllKeyMechanics() {
        let engine = DualTrackEngine()

        // 按住 Shift + A 打大寫英文：不轉注音，直接進入英文組字
        let capA = engine.handleInput(char: "A", isShiftPressed: true)
        XCTAssertEqual(capA.displayText, "A")
        XCTAssertEqual(engine.currentSyllable, "")

        // 接著打小寫 pple -> 顯示完整 "Apple"
        let apple = typeKeys("pple", into: engine)
        XCTAssertEqual(apple?.displayText, "Apple")

        // 按 Enter 直接送出 "Apple"
        let committed = engine.handleEnter()
        XCTAssertEqual(committed?.type, .commitText("Apple"))

        // 中英混打：先打中文「我」，再按 Shift+M 打 "Mac" + 空白送出
        _ = typeKeys("ji3", into: engine)
        _ = engine.handleInput(char: "M", isShiftPressed: true)
        let mac = typeKeys("ac ", into: engine)
        XCTAssertEqual(mac?.type, .commitText("我 Mac "))
    }

    func testSymbolPaletteNavigationAndEnterSelection() {
        let engine = DualTrackEngine()
        _ = typeKeys("ji3", into: engine) // 我
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我")

        // 按 ` 開啟 27 符號表，此時不該覆蓋前面的「我」
        let palette = engine.handleInput(char: "`")
        XCTAssertEqual(palette.chineseCandidates.count, 27)
        XCTAssertEqual(engine.mode, .candidateSelecting)

        // 按 ↓ 移動到第 2 個符號「。」並按 Enter 插入「我。」
        _ = engine.handleDownArrow()
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我")
        XCTAssertEqual(engine.selectedCandidateIndex, 1)

        let enterSym = engine.handleEnter()
        XCTAssertEqual(enterSym?.displayText, "我。")
        XCTAssertEqual(engine.mode, .bilingual)

        // 再按 ` + Space 翻到第 2 頁第 1 個「（）」，按 Enter 插入
        _ = engine.handleInput(char: "`")
        _ = engine.handleInput(char: " ")
        XCTAssertEqual(engine.selectedCandidateIndex, 9)
        let enterPage2 = engine.handleEnter()
        XCTAssertEqual(enterPage2?.displayText, "我。（）")
    }

    func testDownArrowOnASymbolOffersTheOtherSymbolsOfItsKey() {
        let engine = DualTrackEngine()
        for ch in "ji3[" { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我「")
        _ = engine.handleDownArrow()
        XCTAssertEqual(engine.mode, .candidateSelecting)
        XCTAssertEqual(Array(engine.activeCandidates.prefix(3)), ["「", "『", "["])
        _ = engine.selectCandidateInCurrentPage(2)   // key 3
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我[")
        XCTAssertEqual(engine.handleEnter()?.type, .commitText("我["))
    }

    func testSpaceOpensCandidatesLikeDownArrowWhenEnabled() {
        let engine = DualTrackEngine()
        for ch in "ji3ul4 " { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.mode, .bilingual, "off by default: space sent the text")

        let zhuyin = DualTrackEngine()
        zhuyin.spaceOpensCandidates = true
        for ch in "ji3ul4" { _ = zhuyin.handleInput(char: ch) }
        _ = zhuyin.handleInput(char: " ")
        XCTAssertEqual(zhuyin.mode, .candidateSelecting)
        XCTAssertEqual(zhuyin.committedChineseSegments.joined(), "我要")
        _ = zhuyin.handleInput(char: " ")                       // next page, as in macOS Zhuyin
        XCTAssertEqual(zhuyin.mode, .candidateSelecting)
        _ = zhuyin.handleEscape()
        for ch in "rup " { _ = zhuyin.handleInput(char: ch) }   // with bopomofo pending, space is still the first tone
        XCTAssertEqual(zhuyin.committedChineseSegments.count, 3)
        XCTAssertEqual(zhuyin.mode, .bilingual)
    }

    func testDownArrowOffersTheKeysAsEnglishWhenTheyWereReadAsChinese() throws {
        let engine = DualTrackEngine()
        engine.habitLearner.clearEnglishUsage()
        for ch in "ji3ul4ui " { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我要唷")
        _ = engine.handleDownArrow()
        let english = try XCTUnwrap(engine.activeCandidates.firstIndex(of: "UI"))
        XCTAssertEqual(english, engine.selectedCandidateIndex + 1, "right after the shown character; Enter keeps 唷")
        _ = engine.selectCandidateByIndex(english)
        XCTAssertEqual(engine.committedChineseSegments, ["我", "要", "UI"])
        guard case .commitText(let text)? = engine.handleEnter()?.type else { return XCTFail() }
        XCTAssertEqual(text, "我要 UI")

        // Turned back twice, the keys are English from then on.
        for ch in "ui " { _ = engine.handleInput(char: ch) }
        _ = engine.handleDownArrow()
        _ = engine.selectCandidateByIndex(try XCTUnwrap(engine.activeCandidates.firstIndex(of: "UI")))
        _ = engine.handleEnter()
        var sent = ""
        for ch in "ji3ul4ui " { if case .commitText(let t) = engine.handleInput(char: ch).type { sent += t } }
        XCTAssertEqual(sent.trimmingCharacters(in: .whitespaces), "我要 UI")
    }

    func testDownArrowOffersNoEnglishForOrdinarySyllablesOrAfterAnEdit() {
        let engine = DualTrackEngine()
        for ch in "su " { _ = engine.handleInput(char: ch) }      // not a word
        _ = engine.handleDownArrow()
        XCTAssertFalse(engine.activeCandidates.contains("su"))
        _ = engine.handleEscape()
        for ch in "ji3ul4ui " { _ = engine.handleInput(char: ch) }
        _ = engine.handleBackspace()                                // the run is no longer what was typed
        for ch in "ui " { _ = engine.handleInput(char: ch) }
        _ = engine.handleLeftArrow()
        _ = engine.handleDownArrow()                                // not on the last character
        XCTAssertFalse(engine.activeCandidates.contains("UI"))
    }

    func testEnglishAlternativeSurvivesADeletedKeyAndSpaceOpeningCandidates() {
        let engine = DualTrackEngine()
        for ch in "uik" { _ = engine.handleInput(char: ch) }
        _ = engine.handleBackspace()                       // uik → ui, then space
        _ = engine.handleInput(char: " ")
        _ = engine.handleDownArrow()
        XCTAssertTrue(engine.activeCandidates.contains("UI"))

        let spaceSelect = DualTrackEngine()
        spaceSelect.spaceOpensCandidates = true
        for ch in "ui  " { _ = spaceSelect.handleInput(char: ch) }  // the second space opens the candidates
        XCTAssertEqual(spaceSelect.mode, .candidateSelecting)
        XCTAssertTrue(spaceSelect.activeCandidates.contains("UI"))
    }

    /// Keys typed but not finished must never vanish on ↓ (the app used to get ↓ and drop them).
    func testDownArrowAndEnterKeepUnfinishedKeys() {
        func keys(_ typed: String, then finish: (DualTrackEngine) -> String?) -> String {
            let engine = DualTrackEngine()
            var sent = ""
            for ch in typed { if case .commitText(let t) = engine.handleInput(char: ch).type { sent += t } }
            return sent + (finish(engine) ?? "") + "|" + engine.committedChineseSegments.joined() + engine.rawInputBuffer
        }
        let enter: (DualTrackEngine) -> String? = { if case .commitText(let t)? = $0.handleEnter()?.type { return t }; return nil }
        let down: (DualTrackEngine) -> String? = { _ = $0.handleDownArrow(); return nil }
        XCTAssertEqual(keys("ji3ul48w", then: enter), "我要他|")          // ㄚㄊ typed final first = ㄊㄚ
        XCTAssertEqual(keys("ji3ul4ui", then: down), "|我要唷")           // settled, its candidates open (UI among them)
        XCTAssertEqual(keys("ji3ul48w", then: down), "|我要他")
        XCTAssertEqual(keys("ji3ul4git", then: down), "|我要git")         // not a syllable: kept as typed
        XCTAssertEqual(keys("ji3ul48w ", then: { _ in nil }), "|我要他")
        XCTAssertEqual(AdversarialEvalTests.run("a938ek7"), "買 8 個")    // a real number stays one
    }
}
