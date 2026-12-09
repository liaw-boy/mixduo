import XCTest
@testable import MixduoEngine

final class TypoAndOmissionRecoveryTests: XCTestCase {
    private func typeKeys(_ keys: String, into engine: DualTrackEngine) {
        for ch in keys {
            _ = engine.handleInput(char: ch)
        }
    }

    /// Picking a homophone phrase once makes whole-sentence composition prefer it the next time.
    private func assertLearnsPhrase(_ keys: String, phrase: String, engine: DualTrackEngine, file: StaticString = #filePath, line: UInt = #line) {
        engine.reset()
        typeKeys(keys, into: engine)
        if engine.committedChineseSegments.joined() != phrase {
            engine.selectChineseCandidate(phrase, forReading: engine.committedReadings.last ?? "",
                                          atSegmentIndex: engine.committedChineseSegments.count - 1)
        }
        XCTAssertEqual(engine.committedChineseSegments.joined(), phrase, file: file, line: line)
        engine.reset()
        typeKeys(keys, into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), phrase, "not learned", file: file, line: line)
    }

    /// 1. 漏打介母自動補齊 (ㄧ / ㄨ / ㄩ)
    func testMissingMedialRecovery() {
        let engine = DualTrackEngine()
        engine.autoSpaceAfterEnglish = false

        // 「想」正常是 vu;3 (ㄒㄧㄤˇ)，使用者快打漏掉介母 u (ㄧ) 只打了 v;3 (ㄒㄤˇ)
        typeKeys("v;3", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "想")

        // 「對」正常是 2jo4 (ㄉㄨㄟˋ)，使用者快打漏掉介母 j (ㄨ) 只打了 2o4 (ㄉㄟˋ)
        engine.reset()
        typeKeys("2o4", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "對")

        // 「學」正常是 vm,6 (ㄒㄩㄝˊ)，使用者快打漏掉介母 m (ㄩ) 只打了 v,6 (ㄒㄝˊ)
        engine.reset()
        typeKeys("v,6", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "學")
    }

    /// 2. 聲母簡拼快打補齊 (只打聲母/介母 + 聲調)
    func testAbbreviatedInitialToneRecovery() {
        let engine = DualTrackEngine()
        engine.autoSpaceAfterEnglish = false

        // 「你好」正常是 su3cl3，快打簡拼只打 s3c3 (ㄋˇ ㄏˇ)
        typeKeys("s3c3", into: engine)
        let commit = engine.handleEnter()
        XCTAssertEqual(commit?.type, .commitText("你好"))
    }

    /// 3. 台灣國語常見模糊音自動容錯 (ㄣ<->ㄥ、ㄕ<->ㄙ、ㄓ<->ㄗ)
    func testTaiwaneseFuzzyPhoneticsRecovery() {
        let engine = DualTrackEngine()
        engine.autoSpaceAfterEnglish = false

        // 「真」正常是 5p (ㄓㄣ)，使用者ㄓ/ㄗ不分打成 yp (ㄗㄣ 無一聲字，自動轉為 ㄓㄣ「真」)
        typeKeys("yp ", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "真")

        // 「整」正常是 5/3 (ㄓㄥˇ)，使用者ㄓ/ㄗ不分打成 y/3 (ㄗㄥˇ 無三聲字，自動轉為 ㄓㄥˇ「整」)
        engine.reset()
        typeKeys("y/3", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "整")

        // 「清」fu/ (ㄑㄧㄥ) 與「親」fup (ㄑㄧㄣ)：打 fup 時候選清單同時附上模糊音「清」供挑選
        engine.reset()
        let action = engine.handleInput(char: "f")
        _ = action
        _ = engine.handleInput(char: "u")
        _ = engine.handleInput(char: "p")
        let toneAction = engine.handleInput(char: " ")
        XCTAssertTrue(toneAction.chineseCandidates.contains("親"))
        XCTAssertTrue(toneAction.chineseCandidates.contains("清"))
    }

    /// 6. 完整台灣教育部 5,401 常用繁體字詞庫驗證（任意日常中文字皆可打出與選字）
    func testFull5401TaiwanTraditionalChineseLexicon() {
        let engine = DualTrackEngine()
        engine.autoSpaceAfterEnglish = false

        // 打「台灣」(w96 j0 ) -> ㄊㄞˊ ㄨㄢ
        typeKeys("w96j0 ", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "台灣")

        // 打「電腦」(2u04 sl3) -> ㄉㄧㄢˋ ㄋㄠˇ
        engine.reset()
        typeKeys("2u04sl3", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "電腦")

        // 打「華碩」(cj86 gji4) -> ㄏㄨㄚˊ ㄕㄨㄛˋ
        engine.reset()
        typeKeys("cj86gji4", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "華碩")

        // 「沙盒／沙河」「程式／城市」同音：預設依真實詞頻，使用者選過一次後就記住偏好
        assertLearnsPhrase("g8 ck6", phrase: "沙盒", engine: engine)
        assertLearnsPhrase("t/6g4", phrase: "程式", engine: engine)

        // 打「測試」(hk4 g4) 自動連音組詞為「測試」（不會變成「測是」）
        engine.reset()
        typeKeys("hk4g4", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "測試")


        // 打「開始」(d9  g3) 自動連音組詞為「開始」（不會變成「開匙」）
        engine.reset()
        typeKeys("d9 g3", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "開始")

        // 打「問題」(jp4 wu6) 自動連音組詞為「問題」（不會變成「問提」）
        engine.reset()
        typeKeys("jp4wu6", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "問題")

        // 打「輸入法」(gj  bj4 z83) 自動連音組詞為「輸入法」（不會變成「書入法」）
        engine.reset()
        typeKeys("gj bj4z83", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "輸入法")

        // 測試方向鍵切換候選字 + 選字模式下直接按數字鍵 1~9 選字
        engine.reset()
        typeKeys("g4", into: engine) // ㄕˋ -> 預設第一候選為最常用的「是」
        XCTAssertEqual(engine.committedChineseSegments.joined(), "是")
        _ = engine.moveCandidateSelection(delta: 1) // 方向鍵只移動反白（Apple 注音），字要按 Enter 或數字才換
        let candidates = engine.activeCandidates
        XCTAssertGreaterThan(candidates.count, 3)
        XCTAssertEqual(engine.selectedCandidateIndex, 1)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "是")
        _ = engine.handleInput(char: "3") // 在選字模式下直接按數字鍵 3 -> 選取第 3 個候選字
        XCTAssertEqual(engine.committedChineseSegments.joined(), candidates[2])
    }

    /// 4. 大千鍵盤鄰近鍵位誤觸修復 (手指偏移按到隔壁鍵)
    func testAdjacentKeyTypoRecovery() {
        let engine = DualTrackEngine()
        engine.autoSpaceAfterEnglish = false

        // 想打「你」su3 (ㄋㄧˇ)，但右手食指偏右誤按到 u 隔壁的 i 變成 si3 (ㄋㄛˇ)
        typeKeys("si3", into: engine)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "你")
    }

    /// 4b. 多按一個鍵自動刪除 (想打「你」su3，多按成 ssu3 / suu3)
    func testExtraKeyRecovery() {
        for keys in ["suu3", "ssu3"] {
            let engine = DualTrackEngine()
            engine.autoSpaceAfterEnglish = false
            typeKeys(keys, into: engine)
            XCTAssertEqual(engine.committedChineseSegments.joined(), "你", keys)
        }
    }

    /// 5. 一聲漏按空白鍵連打自動斷詞 (連打「今天」rupwu0 忘記在「今」rup 後按空白鍵)
    func testMissingFirstToneSpaceContinuousTyping() {
        let engine = DualTrackEngine()
        engine.autoSpaceAfterEnglish = false

        // 「今」(rup = ㄐㄧㄣ) 漏按一聲空白鍵，直接接「天」(wu0 + 空白 = ㄊㄧㄢ)
        typeKeys("rupwu0 ", into: engine)
        let commit = engine.handleEnter()
        XCTAssertEqual(commit?.type, .commitText("今天"))
    }
}

