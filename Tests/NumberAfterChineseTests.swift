import XCTest
@testable import MixduoEngine

/// Numbers typed right after Chinese, and the evaluation sentences typed as real Dachen keys.
final class NumberAfterChineseTests: XCTestCase {
    private func run(_ keys: String) -> String { MixedTypingEvalTests.run(keys) }

    func testNumbersAfterChineseStayNumbers() {
        XCTAssertEqual(run("ru84ek6g43.5 j04"), "價格是 3.5 萬")
        XCTAssertEqual(run("ji32026 "), "我 2026")
        XCTAssertEqual(run("ji32026"), "我 2026")         // Enter
        XCTAssertEqual(run("g41930su06"), "是 1930 年")   // next key an initial
    }

    func testDigitKeysAfterChineseStayChineseWhenTheySpellCharacters() {
        XCTAssertEqual(run("ji3ap7cp3284"), "我們很大")      // Enter
        XCTAssertEqual(run("ji3ap7cp3284 "), "我們很大")     // space
        XCTAssertEqual(run("ji3ap7cp3284ru8 "), "我們很大家")
        XCTAssertEqual(run("g45 "), "是之")                 // no tone key: Chinese, as at the start
    }

    func testDigitSyllableAfterSpaceCommittedChineseIsChinese() {
        XCTAssertEqual(run("ji3docker 187"), "我 docker 吧")  // space committed 我 docker, then 吧 (ㄅㄚ˙)
        XCTAssertEqual(run("ji3docker 187 "), "我 docker 吧")
        XCTAssertEqual(run("ji3docker 1930 "), "我 docker 1930 ")  // no tonal syllable: still a number
        XCTAssertEqual(run("docker 187"), "docker 187")      // nothing Chinese before
    }

    func testDigitSyllableBeforeAUnitIsANumberAtCommit() {
        let run = { (readings: String) in AdversarialEvalTests.run(AdversarialEvalTests.keys(for: readings)) }
        XCTAssertEqual(run("{ㄆㄠˇ ㄌㄜ˙}5␣{ㄍㄨㄥ ㄌㄧˇ}"), "跑了 5 公里")
        XCTAssertEqual(run("{ㄨㄣ ㄉㄨˋ ㄕˋ}28␣{ㄉㄨˋ}"), "溫度是 28 度")
        XCTAssertEqual(run("{ㄧㄥˋ ㄉㄧㄝˊ ㄓˇ ㄕㄥˋ}10␣GB"), "硬碟只剩 10 GB")
        XCTAssertEqual(run("{ㄉㄤˇ ㄢˋ ㄧㄡˇ}25␣MB"), "檔案有 25 MB")      // the typed space survives
        XCTAssertEqual(run("{ㄉㄤˇ ㄢˋ ㄧㄡˇ}25␣MB␣"), "檔案有 25 MB ")
        XCTAssertEqual(run("{ㄉㄤˇ ㄢˋ ㄧㄡˇ}3␣MB"), "檔案有 3 MB")        // a tone key alone, the same
        XCTAssertEqual(run("{ㄉㄤˇ ㄢˋ ㄧㄡˇ}25MB"), "檔案有 25MB")        // none typed, none added
        XCTAssertEqual(run("{ㄨㄛˇ ㄕˋ}5␣"), "我是之")                 // no unit: still Chinese
        XCTAssertEqual(run("{ㄓㄜˋ ㄍㄜ˙ ㄉㄢ ㄩㄢˊ}"), "這個單元")          // a word of its own
        XCTAssertTrue(run("{ㄕˊ ㄅㄚ ㄍㄨㄥ ㄐㄧㄣ}").hasPrefix("十八"))  // after a Chinese numeral
    }

