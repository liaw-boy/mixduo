import XCTest
@testable import BilingualBopomofoEngine
@testable import BilingualBopomofoIMK

final class AdvancedFeaturesTests: XCTestCase {

    func testInvertedBopomofoKeystrokeRepair() {
        let engine = DualTrackEngine()

        // 雙手快打顛倒：把「我 (ji3: ㄨㄛˇ)」打成「ij3 (ㄛㄨˇ)」
        for ch in "ij3" {
            _ = engine.handleInput(char: ch)
        }
        XCTAssertEqual(engine.committedChineseSegments, ["我"])

        engine.reset()
        // 把「想 (vu;3: ㄒㄧㄤˇ)」打成「u;v3 (ㄧㄤㄒˇ)」
        for ch in "u;v3" {
            _ = engine.handleInput(char: ch)
        }
        XCTAssertEqual(engine.committedChineseSegments, ["想"])
    }

    func testChineseEnglishAutoSpacing() {
        XCTAssertEqual(
            ChineseEnglishAutoSpacer.format("今天review程式碼"),
            "今天 review 程式碼"
        )
        XCTAssertEqual(
            ChineseEnglishAutoSpacer.format("用Chrome開API文件，很順暢！"),
            "用 Chrome 開 API 文件，很順暢！"
        )

        // 引擎整合測試：先打中文「你 (su3)」接著直接打英文「deve」按 Tab
        let engine = DualTrackEngine()
        for ch in "su3deve" {
            _ = engine.handleInput(char: ch)
        }
        let tabAction = engine.handleTab()
        XCTAssertEqual(tabAction?.type, .commitText("你 development "))
    }

    func testCustomPhraseAndSnippetExpansion() throws {
        let engine = DualTrackEngine()

        // 1. 測試打字途中 Shift + Left 圈選新詞
        let extracted = engine.customPhraseManager.extractSelectionForPhrase(
            from: ["晶", "晶", "輸", "入", "法"],
            cursorOffsetFromEnd: 3,
            length: 2
        )
        XCTAssertEqual(extracted, "晶晶")

        // 2. 測試自訂中文詞優先權與 JSON 持久化
        engine.customPhraseManager.addCustomChinesePhrase(reading: "ㄋㄧˇ", phrase: "妳")
        for ch in "su3" {
            _ = engine.handleInput(char: ch)
        }
        XCTAssertEqual(engine.committedChineseSegments, ["妳"])

        // 3. 測試 ~~ 快捷文字展開
        engine.reset()
        engine.customPhraseManager.addSnippet(trigger: "mail", expansion: "user@example.com")
        for ch in "~~mail" {
            _ = engine.handleInput(char: ch)
        }
        let enterAction = engine.handleEnter()
        XCTAssertEqual(enterAction?.type, .commitText("user@example.com"))

        // 4. 驗證 JSON 存取
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("custom_phrases_test.json")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        try engine.customPhraseManager.save(to: tempURL)

        let reloaded = CustomPhraseManager()
        try reloaded.load(from: tempURL)
        XCTAssertEqual(reloaded.matchSnippet(trigger: "~~mail"), "user@example.com")
        XCTAssertEqual(reloaded.lookupChinesePhrases(reading: "ㄋㄧˇ").first, "妳")
    }

    func testANERerankerLifecycleAndLRUCache() {
        let manager = ANERerankerLifecycleManager()
        XCTAssertTrue(manager.isModelLoaded)

        // 第一次推論：觸發 ANE 並寫入快取
        let firstWinner = manager.evaluateCandidate(
            prefixContext: "出門",
            reading: "ㄉㄞˋ",
            candidates: ["戴", "帶"],
            suffixContext: "鑰匙"
        )
        XCTAssertEqual(firstWinner, "帶")
        XCTAssertEqual(manager.aneInvocations, 1)
        XCTAssertEqual(manager.cacheHits, 0)

        // 第二次相同上下文推論：直接命中 LRU Cache，0 次額外 ANE 呼叫
        let secondWinner = manager.evaluateCandidate(
            prefixContext: "出門",
            reading: "ㄉㄞˋ",
            candidates: ["戴", "帶"],
            suffixContext: "鑰匙"
        )
        XCTAssertEqual(secondWinner, "帶")
        XCTAssertEqual(manager.aneInvocations, 1)
        XCTAssertEqual(manager.cacheHits, 1)

        // 關閉 AI 選字修正：立即釋放模型與清空快取
        manager.disable()
        XCTAssertFalse(manager.isModelLoaded)
        XCTAssertEqual(manager.cache.count, 0)
    }

