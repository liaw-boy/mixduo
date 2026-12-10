import XCTest
@testable import MixduoEngine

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

    func testHomophoneRerankerWithoutOpinionKeepsComposedWord() {
        // ㄧˇ 屬於混淆組 [已, 以]；評分器沒意見時不可蓋掉整句組字選出的「以」
        for (keys, expected) in [("nji3u3", "所以"), ("dk3u3", "可以"), ("vu04y94", "現在")] {
            engine.reset()
            typeKeys(keys)
            XCTAssertEqual(engine.committedChineseSegments.joined(), expected, keys)
        }
    }

    func testSpaceAfterEnglishWordMidSentenceCommitsEnglish() {
        // 我的 github：中文打到一半直接打英文單字再按空白，不用 Tab（單字須在英文詞庫內）
        typeKeys("ji3")          // 我
        XCTAssertFalse(engine.committedChineseSegments.isEmpty)
        typeKeys("github")
        let action = engine.handleInput(char: " ")
        guard case .commitText(let text) = action.type else {
            return XCTFail("expected commit, got \(action.type)")
        }
        XCTAssertTrue(text.hasSuffix("GitHub "), text)
        XCTAssertFalse(text.hasPrefix("github"), "Chinese prefix must be kept: \(text)")
        XCTAssertTrue(engine.rawInputBuffer.isEmpty && engine.committedChineseSegments.isEmpty)
    }

    func testSpaceOnValidBopomofoStaysChinese() {
        // su + 空白 = ㄋㄧ 一聲，有效注音時仍出中文
        typeKeys("su")
        let action = engine.handleInput(char: " ")
        XCTAssertEqual(action.type, .updateComposition)
        XCTAssertEqual(engine.committedChineseSegments.count, 1)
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
        // Without following context the composer's pick stands (no forced confusion-set default).
        XCTAssertTrue(engine.committedChineseSegments.joined().hasPrefix("出門"))

        // 接著繼續打「鑰(ul4) 匙(g3)」，AI 重讀整句發現受詞是「鑰匙」，自動將前面的「戴」翻轉為「帶」！
        typeKeys("ul4g3")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "出門帶鑰匙")
    }

    func testANEHomophoneCorrection_DeVsDe() {
        // 測試「跑得快」：
        // ㄉㄜ˙ (2k7) 詞頻第一是「的」（相差五個數量級）
        // 「跑得」是詞庫詞，組字器直接選它；沒有後文時不能被「的」的弱預設分改掉（同 記得、覺得）
        typeKeys("ql32k7")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "跑得")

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

    func testANEHomophoneCorrection_DiDeBu() {
        // 1. 「地」：副詞（慢慢地走、高興地笑、認真地完成）
        engine.reset()
        engine.appendChinesePhrase(text: "他慢慢", reading: "ㄊㄚㄇㄢˋㄇㄢˋ")
        engine.appendChinesePhrase(text: "的", reading: "ㄉㄜ˙")
        engine.appendChinesePhrase(text: "走回家", reading: "ㄗㄡˇㄏㄨㄟˊㄐㄧㄚ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "他慢慢地走回家")

        engine.reset()
        engine.appendChinesePhrase(text: "他高興", reading: "ㄊㄚㄍㄠㄒㄧㄥˋ")
        engine.appendChinesePhrase(text: "的", reading: "ㄉㄜ˙")
        engine.appendChinesePhrase(text: "笑了", reading: "ㄒㄧㄠˋㄌㄜ˙")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "他高興地笑了")

        engine.reset()
        engine.appendChinesePhrase(text: "認真", reading: "ㄖㄣˋㄓㄣ")
        engine.appendChinesePhrase(text: "的", reading: "ㄉㄜ˙")
        engine.appendChinesePhrase(text: "完成", reading: "ㄨㄢˊㄔㄥˊ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "認真地完成")

        // 2. 「得」+「不」（睡得不太好）
        engine.reset()
        engine.appendChinesePhrase(text: "睡", reading: "ㄕㄨㄟˋ")
        engine.appendChinesePhrase(text: "的", reading: "ㄉㄜ˙")
        engine.appendChinesePhrase(text: "不太好", reading: "ㄅㄨˊㄊㄞˋㄏㄠˇ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "睡得不太好")

        // 3. 「部」vs「不」（這部手機很好用）
        engine.reset()
        engine.appendChinesePhrase(text: "這", reading: "ㄓㄜˋ")
        engine.appendChinesePhrase(text: "不", reading: "ㄅㄨˋ")
        engine.appendChinesePhrase(text: "手機很好用", reading: "ㄕㄡˇㄐㄧㄏㄣˇㄏㄠˇㄩㄥˋ")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "這部手機很好用")

        // 4. 「現在測試」不可被「測試」的「試」誤翻為「現再測試」
        engine.reset()
        typeKeys("vu04y94hk4g4")
        XCTAssertEqual(engine.committedChineseSegments.joined(), "現在測試")
    }
}