    func testDigitRunWithSpaceThatSpellsAWordIsChinese() {
        let run = { AdversarialEvalTests.run(AdversarialEvalTests.keys(for: $0)) }
        XCTAssertEqual(run("{ㄉㄚˋ ㄢ ㄑㄩ}"), "大安區")                     // 2840 + space
        XCTAssertEqual(run("{ㄨㄛˇ ㄗㄞˋ ㄉㄚˋ ㄢ}"), "我在大安")
        XCTAssertEqual(run("{ㄨㄤˇ ㄓㄢˋ ㄓ ㄩㄢˊ}HTTPS␣"), "網站支援 HTTPS ")  // 網 + 5045 + space
        // No such word, or keys out of syllable order: still a number.
        XCTAssertEqual(run("{ㄗㄞˋ}1945␣"), "在 1945")
        XCTAssertEqual(run("{ㄍㄨㄥˋ}8240␣"), "共 8240")
        // A unit right after shows it was the number.
        XCTAssertEqual(run("{ㄕˋ}2940␣MB␣"), "是 2940 MB ")  // 是 was re-picked for 世代
        XCTAssertEqual(run("{ㄏㄨㄚ ㄌㄜ˙}2840␣{ㄩㄢˊ}"), "花了 2840 元")
    }

    func testDigitRunWordKeepsItsTextUnlessAUnitFollows() {
        let run = { AdversarialEvalTests.run(AdversarialEvalTests.keys(for: $0)) }
        // The unit's character belongs to a word: 大安 stays.
        XCTAssertEqual(run("2840␣{ㄩㄢˊ ㄍㄨㄥ}"), "大安員工")
        XCTAssertEqual(run("{ㄨㄛˇ ㄗㄞˋ}2840␣{ㄉㄨˋ ㄐㄧㄚˋ}"), "我在大安度假")
        XCTAssertEqual(run("{ㄧㄡˇ ㄓˋ ㄓ ㄖㄣˊ}"), "有志之人")
        XCTAssertEqual(run("2840␣{ㄖㄣˊ}"), "2840 人")
        XCTAssertEqual(run("{ㄕˋ}2840␣MB{ㄉㄜ˙}"), "是 2840 MB 的")
        XCTAssertEqual(run("{ㄇㄞˇ}2840␣{ㄩㄢˊ ㄏㄢˋ}2840␣{ㄩㄢˊ}"), "買 2840 元和 2840 元")
    }

    func testEditingBeforeADigitRunWordNeverLosesText() {
        let engine = DualTrackEngine()
        let type = { (keys: String) -> String in
            keys.reduce("") { out, key in
                if case .commitText(let text) = engine.handleInput(char: key, isShiftPressed: key.isUppercase).type { return out + text }
                return out
            }
        }
        _ = type("ji32840 ")
        for _ in 0..<2 { _ = engine.handleLeftArrow() }
        _ = engine.handleBackspace()
        _ = type("su3")
        for _ in 0..<2 { _ = engine.handleRightArrow() }
        XCTAssertEqual(type("MB "), "你大安 MB ")
    }

    func testAbbreviationThatIsNoSyllableIsEnglish() {
        let run = { AdversarialEvalTests.run(AdversarialEvalTests.keys(for: $0)) }
        XCTAssertEqual(run("{ㄩㄥˋ}ig␣{ㄌㄧㄢˊ ㄌㄨㄛˋ}"), "用 ig 聯絡")
        XCTAssertEqual(run("{ㄩㄥˋ}gpt␣{ㄌㄧㄢˊ ㄌㄨㄛˋ}"), "用 gpt 聯絡")
    }

    func testSentenceEndingPunctuationEndsTheChineseContext() {
        let engine = DualTrackEngine()
        for ch in "ji3docker " { _ = engine.handleInput(char: ch) }
        XCTAssertTrue(engine.followsChinese)
        for ch in "ji3" { _ = engine.handleInput(char: ch) }
        _ = engine.handleInput(char: ">", isShiftPressed: true)  // 。 auto-commits the sentence
        XCTAssertFalse(engine.followsChinese)
    }

