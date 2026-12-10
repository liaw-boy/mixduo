import XCTest
@testable import MixduoEngine
@testable import MixduoIMK

final class HabitLearningAndMacrosTests: XCTestCase {

    func testHabitualSentenceLearningAfterThreeCommits() {
        let engine = DualTrackEngine()
        let sentence = "我晚點再回你訊息"
        let now: TimeInterval = Date().timeIntervalSince1970

        // 送出第 1、2 次：尚未達到 3 次門檻
        engine.habitLearner.recordCommittedText(sentence, isPureEnglishMode: false, timestamp: now)
        engine.habitLearner.recordCommittedText(sentence, isPureEnglishMode: false, timestamp: now + 10)
        XCTAssertTrue(
            engine.habitLearner.predictHabitualSentenceContinuation(forPrefix: "我晚", timestamp: now + 20).isEmpty
        )

        // 送出第 3 次：正式晉升為常用句
        engine.habitLearner.recordCommittedText(sentence, isPureEnglishMode: false, timestamp: now + 30)
        let predicted = engine.habitLearner.predictHabitualSentenceContinuation(forPrefix: "我晚", timestamp: now + 40)
        XCTAssertEqual(predicted.first, "點再回你訊息")

        // 在引擎組字區打出「我晚」，按 Tab 直接補齊整句後半段「點再回你訊息」
        engine.appendChinesePhrase(text: "我", reading: "ㄨㄛˇ")
        engine.appendChinesePhrase(text: "晚", reading: "ㄨㄢˇ")
        let tabAction = engine.handleTab()
        XCTAssertEqual(tabAction?.type, .updateComposition)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "我晚點再回你訊息")