final class EnglishWordListTests: XCTestCase {
    private func type(_ keys: String, into engine: DualTrackEngine) -> EngineAction? {
        var last: EngineAction?
        for ch in keys { last = engine.handleInput(char: ch) }
        return last
    }

    func testBundledWordListCoversEverydayWords() throws {
        let list = try XCTUnwrap(EnglishWordList.shared, "english.tsv must ship with the engine")
        XCTAssertGreaterThan(list.words.count, 50_000)
        let trie = EnglishTrie()
        trie.loadBuiltinCommonWords()
        for word in ["hello", "python", "email", "okay", "internet"] {
            XCTAssertTrue(trie.searchExact(word: word), word)
        }
        XCTAssertEqual(trie.predict(prefix: "hell", maxCount: 3).first?.word, "hell", "whole word beats extensions")
        XCTAssertTrue(trie.predict(prefix: "hel", maxCount: 5).contains { $0.word == "hello" })
        // Built-in and learned words still rank above the bulk list.
        XCTAssertEqual(trie.predict(prefix: "deve", maxCount: 1).first?.word, "development")
    }

    func testWordListPrefixScanMatchesCache() {
        let list = EnglishWordList(tsv: "apple\t10\napply\t20\napt\t50\nbanana\t10\nappletree\t50\n")
        XCTAssertEqual(list.predict(prefix: "app", maxCount: 5).map { $0.word }, ["apple", "apply", "appletree"])
        XCTAssertEqual(list.predict(prefix: "appl", maxCount: 5).map { $0.word }, ["apple", "apply", "appletree"])
        XCTAssertEqual(list.predict(prefix: "apples", maxCount: 5).map { $0.word }, [])
        XCTAssertTrue(list.contains("apt"))
        XCTAssertFalse(list.contains("ap"))
    }

    func testSpaceCommitsDictionaryWordMidSentence() {
        let engine = DualTrackEngine()
        _ = type("ji3", into: engine)  // 我
        guard case .commitText(let text)? = type("hello ", into: engine)?.type else {
            return XCTFail("expected English commit")
        }
        XCTAssertTrue(text.hasSuffix("hello "), text)
    }

    func testEnglishPrefixDefersSplitButSpaceStillResolves() {
        // "rur…" is both 基+ㄐ… (first tone omitted) and the start of "rural".
        guard case .commitText(let text)? = type("rural ", into: DualTrackEngine())?.type else {
            return XCTFail("expected English commit")
        }
        XCTAssertEqual(text, "rural ")
        let engine = DualTrackEngine()
        _ = type("rurup ", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "基金")
        XCTAssertTrue(engine.rawInputBuffer.isEmpty)
        // Three first-tone syllables in one run: the deferred first syllable must not be dropped.
        let three = DualTrackEngine()
        _ = type("rurupvup ", into: three)
        XCTAssertEqual(three.committedChineseSegments.count, 3, "\(three.committedChineseSegments)")
    }

