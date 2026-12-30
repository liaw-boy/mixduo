import XCTest
@testable import MixduoEngine

/// Random keys instead of fixed sentences. The seed is fixed so a failure can be repeated;
/// `MIXDUO_SEED=<number> swift test --filter RandomTypingTests` types something else.
final class RandomTypingTests: XCTestCase {
    private struct SplitMix: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    private static let chunks = [
        "ji3", "su3", "cl3", "2k7", "g4", "5j/ ", "rup wu0 ", "hello ", "iphone", "PDF", "Kevin", "3.5 ", "5/4", "2026", "12:30",
        "->", "<->", "<- ", "=>", "...", "-- ", "(c)", "(tm)", "<", ">", "?", "'", "[", "]", "`", "`1", "`` 3", " ", "1", "9", "-", "=", "/", "~", "中",
    ]

    func testRandomTypingKeepsTheCompositionConsistent() {
        let seed = ProcessInfo.processInfo.environment["MIXDUO_SEED"].flatMap(UInt64.init) ?? 20261230
        var random = SplitMix(state: seed)
        for round in 0..<400 {
            let engine = DualTrackEngine()
            engine.autoPairBrackets = .random(using: &random)
            engine.halfWidthPunctuation = .random(using: &random)
            engine.spaceOpensCandidates = .random(using: &random)
            engine.useHomeRowSelectionKeys = .random(using: &random)
            var typed: [String] = []
            for _ in 0..<25 {
                let step: String
                switch Int.random(in: 0..<20, using: &random) {
                case 0: step = "<left>"; _ = engine.handleLeftArrow(isShiftPressed: .random(using: &random))
                case 1: step = "<right>"; _ = engine.handleRightArrow(isShiftPressed: .random(using: &random))
                case 2: step = "<down>"; _ = engine.handleDownArrow()
                case 3: step = "<up>"; _ = engine.handleUpArrow()
                case 4, 5: step = "<delete>"; _ = engine.handleBackspace()
                case 6: step = "<esc>"; _ = engine.handleEscape()
                case 7: step = "<tab>"; _ = engine.handleTab()
                case 8: step = "<option>≠"; _ = engine.insertSymbol("≠")
                case 9: step = "<enter>"; _ = engine.handleEnter()
                default:
                    step = Self.chunks.randomElement(using: &random)!
                    for key in step { _ = engine.handleInput(char: key, isShiftPressed: key.isUppercase || "<>?~(".contains(key)) }
                }
                typed.append(step)
                // Picking another form of a symbol changes that segment only.
                if step == "<down>", engine.mode == .candidateSelecting, let target = engine.selectingTargetIndex,
                   engine.committedReadings.indices.contains(target), engine.committedReadings[target].isEmpty,
                   PunctuationAndSymbolTable.variants(of: engine.committedChineseSegments[target]) != nil {
                    var expected = engine.committedChineseSegments
                    let pick = Int.random(in: 0..<min(3, engine.activeCandidates.count), using: &random)
                    expected[target] = engine.activeCandidates[pick]
                    _ = engine.selectCandidateInCurrentPage(pick)
                    typed.append("<pick \(pick)>")
                    guard engine.committedChineseSegments == expected else {
                        return XCTFail("seed \(seed) round \(round): \(typed) -> \(engine.committedChineseSegments), not \(expected)")
                    }
                }
                let segments = engine.committedChineseSegments
                let consistent = (0...segments.count).contains(engine.cursorIndex)
                    && !segments.contains("")
                    && engine.committedReadings.count == segments.count
                    && (engine.mode != .candidateSelecting || engine.activeCandidates.indices.contains(engine.selectedCandidateIndex))
                    && (engine.selectionRange.map { $0.lowerBound >= 0 && $0.upperBound <= segments.count } ?? true)
                guard consistent else {
                    return XCTFail("seed \(seed) round \(round): \(typed) -> \(segments) readings \(engine.committedReadings) cursor \(engine.cursorIndex) mode \(engine.mode)")
                }
            }
            // Everything typed can be deleted again: one press removes at least one key or segment.
            _ = engine.handleEscape()
            var left = engine.rawInputBuffer.count + engine.committedChineseSegments.count
            while left > 0 {
                _ = engine.handleBackspace()
                let now = engine.rawInputBuffer.count + engine.committedChineseSegments.count
                guard now < left else { return XCTFail("seed \(seed) round \(round): delete is stuck after \(typed)") }
                left = now
            }
        }
    }
}