        // 驗證 90 天未使用自動遺忘
        let after91Days = now + 91 * 24 * 3600
        XCTAssertTrue(
            engine.habitLearner.predictHabitualSentenceContinuation(forPrefix: "我晚", timestamp: after91Days).isEmpty
        )
    }

    func testPureEnglishCommitsAreIgnoredByHabitualSentences() {
        let learner = LocalHabitLearner()
        for _ in 0..<5 {
            learner.recordCommittedText("git commit amend no edit force push", isPureEnglishMode: true)
        }
        XCTAssertTrue(learner.habitualSentences.isEmpty)
    }

    func testChineseNextCharacterAndIdiomContinuation() {
        let engine = DualTrackEngine()

        // 1. 打「你 (su3)」-> 建議接續字「好」-> 按 Tab 變「你好」
        for ch in "su3" {
            _ = engine.handleInput(char: ch)
        }
        XCTAssertEqual(engine.committedChineseSegments.joined(), "你")
        let tab1 = engine.handleTab()
        XCTAssertEqual(tab1?.type, .updateComposition)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "你好")

        // 2. 成語前 3 字「莫名其」-> 按 Tab 自動接上「妙」
        engine.reset()
        engine.appendChinesePhrase(text: "莫名其", reading: "ㄇㄛˋㄇㄧㄥˊㄑㄧˊ")
        let tab2 = engine.handleTab()
        XCTAssertEqual(tab2?.type, .updateComposition)
        XCTAssertEqual(engine.committedChineseSegments.joined(), "莫名其妙")
    }

    func testOnDeviceCandidatePreferenceAndExclusion() {
        let engine = DualTrackEngine()

        // 預設 su3 (ㄋㄧˇ) 第一候選是「你」
        for ch in "su3" { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.committedChineseSegments, ["你"])

        // 使用者手動挑選「擬」兩次，本機習慣學習器自動提升「擬」的權重
        engine.selectChineseCandidate("擬", forReading: "ㄋㄧˇ")
        engine.selectChineseCandidate("擬", forReading: "ㄋㄧˇ")
        engine.reset()

        // 下次再打 su3，不需選字直接優先出「擬」！
        for ch in "su3" { _ = engine.handleInput(char: ch) }
        XCTAssertEqual(engine.committedChineseSegments, ["擬"])

        // 測試排除詞庫：將「development」加入排除名單後，打 deve + Tab 自動改補第二順位的「developer 」
        engine.reset()
        engine.habitLearner.addExcludedWord("development")
        for ch in "deve" { _ = engine.handleInput(char: ch) }
        let tabAction = engine.handleTab()
        XCTAssertEqual(tabAction?.type, .commitText("developer "))
    }

    func testEnglishUsageFrequencyLearningAndPersistence() throws {
        let engine = DualTrackEngine()

        // 原本 deve 第一預測為 development (8500)，develop 為 7500
        XCTAssertEqual(engine.englishTrie.predict(prefix: "deve", maxCount: 1).first?.word, "development")

        // 使用者常打 develop（累積 3 次本機學習，頻率 +1500 變 9000）
        engine.habitLearner.recordEnglishUsage(word: "develop", into: engine.englishTrie)
        engine.habitLearner.recordEnglishUsage(word: "develop", into: engine.englishTrie)
        engine.habitLearner.recordEnglishUsage(word: "develop", into: engine.englishTrie)

        // 現在打 deve 第一順位自動變成使用者習慣的 develop！
        XCTAssertEqual(engine.englishTrie.predict(prefix: "deve", maxCount: 1).first?.word, "develop")

        // 驗證本機 JSON 存取完全離線可讀寫
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("local_habits_test.json")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try engine.habitLearner.save(to: tempURL)

        let reloaded = LocalHabitLearner()
        try reloaded.load(from: tempURL)
        XCTAssertEqual(reloaded.englishUsageCounts["develop"], 3)

        // A fresh engine (IME restart) gets the learned boost back from the saved counts.
        let restarted = DualTrackEngine(habitLearner: reloaded)
        XCTAssertEqual(restarted.englishTrie.predict(prefix: "deve", maxCount: 1).first?.word, "develop")

        // Clearing removes the boost right away, not only from the file.
        restarted.habitLearner.clearEnglishUsage()
        restarted.habitLearner.applyEnglishUsage(to: restarted.englishTrie)
        XCTAssertEqual(restarted.englishTrie.predict(prefix: "deve", maxCount: 1).first?.word, "development")
    }

    /// Studio's 試打 learns into a copy: the user's real data stays untouched until copied back over.
    func testSandboxCopyDoesNotChangeTheOriginal() {
        let real = LocalHabitLearner()
        real.addExcludedWord("foo")
        let sandbox = LocalHabitLearner()
        sandbox.copyContents(from: real)
        XCTAssertTrue(sandbox.excludedWords.contains("foo"))

        let engine = DualTrackEngine(habitLearner: sandbox)
        for ch in "ji3 " { _ = engine.handleInput(char: ch) }
        sandbox.recordChineseSelection(reading: "ㄨㄛˇ", candidate: "我")
        sandbox.recordEnglishUsage(word: "hello", into: engine.englishTrie)
        XCTAssertTrue(real.chinesePreferenceCounts.isEmpty)
        XCTAssertTrue(real.englishUsageCounts.isEmpty)
        XCTAssertTrue(real.habitualSentences.isEmpty)

        sandbox.copyContents(from: real)
        XCTAssertTrue(sandbox.chinesePreferenceCounts.isEmpty)
        XCTAssertTrue(sandbox.englishUsageCounts.isEmpty)
    }

    func testBoostedWordOutsideTopPredictionsRisesToTop() {
        let engine = DualTrackEngine()
        let before = engine.englishTrie.predict(prefix: "deve", maxCount: 50).map(\.word)
        // A list-only word that is not in the default top 5 for its prefix.
        let target = try! XCTUnwrap(before.dropFirst(5).first { !engine.englishTrie.predict(prefix: "deve", maxCount: 5).map(\.word).contains($0) })
        for _ in 0..<LocalHabitLearner.maxSelectionCount {
            engine.habitLearner.recordEnglishUsage(word: target, into: engine.englishTrie)
        }
        XCTAssertTrue(engine.englishTrie.predict(prefix: "deve", maxCount: 5).map(\.word).contains(target), "\(target) should rise into the top 5")
    }

    func testSmartDateUnitAndNumberMacros() {
        // 1. 測試「今天」展開西元、斜線、民國與星期候選
        var comps = DateComponents()
        comps.year = 2026
        comps.month = 11
        comps.day = 11
        comps.weekday = 4 // 星期三
        let fixedDate = Calendar(identifier: .gregorian).date(from: comps)!
        let dateCandidates = SmartMacroConverter.expandMacroCandidates(forText: "今天", now: fixedDate)
        XCTAssertTrue(dateCandidates.contains("2026-11-11"))
        XCTAssertTrue(dateCandidates.contains("2026/11/11"))
        XCTAssertTrue(dateCandidates.contains("民國115年11月11日"))
        XCTAssertTrue(dateCandidates.contains("星期三"))

        // 2. 測試單位符號「公里」-> ㎞
        XCTAssertEqual(SmartMacroConverter.expandMacroCandidates(forText: "公里"), ["㎞"])

        // 3. 測試數字 1234 轉中文小寫、金融大寫與羅馬數字
        let numCandidates = SmartMacroConverter.convertNumberString("1234")
        XCTAssertEqual(numCandidates, ["一千二百三十四", "壹仟貳佰參拾肆", "MCCXXXIV"])

        // 4. 測試「單獨的 i 當英文」與「工程與程式用語 (k8s / kubernetes)」
        let engine = DualTrackEngine()
        engine.singleIAsEnglish = true
        engine.enableDeveloperTerms = true

        _ = engine.handleInput(char: "i")
        let spaceAction = engine.handleInput(char: " ")
        XCTAssertEqual(spaceAction.type, .commitText("i "))

        for ch in "kuber" { _ = engine.handleInput(char: ch) }
        let k8sTab = engine.handleTab()
        XCTAssertEqual(k8sTab?.type, .commitText("kubernetes "))
    }
}