    func testAcceptingListWordKeepsItsRank() {
        let engine = DualTrackEngine()
        _ = type("hel", into: engine)
        let before = engine.englishTrie.predict(prefix: "hel", maxCount: 5)
        _ = engine.handleTab()
        let after = engine.englishTrie.predict(prefix: "hel", maxCount: 5)
        XCTAssertEqual(after.first?.word, before.first?.word)
        XCTAssertGreaterThanOrEqual(after.first?.frequency ?? 0, before.first?.frequency ?? 0)
    }

    /// Common Chinese phrases typed with the first-tone space omitted must not turn into English.
    func testFirstToneRunsDoNotBecomeEnglish() throws {
        let url = try XCTUnwrap(LexiconStore.bundledResourceURL(name: "lexicon", ext: "tsv"))
        let keyOf = Dictionary(BopomofoParser.daqianMap.map { ($0.value.symbol, $0.key) }, uniquingKeysWith: { a, _ in a })
        let toneMarks: Set<Character> = ["ˊ", "ˇ", "ˋ", "˙"]
        // Two-character, both-first-tone phrases, most common first.
        var phrases: [(word: String, keys: String, score: Double)] = []
        for line in try String(contentsOf: url, encoding: .utf8).split(separator: "\n") {
            let f = line.split(separator: "\t")
            guard f.count == 3, f[1].count == 2, let score = Double(f[2]) else { continue }
            let syllables = f[0].split(separator: " ")
            guard syllables.count == 2, !f[0].contains(where: { toneMarks.contains($0) }) else { continue }
            let symbols = syllables.joined()
            let keys = symbols.compactMap { keyOf[$0] }
            guard keys.count == symbols.count else { continue }
            phrases.append((String(f[1]), String(keys), score))
        }
        phrases.sort { $0.score > $1.score }
        var checked = 0
        var englishCommits: [String] = []
        // Only count changes the big word list causes (runs without an initial are a separate, older gap).
        for phrase in phrases.prefix(500) {
            let withList = DualTrackEngine()
            let withoutList = DualTrackEngine()
            withoutList.englishTrie.wordList = nil
            checked += 1
            let a = type(phrase.keys + " ", into: withList)?.type
            let b = type(phrase.keys + " ", into: withoutList)?.type
            if a != b || withList.committedChineseSegments != withoutList.committedChineseSegments {
                englishCommits.append("\(phrase.word)=\(phrase.keys)")
            }
        }
        print("first-tone runs checked: \(checked), changed by word list: \(englishCommits)")
        XCTAssertGreaterThan(checked, 50)
        XCTAssertLessThanOrEqual(Double(englishCommits.count), Double(checked) * 0.02, "\(englishCommits)")
    }
}

/// Mixed Chinese/English typing evaluation: expected outputs are the IDEAL behaviour, so failures here
/// are tracked gaps (reported, not asserted) until each is fixed; only the pass count is guarded.
final class MixedTypingEvalTests: XCTestCase {
    static let cases: [(keys: String, expected: String, note: String)] = [
        ("hello ", "hello ", "dictionary word"),
        ("python ", "python ", "dictionary word"),
        ("ji3hello ", "我 hello ", "English after Chinese, auto-spaced"),
        ("su3", "你", "Chinese syllable"),
        ("rurup ", "基金", "first tone omitted between syllables"),
        ("ji3ul4 zoom ", "我要 zoom ", "English after a Chinese phrase"),
        ("2026 ", "2026 ", "integer"),
        ("go ", "go ", "English word that is also a valid syllable"),
        ("ok ", "ok ", "English word that is also a valid syllable"),
        ("up ", "up ", "English word that is also a valid syllable"),
        ("iphone ", "iPhone ", "brand word outside the dictionary"),
        ("youtube ", "YouTube ", "brand word outside the dictionary"),
        ("docker ", "docker ", "tech word outside the dictionary"),
        ("3.5 ", "3.5 ", "decimal number"),
        ("1,000 ", "1,000 ", "thousands separator"),
        ("uwu0 ", "一天", "first tone omitted after a syllable with no initial"),
        ("ru42k7294iphone ep tj/ 2u04vu04", "記得帶 iPhone 跟充電線", "single-character homophones decided by context"),
        ("2u04vu04", "電線", "phrase in the lexicon"),
        ("tj/ 2u04vu04", "充電線", "compound missing from the lexicon"),
        ("ru42k7294", "記得帶", "verb at the end of a Chinese run"),
    ]

