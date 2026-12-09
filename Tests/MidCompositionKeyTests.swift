import XCTest
@testable import MixduoEngine

/// Every printable key, with and without Shift and Control, pressed in the middle of a composition, then Enter:
/// nothing crashes, state stays consistent, Chinese already shown is not lost, and the engine ends idle.
final class MidCompositionKeyTests: XCTestCase {
    /// Half-typed states: a bopomofo syllable, Chinese + syllable, English, numbers, a Shift run, candidates.
    private static let states: [(name: String, keys: String, candidates: Bool)] = [
        ("half syllable", "ji", false), ("Chinese", "ji3", false), ("Chinese + half syllable", "ji3ul", false),
        ("Chinese + English", "ji3doc", false), ("English", "hello", false), ("number", "2026", false),
        ("Chinese + number", "ji325", false), ("decimal", "3.", false), ("Shift run", "CP", false),
        ("Chinese + Shift run", "ji3AP", false), ("candidates open", "ji3ul4", true), ("cursor moved left", "ji3ul4", false),
    ]

    private static func han(_ s: String) -> Int { s.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count }

    func testEveryKeyMidCompositionKeepsTextAndState() {
        let keys = (32...126).map { Character(UnicodeScalar($0)!) }
        var failures: [String] = []
        for state in Self.states {
            for key in keys {
                for (shift, ctrl) in [(false, false), (true, false), (false, true)] {
                    let engine = DualTrackEngine()
                    var out = ""
                    let collect = { (a: EngineAction?) in if let a, case .commitText(let t) = a.type { out += t } }
                    for ch in state.keys { collect(engine.handleInput(char: ch, isShiftPressed: ch.isUppercase)) }
                    if state.candidates { collect(engine.handleDownArrow()) }
                    if state.name == "cursor moved left" { collect(engine.handleLeftArrow()) }
                    let shown = engine.committedChineseSegments.joined()
                    let action = engine.handleInput(char: key, isShiftPressed: shift || key.isUppercase, isCtrlPressed: ctrl)
                    collect(action)
                    let count = engine.committedChineseSegments.count
                    let label = "\(state.name) + \(shift ? "⇧" : "")\(ctrl ? "⌃" : "")\(key.debugDescription)"
                    if !(0...count).contains(engine.cursorIndex) || engine.committedReadings.count != count {
                        failures.append("\(label): inconsistent state"); continue
                    }
                    // Enter in a candidate or symbol window only confirms the pick; the next Enter sends.
                    for _ in 0..<3 where !engine.rawInputBuffer.isEmpty || !engine.committedChineseSegments.isEmpty || engine.mode == .candidateSelecting {
                        collect(engine.handleEnter())
                    }
                    if action.type == .passThrough, Self.han(out) == 0, !shown.isEmpty, Self.han(shown) > 0 {
                        failures.append("\(label): passed through and dropped \(shown)")
                    } else if Self.han(out) < Self.han(shown) {
                        failures.append("\(label): shown \(shown), committed \(out.debugDescription)")
                    }
                    if !engine.rawInputBuffer.isEmpty || !engine.committedChineseSegments.isEmpty || engine.mode == .candidateSelecting {
                        failures.append("\(label): not idle after Enter")
                    }
                }
            }
        }
        XCTAssertTrue(failures.isEmpty, "\(failures.count) failures:\n" + failures.prefix(40).joined(separator: "\n"))
    }
}
