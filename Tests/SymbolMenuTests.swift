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

    private func composed(_ keys: String, _ setUp: (DualTrackEngine) -> Void = { _ in }) -> String {
        let engine = DualTrackEngine()
        setUp(engine)
        type(keys, into: engine)
        return engine.committedChineseSegments.joined() + engine.rawInputBuffer
    }

    func testTypedKeysBecomeSymbols() {
        for (keys, symbol) in [("->", "→"), ("=>", "⇒"), ("<->", "↔"), ("<- ", "←"), ("<=", "≤"), ("+-", "±"), ("~=", "≈"),
                               ("...", "……"), ("-- ", "—"), ("(r)", "®"), ("(tm)", "™")] {
            XCTAssertEqual(composed(keys), symbol, keys)
            XCTAssertEqual(composed("ji3" + keys + "ji3"), "我" + symbol + "我", keys)
        }
        XCTAssertEqual(composed("(c)"), "©")
    }

    func testKeysThatMeanSomethingElseStayWhatTheyWere() {
        XCTAssertEqual(composed("ji3<-6"), "我，而")
        XCTAssertEqual(composed("ji3(c)"), "我（c)", "option (c) in a Chinese sentence is no copyright sign")
        for keys in ["ptr->x", "git->x", "list=>x", "Kevin->", "ji3hello->"] {
            XCTAssertEqual(composed(keys), composed(keys) { $0.symbolShortcuts = false }, keys)
        }
        XCTAssertEqual(composed("5->"), "5->")
        XCTAssertEqual(composed("--help"), "--help")
        XCTAssertEqual(composed("...") { $0.halfWidthPunctuation = true }, "...")
        XCTAssertEqual(composed("->") { $0.symbolShortcuts = false }, "->")
        let engine = DualTrackEngine()
        engine.setPureEnglishMode(true)
        for key in "->" { guard case .passThrough = engine.handleInput(char: key).type else { return XCTFail("changed in pure English") } }
    }

    func testDownOnATypedSymbolGivesTheKeysBack() {
        for (keys, symbol) in [("->", "→"), ("=>", "⇒"), ("<->", "↔"), ("<=", "≤"), ("...", "……"), ("(c)", "©"), ("(r)", "®"), ("(tm)", "™")] {
            let engine = DualTrackEngine()
            type(keys, into: engine)
            _ = engine.handleDownArrow()
            XCTAssertEqual(engine.activeCandidates.prefix(2), [symbol, keys], keys)
            type("2", into: engine)
            XCTAssertEqual(engine.committedChineseSegments, [keys])
        }
        XCTAssertTrue(PunctuationAndSymbolTable.variants(of: "1/2")?.contains("½") == true)
    }

    func testBackspaceAfterATypedSymbolRemovesAllOfIt() {
        let engine = DualTrackEngine()
        type("ji3<->", into: engine)
        _ = engine.handleBackspace()
        XCTAssertEqual(engine.committedChineseSegments, ["我"])
        XCTAssertEqual(engine.rawInputBuffer, "")
    }

    func testOptionSymbolsJoinTheSentence() {
        let engine = DualTrackEngine()
        XCTAssertNil(engine.insertSymbol("≠"), "nothing is being typed: the app takes the key itself")
        type("ji3", into: engine)
        XCTAssertNotNil(engine.insertSymbol("≠"))
        for ignored in ["", "\u{F702}", "\u{A0}", "a"] { XCTAssertNil(engine.insertSymbol(ignored)) }
        XCTAssertEqual(engine.committedChineseSegments, ["我", "≠"])
        type("j", into: engine)
        XCTAssertNil(engine.insertSymbol("≠"), "unfinished keys")
    }

    func testSymbolShortcutsSettingIsOnForOlderSettingsAndReachesTheEngine() throws {
        var settings = try JSONDecoder().decode(MixduoSettings.self, from: Data(#"{"autoPairBrackets":true}"#.utf8))
        XCTAssertTrue(settings.symbolShortcuts)
        settings.symbolShortcuts = false
        let engine = DualTrackEngine()
        settings.apply(to: engine, shiftDetector: ShiftTapDetector(policy: .off), floatingController: FloatingCandidateController())
        XCTAssertFalse(engine.symbolShortcuts)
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