final class HabitPrivacyAndBoundsTests: XCTestCase {
    func testCandidateSentencesExpireAndAreCapped() {
        let learner = LocalHabitLearner()
        let day: TimeInterval = 24 * 3600
        learner.recordCommittedText("今天天氣很好我們出去走走", timestamp: 0)
        XCTAssertEqual(learner.habitualSentences.count, 1)
        // A one-off sentence is gone after 14 days, even without being typed again.
        learner.pruneHabitualSentences(now: 15 * day)
        XCTAssertTrue(learner.habitualSentences.isEmpty)

        for i in 0..<(learner.maxPendingSentences + 50) {
            learner.recordCommittedText("測試句子編號第\(i)號完成", timestamp: TimeInterval(i))
        }
        XCTAssertEqual(learner.habitualSentences.count, learner.maxPendingSentences)
    }

    func testLearnedSentencesSurviveLongerThanCandidates() {
        let learner = LocalHabitLearner()
        for t in 0..<3 { learner.recordCommittedText("明天早上記得開會討論", timestamp: TimeInterval(t)) }
        learner.pruneHabitualSentences(now: 30 * 24 * 3600)
        XCTAssertEqual(learner.habitualSentences.count, 1, "promoted sentences keep the 90-day window")
    }

    func testSelectionCountsSaturate() {
        let learner = LocalHabitLearner()
        for _ in 0..<100 { learner.recordChineseSelection(reading: "ㄗㄞˋ", candidate: "再", previousWord: "想") }
        XCTAssertEqual(learner.chinesePreferenceCounts["ㄗㄞˋ"]?["再"], LocalHabitLearner.maxSelectionCount)
        XCTAssertEqual(learner.userBigrams["想"]?["再"], LocalHabitLearner.maxSelectionCount)
        learner.clearSelectionMemory()
        XCTAssertTrue(learner.chinesePreferenceCounts.isEmpty && learner.userBigrams.isEmpty)
    }

    func testSavedFileIsPrivate() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathComponent("habits.json")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        try LocalHabitLearner().save(to: url)
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(perms?.intValue, 0o600)
    }
}