    func testBackspacePassedToTheAppEndsTheChineseContext() {
        let engine = DualTrackEngine()
        for ch in "ji3docker " { _ = engine.handleInput(char: ch) }
        _ = engine.handleBackspace()
        XCTAssertFalse(engine.followsChinese)
    }

    func testSeparatedNumbersWithColon() {
        XCTAssertEqual(run("12:30 "), "12:30 ")
        XCTAssertEqual(run("su3u.31:1 2k7"), "你有 1:1 的")
        XCTAssertEqual(run("su3u.31:12k7"), "你有 1:1 的")    // 2 starts 的 (ㄉ), not the number
        XCTAssertEqual(run("su3u.33.52k7"), "你有 3.5 的")
        XCTAssertEqual(run("ji312:302u03"), "我 12:30 點")
        XCTAssertEqual(run("5/32u03"), "整點")              // 5/3 spells 整: not a number
        XCTAssertEqual(run("2/32l4"), "等到")
        XCTAssertEqual(run("5/45l4"), "證照")
        XCTAssertEqual(run("su3u.31:1u3"), "你有 1:1 以")      // u (ㄧ) after a whole number starts Chinese
        XCTAssertEqual(run("ru84ek6g43.5j04"), "價格是 3.5 萬")  // no space after 3.5
    }

    func testOrdinalSurvivesRecomposition() {
        XCTAssertEqual(run("5k4g42u43ek4"), "這是第 3 個")
    }

    func testTabCommitEndsTheChineseContextForDigits() {
        let engine = DualTrackEngine()
        for ch in "ji3 hello" { _ = engine.handleInput(char: ch) }
        _ = engine.handleTab()
        XCTAssertFalse(engine.followsChinese)
    }

    func testComposedChineseStaysVisibleWhileTypingDigits() {
        let engine = DualTrackEngine()
        for ch in "ru84ek6g4" { _ = engine.handleInput(char: ch) }
        var display = ""
        for ch in "3.5" { display = engine.handleInput(char: ch).displayText ?? "" }
        XCTAssertEqual(display, "價格是3.5")
    }

    func testEnterEndsTheChineseContextForDigits() {
        let engine = DualTrackEngine()
        for ch in "ji3docker " { _ = engine.handleInput(char: ch) }
        XCTAssertTrue(engine.followsChinese)
        _ = engine.handleEnter()
        XCTAssertFalse(engine.followsChinese)
        for ch in "187" { _ = engine.handleInput(char: ch) }
        guard case .commitText(let text) = engine.handleEnter()?.type else { return XCTFail("no commit") }
        XCTAssertEqual(text, "187")
    }

    /// Dachen key for each bopomofo symbol, from the parser's own table.
    private static let keyForSymbol: [Character: Character] = Dictionary(
        BopomofoParser.daqianMap.map { ($0.value.symbol, $0.key) }, uniquingKeysWith: { first, _ in first })

    private static func keys(forReadings readings: String) -> String {
        readings.split(separator: " ").map { syllable -> String in
            let keys = String(syllable.compactMap { keyForSymbol[$0] })
            return "ˊˇˋ˙".contains(syllable.last!) ? keys : keys + " "
        }.joined()
    }

    /// Typing the evaluation sentences key by key: no digit or letter may leak into the Chinese.
    func testEvaluationSentencesTypedAsKeysNeverLeakDigits() {
        let rows = SentenceCompositionTests.corpus
        XCTAssertGreaterThan(rows.count, 90)
        var correct = 0
        for row in rows {
            let out = run(Self.keys(forReadings: row.readings))
            XCTAssertFalse(out.contains(where: \.isASCII), "\(row.text) typed as \(out)")
            if out == row.text { correct += 1 }
        }
        print("[typed-keys] \(correct)/\(rows.count)")
        XCTAssertGreaterThanOrEqual(correct, 88, "typed-keys regression")
    }
}
