import XCTest
@testable import MixduoEngine

/// Long, mixed typing sessions on one engine: Chinese, English, numbers, symbols, editing keys and typo
/// corrections interleaved, checking state invariants after every key. Seeded, so failures reproduce.
final class StressTypingTests: XCTestCase {
    private struct SplitMix64: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Dachen keys (bopomofo + tones) and the keys around them that also produce text.
    private static let dachenKeys = Array("1qaz2wsxedcrfv5tgbyhnujm8ik,9ol.0p;/-34 67")
    private static let symbolKeys = Array("!@#$%^&*()_+{}|:\"<>?~`[]\\'=")
    private static let realInputs = [
        "ji3", "ul4", "su3", "hk4g4gj bj4z83", "rurup ", "uwu0 ", "284ru8 ", "1930su06",
        "hello ", "iphone ", "docker ", "3.5 ", "2026 ", "5/4", "ji3hello ", "chromeji3", "capslock",
    ]

    private static func isComposing(_ engine: DualTrackEngine) -> Bool {
        !engine.rawInputBuffer.isEmpty || !engine.committedChineseSegments.isEmpty
    }

    private func checkInvariants(_ engine: DualTrackEngine, step: Int, file: StaticString = #filePath, line: UInt = #line) {
        let count = engine.committedChineseSegments.count
        XCTAssertTrue((0...count).contains(engine.cursorIndex), "step \(step): cursor \(engine.cursorIndex) outside 0...\(count)", file: file, line: line)
        XCTAssertEqual(engine.committedReadings.count, count, "step \(step): readings and segments out of step", file: file, line: line)
        if let range = engine.selectionRange {
            XCTAssertTrue(range.lowerBound >= 0 && range.upperBound <= count, "step \(step): selection \(range) outside \(count)", file: file, line: line)
        }
        if let target = engine.selectingTargetIndex, engine.mode == .candidateSelecting {
            XCTAssertTrue(target < max(count, 1), "step \(step): selecting index \(target) outside \(count)", file: file, line: line)
        }
        XCTAssertTrue(engine.manuallySelectedIndices.allSatisfy { $0 < count }, "step \(step): stale manual pick index", file: file, line: line)
    }