/// Tone key pressed before the final when typing fast (ㄒㄧ ˋ ㄢ for 現).
final class EarlyToneKeyRecoveryTests: XCTestCase {
    private func run(_ keys: String) -> String { MixedTypingEvalTests.run(keys) }

    func testFinalTypedAfterToneMergesBackWhenContextAgrees() {
        XCTAssertEqual(run("nji3u3ji3vu40 y94"), "所以我現在")
    }

    func testRealSplitReadingsStay() {
        XCTAssertEqual(run("fm40 q96"), "去安排")
        XCTAssertEqual(run("fm40 fm06"), "去安全")
        XCTAssertEqual(run("su30 vup "), "你安心")
        XCTAssertEqual(run("g4j xm/6"), "是烏龍")
    }

    func testFinalDigitTypedBeforeItsInitialIsOneInvertedSyllable() {
        XCTAssertEqual(AdversarialEvalTests.run("8a7"), "嗎")              // ㄚㄇ˙
        XCTAssertEqual(AdversarialEvalTests.run("ji3ul4ru8 8a7"), "我要家嗎")
        XCTAssertEqual(AdversarialEvalTests.run("fu/3a93ek7"), "請買個")      // no lone digit: unaffected
        XCTAssertEqual(AdversarialEvalTests.run("a938ek7"), "買 8 個")         // ㄍㄜ˙ is a syllable alone: still a number
    }
}
