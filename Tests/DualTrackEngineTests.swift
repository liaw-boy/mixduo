import XCTest
@testable import BilingualBopomofoEngine

final class DualTrackEngineTests: XCTestCase {
    var engine: DualTrackEngine!

    override func setUp() {
        super.setUp()
        engine = DualTrackEngine()
    }

    private func typeKeys(_ keys: String) {
        for ch in keys {
            _ = engine.handleInput(char: ch)
        }
    }

    func testEnglishWordPredictionAndTabCompletion() {
        // 使用者想要打英文 development，打 deve + Tab
        typeKeys("deve")
        let predictions = engine.englishTrie.predict(prefix: engine.rawInputBuffer, maxCount: 1)
        XCTAssertEqual(predictions.first?.word, "development")

        // 按下 Tab 鍵
        let tabAction = engine.handleTab()
        XCTAssertNotNil(tabAction)
        XCTAssertEqual(tabAction?.type, .commitText("development "))
        XCTAssertEqual(engine.rawInputBuffer, "")
    }

    func testChineseToneTrigger() {
        // 使用者想要打中文「你」：s (ㄋ) + u (ㄧ) + 3 (ˇ)
        typeKeys("su3")
        XCTAssertEqual(engine.committedChineseSegments, ["你"])
        XCTAssertEqual(engine.rawInputBuffer, "")

        let enterAction = engine.handleEnter()
        XCTAssertEqual(enterAction?.type, .commitText("你"))
    }

    func testPureEnglishModeToggle() {
        engine.togglePureEnglishMode()
        XCTAssertEqual(engine.mode, .pureEnglish)

        let action = engine.handleInput(char: "a")
        XCTAssertEqual(action.type, .passThrough)
        XCTAssertEqual(engine.rawInputBuffer, "")

        engine.togglePureEnglishMode()
        XCTAssertEqual(engine.mode, .bilingual)
    }

    func testNumericAndDateDisambiguation() {
        // 5/4 原本在大千鍵盤會因 ㄓ (5) + ㄥ (/) + ˋ (4) = 正 而誤判
        typeKeys("5/4")
        XCTAssertEqual(engine.rawInputBuffer, "5/4")
        XCTAssertEqual(engine.committedChineseSegments.isEmpty, true)

        let enterAction = engine.handleEnter()
        XCTAssertEqual(enterAction?.type, .commitText("5/4"))
    }

    func testYearNumberDisambiguation() {
        // 1930 原本在 ZingIME 會因 ㄅ (1) + ㄞ (9) + ˇ (3) 變成「百」
        typeKeys("1930")
        XCTAssertEqual(engine.rawInputBuffer, "1930")
        XCTAssertEqual(engine.committedChineseSegments.isEmpty, true)
    }

    func testBackspaceBehavior() {
        typeKeys("cat")
        XCTAssertEqual(engine.rawInputBuffer, "cat")

        let action = engine.handleBackspace()
        XCTAssertEqual(engine.rawInputBuffer, "ca")
        XCTAssertEqual(action.type, .updateComposition)
    }

    // MARK: - Apple Silicon ANE AI 同音字自動校正測試

    func testANEHomophoneCorrection_ZaiVsZai_Keystrokes() {
        // 測試大千盲打整句：「想清楚再回答我」
        // 想 (vu;3) 清 (fu/ ) 楚 (tj3) ㄗㄞˋ (y94 -> 詞頻預設為「在」，但語境應修為「再」) 回 (cjo6) 答 (286) 我 (ji3)
        typeKeys("vu;3fu/ tj3y94cjo6286ji3")

        // 驗證組字區內的「在」已被 ANE AI 重讀機制靜默替換為「再」
        XCTAssertEqual(engine.committedChineseSegments.joined(), "想清楚再回答我")
    }

    func testANEHomophoneCorrection_DaiVsDai_SilentFlip() {
        // 測試「出門帶鑰匙」：
        // 詞庫預設 ㄉㄞˋ (294) 第一候選字為「戴」（如戴口罩）
        // 當打完「出(tj ) 門(ap6) 戴(294)」時，因為後面還沒打，暫時是「戴」
        typeKeys("tj ap6294")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "出門戴")

        // 接著繼續打「鑰(ul4) 匙(g3)」，AI 重讀整句發現受詞是「鑰匙」，自動將前面的「戴」翻轉為「帶」！
        typeKeys("ul4g3")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "出門帶鑰匙")
    }

    func testANEHomophoneCorrection_DeVsDe() {
        // 測試「跑得快」：
        // ㄉㄜ˙ (2k7) 詞頻第一是「的」（相差五個數量級）
        // 當打「跑(ql3) 的(2k7)」時先出「的」，接著打「快(dj94)」時自動翻轉為「跑得快」！
        typeKeys("ql32k7")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "跑的")

        typeKeys("dj94")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "跑得快")
    }

    func testANEHomophoneCorrection_PhraseLevelPairs() {
        // 測試雙字同音詞：「紀錄 vs 記錄」、「反應 vs 反映」、「自製 vs 自治」、「權利 vs 權力」
        // 1. 請記錄會議重點（初始誤選為「紀錄」，後文出現「會議重點」時自動翻轉為動詞「記錄」）
        engine.reset()
        engine.appendChinesePhrase(text: "請", reading: "ㄑㄧㄥˇ")
        engine.appendChinesePhrase(text: "紀錄", reading: "ㄐㄧˋㄌㄨˋ")
        engine.appendChinesePhrase(text: "會議重點", reading: "ㄏㄨㄟˋㄧˋㄓㄨㄥˋㄉㄧㄢˇ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "請記錄會議重點")

        // 2. 刷新大會紀錄（初始誤選為「記錄」，前文為「刷新大會」時自動翻轉為名詞「紀錄」）
        engine.reset()
        engine.appendChinesePhrase(text: "刷新大會", reading: "ㄕㄨㄚㄒㄧㄣㄉㄚˋㄏㄨㄟˋ")
        engine.appendChinesePhrase(text: "記錄", reading: "ㄐㄧˋㄌㄨˋ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "刷新大會紀錄")

        // 3. 結果反映了現實（初始誤選為「反應」，後文為「了現實」時自動翻轉為「反映」）
        engine.reset()
        engine.appendChinesePhrase(text: "結果", reading: "ㄐㄧㄝˊㄍㄨㄛˇ")
        engine.appendChinesePhrase(text: "反應", reading: "ㄈㄢˇㄧㄥˋ")
        engine.appendChinesePhrase(text: "了現實", reading: "ㄌㄜ˙ㄒㄧㄢˋㄕˊ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "結果反映了現實")

        // 4. 大學追求學術自治（初始誤選為「自製」，自動翻轉為「自治」）
        engine.reset()
        engine.appendChinesePhrase(text: "大學追求學術", reading: "ㄉㄚˋㄒㄩㄝˊㄓㄨㄟㄑㄧㄡˊㄒㄩㄝˊㄕㄨˋ")
        engine.appendChinesePhrase(text: "自製", reading: "ㄗˋㄓˋ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "大學追求學術自治")
    }
}