    private func checkCommit(_ action: EngineAction?, step: Int, file: StaticString = #filePath, line: UInt = #line) {
        guard let action, case .commitText(let text) = action.type else { return }
        XCTAssertFalse(text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) && $0 != "\n" },
                       "step \(step): control character in commit \(text.debugDescription)", file: file, line: line)
    }

    /// One engine, tens of thousands of random keys: never crash, keep state consistent, stay fast.
    func testLongMixedSessionKeepsInvariantsAndStaysFast() {
        var durations: [Double] = []
        let steps = 20_000
        for seed: UInt64 in [20261203, 1, 2, 3, 4] {
            var rng = SplitMix64(state: seed)
            let engine = DualTrackEngine()
            for step in 0..<steps {
                let roll = Int.random(in: 0..<100, using: &rng)
                let start = DispatchTime.now().uptimeNanoseconds
                var action: EngineAction?
                switch roll {
                case 0..<45: action = engine.handleInput(char: Self.dachenKeys.randomElement(using: &rng)!)
                case 45..<52: action = engine.handleInput(char: Self.symbolKeys.randomElement(using: &rng)!)
                case 52..<55: action = engine.handleInput(char: Character(String(Self.dachenKeys.filter(\.isLetter).randomElement(using: &rng)!).uppercased()), isShiftPressed: true)
                case 55..<62:
                    for ch in Self.realInputs.randomElement(using: &rng)! { action = engine.handleInput(char: ch); checkCommit(action, step: step) }
                case 62..<72: action = engine.handleBackspace()
                case 72..<75: action = engine.handleEnter()
                case 75..<77: action = engine.handleTab()
                case 77..<79: action = engine.handleEscape()
                case 79..<82: action = engine.handleLeftArrow(isShiftPressed: Bool.random(using: &rng))
                case 82..<85: action = engine.handleRightArrow(isShiftPressed: Bool.random(using: &rng))
                case 85..<89: action = engine.handleDownArrow()
                case 89..<91: action = engine.handleUpArrow()
                case 91..<93: action = engine.nextCandidatePage()
                case 93..<94: action = engine.previousCandidatePage()
                case 94..<97: action = engine.selectCandidateInCurrentPage(Int.random(in: 0..<9, using: &rng))
                case 97..<98: action = engine.handleRawCommit()
                default: engine.togglePureEnglishMode(); if engine.mode == .pureEnglish, Bool.random(using: &rng) { engine.togglePureEnglishMode() }
                }
                durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
                checkCommit(action, step: step)
                checkInvariants(engine, step: step)

                // Enter must always end the composition.
                if step % 500 == 499 {
                    if engine.mode == .pureEnglish { engine.togglePureEnglishMode() }
                    // First Enter may only confirm a candidate, symbol or Shift-selection (as in Apple Zhuyin).
                    for _ in 0..<3 where Self.isComposing(engine) { checkCommit(engine.handleEnter(), step: step) }
                    XCTAssertFalse(Self.isComposing(engine), "step \(step): Enter left composition \(engine.committedChineseSegments)")
                }
            }
        }
        durations.sort()
        let p99 = durations[durations.count * 99 / 100]
        let worst = durations.last!
        print("[stress] \(durations.count) actions, p50 \(String(format: "%.3f", durations[durations.count / 2])) ms, p99 \(String(format: "%.3f", p99)) ms, max \(String(format: "%.1f", worst)) ms")
        // Debug build; a release build is several times faster. 30 ms is visibly laggy typing.
        // Wall-clock: skipped on shared CI runners, where load makes it flaky.
        if ProcessInfo.processInfo.environment["CI"] == nil {
            XCTAssertLessThan(p99, 30, "p99 key latency")
        }
    }

    /// Typing junk and deleting it with Backspace must leave the engine as if the junk was never typed.
    func testTypoDeletedWithBackspaceThenRetypedMatchesCleanTyping() {
        var rng = SplitMix64(state: 7)
        let engine = DualTrackEngine()
        let twin = DualTrackEngine()  // same inputs minus the typos, so learning stays identical on both
        let cases = MixedTypingEvalTests.cases.map(\.keys) + ["hk4g4gj bj4z83", "ji3ul4", "53u.3", "542j4", "5/4zj3"]
        let junkKeys = Array("1qaz2wsxedcrfv5tgbyhnujm8ik,9ol.0p;/-")  // no tone, space or Enter: nothing gets committed

        for round in 0..<300 {
            let keys = cases[round % cases.count]
            var clean = ""
            for ch in keys { if case .commitText(let t) = twin.handleInput(char: ch).type { clean += t } }
            if let a = twin.handleEnter(), case .commitText(let t) = a.type { clean += t }

            for _ in 0..<Int.random(in: 1...8, using: &rng) {
                checkCommit(engine.handleInput(char: junkKeys.randomElement(using: &rng)!), step: round)
            }
            var presses = 0
            while Self.isComposing(engine) && presses < 200 {
                _ = engine.handleBackspace()
                presses += 1
            }
            XCTAssertFalse(Self.isComposing(engine), "round \(round): Backspace never emptied the composition")
            checkInvariants(engine, step: round)

            var out = ""
            for ch in keys { if case .commitText(let t) = engine.handleInput(char: ch).type { out += t } }
            if let a = engine.handleEnter(), case .commitText(let t) = a.type { out += t }
            XCTAssertEqual(out, clean, "round \(round): \(keys.debugDescription) after a deleted typo")
        }
    }

    /// Mid-sentence: a wrong syllable is completed, removed with one Backspace, and the sentence continues.
    func testWrongSyllableRemovedMidSentence() {
        let cases: [(before: String, wrong: String, after: String)] = [
            ("ji3", "vu4", "ul4"),              // 我 [細] 要 → 我要
            ("hk4g4", "ru8 ", "gj bj4z83"),     // 測試 [家] 輸入法
            ("ji3ul4", "xu4", " zoom "),        // 我要 [氣]  zoom
            ("rup ", "su3", "ru6"),             // 基 [你] 金 (tone keys differ)
        ]
        for c in cases {
            let clean = MixedTypingEvalTests.run(c.before + c.after)
            let engine = DualTrackEngine()
            var out = ""
            for ch in c.before + c.wrong { if case .commitText(let t) = engine.handleInput(char: ch).type { out += t } }
            let segmentsWithTypo = engine.committedChineseSegments.joined()
            // The tone key completed the wrong syllable, so one Backspace removes its whole character (as Apple Zhuyin does).
            XCTAssertTrue(engine.rawInputBuffer.isEmpty, "\(c.wrong) should be a complete syllable")
            _ = engine.handleBackspace()
            for ch in c.after { if case .commitText(let t) = engine.handleInput(char: ch).type { out += t } }
            if let a = engine.handleEnter(), case .commitText(let t) = a.type { out += t }
            XCTAssertEqual(out, clean, "\(c.before)+\(c.wrong)+⌫+\(c.after) (composition with typo was \(segmentsWithTypo))")
        }
    }
}