    static func run(_ keys: String) -> String {
        let engine = DualTrackEngine()
        var out = ""
        for ch in keys {
            if case .commitText(let text) = engine.handleInput(char: ch).type { out += text }
        }
        if let action = engine.handleEnter(), case .commitText(let text) = action.type { out += text }
        return out
    }

    func testMixedTypingEvaluation() {
        var passed = 0
        for item in Self.cases {
            let actual = Self.run(item.keys)
            if actual == item.expected { passed += 1 } else {
                print("[mixed-miss] \(item.keys.debugDescription) → \(actual.debugDescription), want \(item.expected.debugDescription) (\(item.note))")
            }
        }
        print("[mixed] \(passed)/\(Self.cases.count)")
        XCTAssertGreaterThanOrEqual(passed, Self.baseline, "mixed-typing regression")
    }

    /// Raise this as gaps get fixed.
    static let baseline = 19
}

final class EnglishFallbackAndNumberTests: XCTestCase {
    private func run(_ keys: String) -> String { MixedTypingEvalTests.run(keys) }

    func testUnknownEnglishRunCommitsKeysNotBopomofoFragments() {
        XCTAssertEqual(run("iphone "), "iPhone ")
        XCTAssertEqual(run("capslock"), "capslock")  // Enter instead of space
        XCTAssertEqual(run("capslock "), "capslock ")  // caps + lock, both in the dictionary
        XCTAssertEqual(run("docker "), "docker ")  // its split-off 虧喝 is undone
        XCTAssertEqual(run("ji3iphone "), "我 iPhone ")  // Chinese before the run is kept
        XCTAssertEqual(run("ji3ul4docker "), "我要 docker ")  // and is recomposed without the undone 虧喝
        XCTAssertEqual(run("ji3294iphone "), "我代 iPhone ")  // a syllable typed with digit keys is not undone with it
        XCTAssertEqual(run("ul4283claude "), "要打 claude ")  // not 蒿咪 + dropped ㄎㄍ
        let engine = DualTrackEngine()
        for ch in "claude" { _ = engine.handleInput(char: ch) }
        if case .commitText(let text)? = engine.handleTab()?.type { XCTAssertEqual(text, "claude ") } else { XCTFail("Tab committed nothing") }
        XCTAssertTrue(DualTrackEngine.enterAlsoSubmits(committed: "claude"))
        XCTAssertFalse(DualTrackEngine.enterAlsoSubmits(committed: "我 claude"))  // Chinese: Enter only commits
        XCTAssertEqual(run("tjp6u/ jp6283 "), "純英文打")  // 283 after Chinese is 打, not digits
    }

    func testHandPickedHomophoneIsNotFlippedByLaterContext() {
        let engine = DualTrackEngine()
        for ch in "vu;4" { _ = engine.handleInput(char: ch) }  // ㄒㄧㄤˋ
        engine.selectChineseCandidate("相", forReading: "ㄒㄧㄤˋ", atSegmentIndex: 0)
        for ch in "su3" { _ = engine.handleInput(char: ch) }   // 你: rule 10 would favour 向
        XCTAssertEqual(engine.committedChineseSegments.joined(), "相你")
    }

