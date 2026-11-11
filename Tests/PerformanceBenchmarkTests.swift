import XCTest
@testable import BilingualBopomofoEngine
@testable import BilingualBopomofoIMK

final class PerformanceBenchmarkTests: XCTestCase {

    func testTrieTopKPrecomputedLookupLatency() {
        let trie = EnglishTrie()
        trie.loadBuiltinCommonWords()
        for i in 0..<2000 {
            trie.insert(word: "syntheticword\(i)", frequency: i)
            trie.insert(word: "devmodule\(i)", frequency: i)
        }

        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<1000 {
            let r1 = trie.predict(prefix: "d", maxCount: 5)
            let r2 = trie.predict(prefix: "deve", maxCount: 3)
            XCTAssertFalse(r1.isEmpty)
            XCTAssertEqual(r2.first?.word, "development")
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        // 2,000 次前綴查詢必須在 25ms 內完成（平均單次 < 0.0125ms = 12.5 微秒）
        XCTAssertLessThan(elapsedMs, 25.0, "Trie lookup took \(elapsedMs)ms, expected < 25ms")
    }

    func testLongSentence150CharsNoQuadraticSlowdown() {
        let engine = DualTrackEngine()
        engine.lifecycleManager.resetTelemetry()

        let start = CFAbsoluteTimeGetCurrent()
        // 先在句首放入一個同音歧義詞「出門戴鑰匙」
        engine.appendChinesePhrase(text: "出門", reading: "ㄔㄨㄇㄣˊ")
        engine.appendChinesePhrase(text: "戴", reading: "ㄉㄞˋ")
        engine.appendChinesePhrase(text: "鑰匙", reading: "ㄧㄠˋㄕˇ")
        XCTAssertEqual(engine.committedChineseSegments[1], "帶")

        // 接著連續輸入 160 個字（模擬超過 150 字的超長句組字）
        for _ in 0..<160 {
            engine.appendChinesePhrase(text: "字", reading: "ㄗˋ")
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
        let invocationsAt160 = engine.lifecycleManager.aneInvocations

        // 因為有 maxContextChars = 16 滑動視窗與已收斂槽位凍結機制：
        // 游標離開「帶」超過 16 個字之後，後面所有的字完全不會再重讀句首的「帶」！
        XCTAssertLessThanOrEqual(invocationsAt160, 16)
        XCTAssertLessThan(elapsedMs, 25.0, "160-char sentence took \(elapsedMs)ms, expected < 25ms")

        // 再多打 200 個字（總長 363 字），對句首槽位的 ANE 呼叫次數必須是 0 次增量！
        for _ in 0..<200 {
            engine.appendChinesePhrase(text: "字", reading: "ㄗˋ")
        }
        XCTAssertEqual(engine.lifecycleManager.aneInvocations, invocationsAt160)
    }

    func testIdleAutoUnloadAndMemoryPressureReclamation() {
        let manager = ANERerankerLifecycleManager()
        manager.idleTimeoutSeconds = 180.0
        XCTAssertTrue(manager.isModelLoaded)

        // 觸發一次評估以建立快取
        let initial = manager.evaluateCandidate(
            prefixContext: "出門",
            reading: "ㄉㄞˋ",
            candidates: ["戴", "帶"],
            suffixContext: "鑰匙"
        )
        XCTAssertEqual(initial, "帶")
        XCTAssertEqual(manager.cache.count, 1)

        // 模擬經過 60 秒（未滿 180 秒閒置門檻）：不卸載
        let notYetIdle = manager.unloadIfIdle(now: manager.lastActivityTimestamp + 60.0)
        XCTAssertFalse(notYetIdle)
        XCTAssertTrue(manager.isModelLoaded)

        // 模擬經過 185 秒（超過 180 秒閒置門檻）：自動卸載模型釋放 ~400MB RAM 並清空快取
        let didUnload = manager.unloadIfIdle(now: manager.lastActivityTimestamp + 185.0)
        XCTAssertTrue(didUnload)
        XCTAssertFalse(manager.isModelLoaded)
        XCTAssertEqual(manager.cache.count, 0)
        XCTAssertEqual(manager.autoUnloadCount, 1)

        // 使用者再次開始打字：自動無感 Lazy Reload 模型並正確完成同音字選字！
        let afterWake = manager.evaluateCandidate(
            prefixContext: "想清楚",
            reading: "ㄗㄞˋ",
            candidates: ["在", "再"],
            suffixContext: "回答我"
        )
        XCTAssertEqual(afterWake, "再")
        XCTAssertTrue(manager.isModelLoaded)

        // 模擬系統記憶體吃緊事件 (Memory Pressure)：立即釋放模型與快取
        manager.handleMemoryPressure()
        XCTAssertFalse(manager.isModelLoaded)
        XCTAssertEqual(manager.cache.count, 0)
        XCTAssertEqual(manager.autoUnloadCount, 2)
    }

    func testResidentMemoryFootprintBudget() {
        let baselineMB = ResourceMonitor.currentResidentMemoryMB()
        XCTAssertGreaterThan(baselineMB, 0.5)

        let engine = DualTrackEngine()
        // 模擬連續高強度打字 2,000 次按鍵與重置
        for _ in 0..<250 {
            for ch in "vu;3fu/ tj3y94cjo6286ji3" {
                _ = engine.handleInput(char: ch)
            }
            _ = engine.handleEnter()
        }

        engine.lifecycleManager.handleMemoryPressure()
        let afterMB = ResourceMonitor.currentResidentMemoryMB()
        let deltaMB = afterMB - baselineMB

        // 確保連續 6,000 次按鍵後記憶體增量低於 10 MB，無任何記憶體洩漏
        XCTAssertLessThan(deltaMB, 10.0, "Memory delta was \(deltaMB) MB, expected < 10 MB")
    }
}