/// Context memory: a pick is reused after the same previous character and reading, and fades with time.
final class ContextPickMemoryTests: XCTestCase {
    private func type(_ keys: String, with learner: LocalHabitLearner) -> DualTrackEngine {
        let engine = DualTrackEngine(habitLearner: learner)
        for ch in keys { _ = engine.handleInput(char: ch) }
        return engine
    }

    func testPickIsReusedOnlyInTheSameContext() {
        let learner = LocalHabitLearner()
        let first = type("vu04y94", with: learner)
        XCTAssertEqual(first.committedChineseSegments.joined(), "現在")
        first.selectChineseCandidate("再", forReading: "ㄗㄞˋ", atSegmentIndex: 1)

        XCTAssertEqual(type("vu04y94", with: learner).committedChineseSegments.joined(), "現再")
        XCTAssertEqual(type("ji3y94", with: learner).committedChineseSegments.joined(), "我在")  // other previous char
    }

    func testPickFadesAndLatestWins() {
        let learner = LocalHabitLearner()
        let day: TimeInterval = 24 * 3600
        learner.recordContextPick(previous: "很", reading: "ㄇㄟˇ", candidate: "美", now: 0)
        XCTAssertEqual(learner.contextPick(previous: "很", reading: "ㄇㄟˇ", now: 6 * day), "美")
        XCTAssertNil(learner.contextPick(previous: "很", reading: "ㄇㄟˇ", now: 8 * day))   // one pick, over a week old

        learner.recordContextPick(previous: "很", reading: "ㄇㄟˇ", candidate: "每", now: 10 * day)
        XCTAssertEqual(learner.contextPick(previous: "很", reading: "ㄇㄟˇ", now: 10 * day), "每")
        learner.addExcludedWord("每")
        XCTAssertNil(learner.contextPick(previous: "很", reading: "ㄇㄟˇ", now: 10 * day))
    }

    func testPersistenceAndOlderFilesAndClear() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("habits.json")
        let learner = LocalHabitLearner()
        learner.recordContextPick(previous: "很", reading: "ㄇㄟˇ", candidate: "美")
        try learner.save(to: url)
        let reloaded = LocalHabitLearner()
        try reloaded.load(from: url)
        XCTAssertEqual(reloaded.contextPick(previous: "很", reading: "ㄇㄟˇ"), "美")

        // A file written before context memory existed has no contextPicks key.
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        json.removeValue(forKey: "contextPicks")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        let older = LocalHabitLearner()
        XCTAssertNoThrow(try older.load(from: url))
        XCTAssertTrue(older.contextPicks.isEmpty)

        reloaded.clearSelectionMemory()
        XCTAssertTrue(reloaded.contextPicks.isEmpty)
    }

    func testForgettingOneLearnedItemLeavesTheRest() {
        let learner = LocalHabitLearner()
        learner.recordChineseSelection(reading: "ㄗㄞˋ", candidate: "再", previousWord: "請")
        learner.recordContextPick(previous: "請", reading: "ㄗㄞˋ", candidate: "再")
        learner.recordChineseSelection(reading: "ㄗㄞˋ", candidate: "在")
        learner.recordChineseSelection(reading: "ㄉㄜ˙", candidate: "得")
        learner.forgetPick(reading: "ㄗㄞˋ", candidate: "再")
        XCTAssertEqual(learner.chinesePreferenceCounts["ㄗㄞˋ"], ["在": 1])
        XCTAssertEqual(learner.chinesePreferenceCounts["ㄉㄜ˙"], ["得": 1])
        XCTAssertNil(learner.contextPick(previous: "請", reading: "ㄗㄞˋ"))
        XCTAssertNil(learner.userBigrams["請"])

        let trie = EnglishTrie()
        learner.recordEnglishUsage(word: "Git", into: trie)
        learner.recordEnglishUsage(word: "docker", into: trie)
        learner.recordEnglishOverChinese(keys: "ui")
        learner.recordEnglishOverChinese(keys: "ui")
        learner.forgetEnglishWord("GIT")
        learner.forgetEnglishWord("ui")
        XCTAssertEqual(learner.englishUsageCounts, ["docker": 1])
        XCTAssertFalse(learner.prefersEnglish(keys: "ui"))
    }
}