    func testEnterDecidesTonelessKeysLikeSpace() {
        XCTAssertEqual(run("rupwu0"), "今天")       // 天's first tone omitted
        XCTAssertEqual(run("rurup"), "基金")        // first tones omitted, nothing composed yet
        XCTAssertEqual(run("docker"), "docker")     // split-off 虧喝 undone
        XCTAssertEqual(run("ji3dockerx"), "我 dockerx")
        XCTAssertEqual(run("ji3e"), "我")           // a fragment that spells nothing is still dropped
        XCTAssertEqual(run("hel"), "hel")           // 3-letter English prefix still sent
        XCTAssertEqual(run("ok"), "ok")
        XCTAssertEqual(run("ji3capslock"), "我 capslock")  // keys space cannot use are not lost
        XCTAssertEqual(run("ji3;;;;"), "我;;;;")
    }

    func testEnglishWordFollowedDirectlyByChinese() {
        // No space or Enter between an English word and the next syllable.
        XCTAssertEqual(run("chromeji3"), "chrome 我")
        XCTAssertEqual(run("meetingji3"), "meeting 我")
        XCTAssertEqual(run("ji3chrome"), "我 chrome")  // Chinese first already worked
    }

    func testDigitKeysStayChineseWhenTheyFormASyllable() {
        XCTAssertEqual(run("5 "), "之")
        XCTAssertFalse(run("10 ").contains("10"), "ㄅㄢ is Chinese, not the number 10")
        XCTAssertEqual(run("3.5 "), "3.5 ")
        XCTAssertEqual(run("2026 "), "2026 ")
        // A tone key inside the run means it is no single syllable.
        XCTAssertEqual(run("2.3 "), "2.3 ")
        XCTAssertEqual(run("1/3 "), "1/3 ")
        XCTAssertEqual(run("203 "), "203 ")
        // Digits stay a number until a medial/final shows they were Chinese; an initial (年) keeps the year.
        XCTAssertEqual(run("53u.3"), "只有")
        XCTAssertEqual(run("542j4"), "制度")
        XCTAssertEqual(run("1930su06"), "1930 年")  // space from the default CJK/Latin auto-spacing
        XCTAssertEqual(run("2026su06"), "2026 年")
        XCTAssertEqual(run("284ru8 "), "大家")  // 284 ends in the complete syllable ㄉㄚˋ, so it is Chinese
        XCTAssertEqual(run("5/4zj3"), "政府")
        XCTAssertEqual(run("2.g4"), "都是")  // 2. is no complete number: first tone omitted after 都
    }

    func testSplitNeedsARealCharacterInBothHalves() {
        // ㄧ + ㄍ: the second half is only a bare symbol, so no 一ㄍ split (typo recovery may still find a char).
        let output = run("ue ")
        XCTAssertFalse(output.contains(where: { DualTrackEngine.isBopomofoText(String($0)) }), output)
    }

    func testRunStartingWithDigitKeysNeverDropsKeys() {
        // Digit-key syllables resolve as Chinese and no typed key may vanish.
        XCTAssertEqual(run("2842ji "), "大多")
        XCTAssertEqual(run("531ul "), "指標")
    }

    func testOmittedFirstToneAfterSyllableWithoutInitial() {
        XCTAssertEqual(run("uwu0 "), "一天")
        XCTAssertEqual(run("u "), "一")  // a lone syllable is untouched
        XCTAssertTrue(run("04y7").contains("0") || run("04y7").contains("案"), run("04y7"))  // 案 never dropped
    }
}

final class CompletionKeyTests: XCTestCase {
    func testRightArrowAcceptsEnglishSuggestionAtEndOfKeys() {
        let engine = DualTrackEngine()
        for ch in "deve" { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.handleRightArrow()?.type, .commitText("development "))
    }

    func testRightArrowWithoutSuggestionIsSwallowed() {
        let engine = DualTrackEngine()
        for ch in "ji" { _ = engine.handleInput(char: ch) }  // ㄨㄛ, no English word starts with "ji"? keep composing
        let action = engine.handleRightArrow()
        XCTAssertNotNil(action, "must not pass → through to the app mid-composition")
        if case .commitText = action?.type, engine.englishTrie.predict(prefix: "ji", maxCount: 1).isEmpty {
            XCTFail("nothing to accept")
        }
    }

