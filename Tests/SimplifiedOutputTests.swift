import XCTest
@testable import MixduoEngine
@testable import MixduoIMK

final class SimplifiedOutputTests: XCTestCase {
    private func commit(_ text: String, simplified: Bool = true, browser: Bool = false) -> String? {
        let floating = FloatingCandidateController()
        floating.simplifiedOutput = simplified
        return floating.applyCommit(text: text, bundleIdentifier: browser ? "com.google.Chrome" : nil).insertText
    }

    func testChineseIsConvertedInBothCompositionModes() {
        XCTAssertEqual(commit("我們後來發現這個軟體"), "我们后来发现这个软体")
        XCTAssertEqual(commit("頭髮", browser: true), "头发")
        XCTAssertEqual(commit("我用 Mac 開會 3.5 小時"), "我用 Mac 开会 3.5 小时")
    }

    func testOffByDefault() {
        XCTAssertEqual(commit("我們", simplified: false), "我們")
        XCTAssertFalse(MixduoSettings().simplifiedOutput)
        XCTAssertFalse(FloatingCandidateController().simplifiedOutput)
    }

    func testEverythingElseIsUntouched() {
        for text in ["", "hello, world", "user@example.com\nline 2", "ㄨㄛˇ ㄞˋ ˙", "3.5", "\u{1F600}\u{2764}\u{FE0F}"] + PunctuationAndSymbolTable.symbolPaletteCandidates {
            XCTAssertEqual(commit(text), text)
        }
    }

    func testCandidatesCompositionAndLearningStayTraditional() {
        let learner = LocalHabitLearner()
        let engine = DualTrackEngine(habitLearner: learner)
        let floating = FloatingCandidateController()
        var settings = MixduoSettings()
        settings.simplifiedOutput = true
        settings.apply(to: engine, shiftDetector: ShiftTapDetector(policy: .off), floatingController: floating)
        for _ in 0..<3 {
            for ch in "vu;45j3ej03z03u/4jp4wu6" { _ = engine.handleInput(char: ch) }
            let update = floating.applyCompositionUpdate(composingText: engine.committedChineseSegments.joined(), chineseCandidates: engine.activeCandidates)
            XCTAssertEqual(update.setMarkedText, engine.committedChineseSegments.joined())
            XCTAssertEqual(floating.state.chineseCandidates, engine.activeCandidates)
            guard case .commitText(let text)? = engine.handleEnter()?.type else { return XCTFail("no commit") }
            _ = floating.applyCommit(text: text)
            XCTAssertNotEqual(SimplifiedChinese.convert(text), text, "the sample must hold a character that changes: \(text)")
            XCTAssertTrue(learner.habitualSentences.values.allSatisfy { SimplifiedChinese.convert($0.sentence) != $0.sentence }, "\(learner.habitualSentences)")
        }
        XCTAssertFalse(learner.habitualSentences.isEmpty)
    }

    func testOlderSettingsLoadWithItOff() throws {
        let old = try JSONDecoder().decode(MixduoSettings.self, from: Data(#"{"aiCorrection":false}"#.utf8))
        XCTAssertFalse(old.aiCorrection)
        XCTAssertFalse(old.simplifiedOutput)
    }
}
