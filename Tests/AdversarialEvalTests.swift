import XCTest
@testable import MixduoEngine

/// Inputs chosen to trip a specific rule (Tests/Fixtures/adversarial_eval.tsv), reported per category.
/// Fails only below `baseline`; raise it as gaps get fixed.
final class AdversarialEvalTests: XCTestCase {
    static let baseline = 133

    typealias Case = (category: String, expected: String, input: String)
    private static let cases = loadCases("adversarial_eval.tsv")

    /// Rows of a fixture in this file's format: category<TAB>expected<TAB>input, `#` lines skipped.
    static func loadCases(_ file: String) -> [Case] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(file)")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: true).compactMap { line in
            guard !line.hasPrefix("#") else { return nil }
            let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            return parts.count == 3 ? (parts[0], parts[1], parts[2]) : nil
        }
    }

    private static let keyForSymbol: [Character: Character] = Dictionary(
        BopomofoParser.daqianMap.map { ($0.value.symbol, $0.key) }, uniquingKeysWith: { first, _ in first })

    /// Keys for the input: `{…}` readings become Dachen keys, everything else is typed as is.
    static func keys(for input: String) -> String {
        var out = "", reading = "", inBraces = false
        for ch in input {
            switch ch {
            case "{": inBraces = true; reading = ""
            case "}":
                inBraces = false
                out += reading.split(separator: " ").map { syllable -> String in
                    let omitted = syllable.hasSuffix("_")
                    let body = omitted ? syllable.dropLast() : syllable[...]
                    let keys = String(body.compactMap { keyForSymbol[$0] })
                    return "ˊˇˋ˙".contains(body.last!) || omitted ? keys : keys + " "
                }.joined()
            case "␣" where !inBraces: out.append(" ")
            default:
                if inBraces { reading.append(ch) } else { out.append(ch) }
            }
        }
        return out
    }

    static func run(_ keys: String, bigrams: Bool = true) -> String {
        let engine = DualTrackEngine()
        if !bigrams { engine.bigramStore = nil }
        var out = ""
        let collect = { (action: EngineAction?) in
            if let action, case .commitText(let text) = action.type { out += text }
        }
        for ch in keys {
            switch ch {
            case "⌫": collect(engine.handleBackspace())
            case "⏎": collect(engine.handleEnter())
            default: collect(engine.handleInput(char: ch, isShiftPressed: ch.isUppercase))  // capitals come with Shift
            }
        }
        collect(engine.handleEnter())
        return out
    }

    /// Guards the fixture itself: every reading must exist in the lexicon.
    func testFixtureReadingsExist() throws {
        let lexicon = try XCTUnwrap(LexiconStore.shared)
        XCTAssertGreaterThan(Self.cases.count, 100, "adversarial fixture missing")
        for item in Self.cases {
            let groups = item.input.split(separator: "{").dropFirst().compactMap { $0.split(separator: "}").first }
            for group in groups {
                for syllable in group.split(separator: " ") {
                    let reading = String(syllable.hasSuffix("_") ? syllable.dropLast() : syllable)
                    XCTAssertFalse(lexicon.lookup(reading).isEmpty, "\(item.expected): no \(reading)")
                }
            }
        }
    }

    func testAdversarialEvaluation() {
        let passed = Self.evaluate(Self.cases, tag: "adv")
        XCTAssertGreaterThanOrEqual(passed, Self.baseline, "adversarial regression")
    }

    /// Types every case, prints misses and pass rates per category under `[tag]`, returns the number passed.
    static func evaluate(_ cases: [Case], tag: String) -> Int {
        var passed = 0
        var byCategory: [String: (pass: Int, total: Int)] = [:]
        var order: [String] = []
        for item in cases {
            if byCategory[item.category] == nil { order.append(item.category) }
            let actual = run(keys(for: item.input))
            let ok = actual == item.expected
            if ok { passed += 1 } else {
                print("[\(tag)-miss] \(item.category): \(item.expected.debugDescription) got \(actual.debugDescription)")
            }
            byCategory[item.category, default: (0, 0)].total += 1
            if ok { byCategory[item.category, default: (0, 0)].pass += 1 }
        }
        for category in order {
            let c = byCategory[category]!
            print("[\(tag)] \(category) \(c.pass)/\(c.total)")
        }
        print("[\(tag)] total \(passed)/\(cases.count)")
        return passed
    }
}