    func testMeowBouncerCatDetection() {
        let bouncer = MeowBouncer()
        let baseTime: TimeInterval = 1000.0
        let catKeys: [Character] = ["a", "s", "d", "f", "g", "h"]

        var lastDecision: MeowBouncerDecision = .allow
        for (i, key) in catKeys.enumerated() {
            lastDecision = bouncer.processKey(
                char: key,
                timestamp: baseTime + Double(i) * 0.020
            )
        }

        XCTAssertTrue(bouncer.isLocked)
        XCTAssertEqual(lastDecision, .locked(reason: .rapidAdjacentKeyCluster))

        // 鎖定期間任何一般輸入都被攔截
        let blocked = bouncer.processKey(char: "a", timestamp: baseTime + 1.0)
        XCTAssertEqual(blocked, .locked(reason: .rapidAdjacentKeyCluster))

        // 按下 Option + Escape (keyCode 53) 解鎖
        let unlocked = bouncer.processKey(
            char: "\u{1B}",
            timestamp: baseTime + 2.0,
            isOptionPressed: true,
            keyCode: 53
        )
        XCTAssertEqual(unlocked, .unlocked)
        XCTAssertFalse(bouncer.isLocked)
    }

    func testShiftTapDetectorPolicies() {
        // 1. 華碩風格：單擊任一 Shift 即切換，但按住 Shift 打大寫字母不觸發
        let asusDetector = ShiftTapDetector(policy: .singleTapEitherShift)
        asusDetector.registerShiftDown(side: .left, timestamp: 10.0)
        asusDetector.registerOtherKeyDown(timestamp: 10.05) // 期間按了 A
        XCTAssertFalse(asusDetector.registerShiftUp(side: .left, timestamp: 10.10))

        // 單獨輕點一下左 Shift
        asusDetector.registerShiftDown(side: .left, timestamp: 11.0)
        XCTAssertTrue(asusDetector.registerShiftUp(side: .left, timestamp: 11.08))

        // 2. ZingIME 防誤觸風格：雙擊右 Shift 才切換
        let zingDetector = ShiftTapDetector(policy: .doubleTapRightShift)
        zingDetector.registerShiftDown(side: .right, timestamp: 20.0)
        XCTAssertFalse(zingDetector.registerShiftUp(side: .right, timestamp: 20.05))
        zingDetector.registerShiftDown(side: .right, timestamp: 20.15)
        XCTAssertTrue(zingDetector.registerShiftUp(side: .right, timestamp: 20.20))
    }

    func testFloatingCompositionForChromeFacebook() {
        let controller = FloatingCandidateController()

        // 一般原生 App (Apple Notes) 採用行內組字 (setMarkedText != nil)
        let notesCmd = controller.applyCompositionUpdate(
            composingText: "intel",
            englishPrediction: "intelligence",
            bundleIdentifier: "com.apple.Notes"
        )
        XCTAssertEqual(notesCmd.setMarkedText, "intel")
        XCTAssertTrue(notesCmd.showFloatingWindow)

        // Google Chrome (Facebook 貼文框) 自動啟用浮動組字窗，組字期間不送 setMarkedText 給網頁
        let chromeCmd = controller.applyCompositionUpdate(
            composingText: "intel",
            englishPrediction: "intelligence",
            bundleIdentifier: "com.google.Chrome"
        )
        XCTAssertNil(chromeCmd.setMarkedText)
        XCTAssertTrue(chromeCmd.showFloatingWindow)

        // 按下 Tab 定稿時一次送出 insertText，徹底杜絕 intelintelligence 重複貼字
        let commitCmd = controller.applyCommit(
            text: "intelligence ",
            bundleIdentifier: "com.google.Chrome"
        )
        XCTAssertEqual(commitCmd.insertText, "intelligence ")
    }
}