    func testLeftArrowMidKeysIsSwallowed() {
        let engine = DualTrackEngine()
        for ch in "su" { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.handleLeftArrow()?.type, .updateComposition)
        XCTAssertEqual(engine.rawInputBuffer, "su")
    }

    func testShiftEnterCommitsKeysAsTyped() {
        let engine = DualTrackEngine()
        for ch in "ji3su" { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.handleRawCommit()?.type, .commitText("我su"))
        XCTAssertTrue(engine.rawInputBuffer.isEmpty && engine.committedChineseSegments.isEmpty)
    }
}

final class EnglishCasingTests: XCTestCase {
    private func run(_ keys: String) -> String { MixedTypingEvalTests.run(keys) }

    func testBrandNamesGetTheirCasing() {
        XCTAssertEqual(EnglishCasing.apply("iphone"), "iPhone")
        XCTAssertEqual(EnglishCasing.apply("IPHONE"), "IPHONE")     // typed with Shift: kept
        XCTAssertEqual(EnglishCasing.apply("docker"), "docker")     // commands stay lowercase
        XCTAssertEqual(run("ji3iphone "), "我 iPhone ")
        XCTAssertEqual(run("youtube "), "YouTube ")
    }
}

final class RawCommitShiftSpaceTests: XCTestCase {
    private func run(_ keys: String) -> String {
        let engine = DualTrackEngine(); var out = ""
        for ch in keys {
            // "⇧" marks Shift+Space
            let action = ch == "⇧" ? engine.handleInput(char: " ", isShiftPressed: true) : engine.handleInput(char: ch)
            if case .commitText(let text) = action.type { out += text }
        }
        if case .commitText(let text)? = engine.handleEnter()?.type { out += text }
        return out
    }

    func testShiftSpaceSendsKeysAsTyped() {
        XCTAssertEqual(run("up⇧"), "up ")                 // space alone would give 因
        XCTAssertEqual(run("ji3up⇧"), "我 up ")           // composed Chinese before it is kept
        XCTAssertEqual(run("kubectl⇧"), "kubectl ")       // split-off fragments come back as keys
        XCTAssertEqual(run("⇧"), "")                      // nothing typed: not consumed here
    }

    func testEnglishBetweenChineseSurvivesASyllableTypedWithDigitKeys() {
        // ㄐㄧㄚ is r u 8: the 8 once made the English part look like no English run, and it was dropped.
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4gitru84"), "我要 git 價")
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4emailru84"), "我要 email 價")
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4iphoneru8"), "我要 iPhone 家")
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4emailcl3"), "我要 email 好")
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4excel187"), "我要 excel 吧")   // ㄅ is 1: excel's keys end in ㄍㄠ
        // The next initial is an English ending key (ㄐ r, ㄎ d, ㄋ s, ㄗ y): not liner/lived/emails/wordy.
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4lineru84"), "我要 line 價")
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4windows0"), "我要 windows 安")
    }

    /// , . ; are also ㄝ ㄡ ㄤ: after a whole English word they are its punctuation, unless they make a syllable.
    func testPunctuationKeyAfterAnEnglishWordIsPunctuation() {
        func type(_ typed: String) -> String {
            let engine = DualTrackEngine()
            var sent = ""
            for ch in typed { if case .commitText(let t) = engine.handleInput(char: ch).type { sent += t } }
            if case .commitText(let t)? = engine.handleEnter()?.type { sent += t }
            return sent
        }
        XCTAssertEqual(type("ji3ul4git,"), "我要 git,")
        XCTAssertEqual(type("hello, world"), "hello, world")
        XCTAssertEqual(type("ji3ul4iphone."), "我要 iPhone.")
        XCTAssertEqual(type("ji3ul4email, su3"), "我要 email, 你")
        XCTAssertEqual(type("ji3ul4ru. "), "我要糾")    // ㄐㄧㄡ is a syllable: stays Chinese
    }
}
