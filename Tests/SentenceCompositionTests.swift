import XCTest
import Darwin
@testable import MixduoEngine

/// Accuracy and resource benchmark for the McBopomofo-derived lexicon + whole-sentence composition.
final class SentenceCompositionTests: XCTestCase {
    /// Evaluation set (Tests/Fixtures/composition_eval.tsv): tag, sentence, readings as typed in Taiwan
    /// (first tone unmarked, neutral tone ˙). Fictional sentences; see Tools/make_eval_readings.py.
    static let corpus: [(tag: String, text: String, readings: String)] = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/composition_eval.tsv")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard !line.hasPrefix("#"), f.count == 3 else { return nil }
            return (String(f[0]), String(f[1]), String(f[2]))
        }
    }()

    private var lexicon: LexiconStore!

    override func setUpWithError() throws {
        lexicon = try XCTUnwrap(LexiconStore.shared, "bundled lexicon.tsv missing; run Tools/build_lexicon.py")
    }

    func testLookupIsSortedByFrequency() {
        XCTAssertEqual(lexicon.lookup("ㄨㄛˇ").first?.word, "我")
        XCTAssertEqual(Array(lexicon.lookup("ㄗㄞˋ").prefix(2).map(\.word)), ["在", "再"])
        XCTAssertTrue(lexicon.lookup("ㄒㄧㄤˇ ㄑㄧㄥ ㄔㄨˇ").contains { $0.word == "想清楚" })
        XCTAssertTrue(lexicon.lookup("ㄅㄚ ㄅㄚ ㄅㄚ ㄅㄚ").isEmpty)
        XCTAssertTrue(lexicon.lookup("").isEmpty)
        XCTAssertGreaterThan(lexicon.entryCount, 150_000)
    }

    func testHomophoneRefinerUsesContextAndKeepsWordsIntact() {
        let r = { (text: String, readings: String) in
            HomophoneRefiner.refine(chars: text.map(String.init), readings: readings.split(separator: " ").map(String.init)).joined()
        }
        XCTAssertEqual(r("先吃飯在出發", "ㄒㄧㄢ ㄔ ㄈㄢˋ ㄗㄞˋ ㄔㄨ ㄈㄚ"), "先吃飯再出發")
        XCTAssertEqual(r("慢慢的走", "ㄇㄢˋ ㄇㄢˋ ㄉㄜ˙ ㄗㄡˇ"), "慢慢地走")
        XCTAssertEqual(r("我覺得好", "ㄨㄛˇ ㄐㄩㄝˊ ㄉㄜ˙ ㄏㄠˇ"), "我覺得好")  // no evidence: 得 is not turned into 的
    }

    func testUnknownSyllableIsKeptNotDropped() {
        let out = SentenceComposer.compose(readings: ["ㄨㄛˇ", "ㄅㄧㄤ"], lookup: lexicon.lookup)
        XCTAssertEqual(out.map(\.word).joined(), "我ㄅㄧㄤ")
    }

    /// Reports character and sentence accuracy (overall and per homophone tag); fails only below floors
    /// so the numbers can be tracked as the lexicon and engine improve.
    func testWholeSentenceAccuracy() {
        XCTAssertGreaterThan(Self.corpus.count, 90, "evaluation fixture missing")
        var correctChars = 0, totalChars = 0, exactSentences = 0
        var byTag: [String: (ok: Int, total: Int)] = [:]
        var misses: [String] = []
        for item in Self.corpus {
            let readings = item.readings.split(separator: " ").map(String.init)
            XCTAssertEqual(readings.count, item.text.count, item.text)
            let composed = SentenceComposer.compose(readings: readings, lookup: lexicon.lookup).map(\.word).joined()
            let output = HomophoneRefiner.refine(chars: composed.map(String.init), readings: readings).joined()
            let expected = Array(item.text), actual = Array(output)
            totalChars += expected.count
            correctChars += zip(expected, actual).filter { $0 == $1 }.count
            let ok = output == item.text
            if ok { exactSentences += 1 } else { misses.append("\(item.text) → \(output)") }
            let tag = item.tag.isEmpty ? "一般" : item.tag
            byTag[tag, default: (0, 0)].ok += ok ? 1 : 0
            byTag[tag, default: (0, 0)].total += 1
        }
        let charAccuracy = Double(correctChars) / Double(totalChars)
        print("[accuracy] chars \(String(format: "%.1f", charAccuracy * 100))%  sentences \(exactSentences)/\(Self.corpus.count)")
        for (tag, v) in byTag.sorted(by: { $0.key < $1.key }) { print("[accuracy] \(tag) \(v.ok)/\(v.total)") }
        misses.forEach { print("[miss] \($0)") }
        XCTAssertGreaterThan(charAccuracy, 0.85)
    }

    func testResourceUsage() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "lexicon", withExtension: "tsv"))
        let before = residentMemoryMB()
        let loadStart = Date()
        let store = try LexiconStore(url: url)
        let loadMs = Date().timeIntervalSince(loadStart) * 1000

        let readings = Self.corpus.flatMap { $0.readings.split(separator: " ").map(String.init) }
        let composeStart = Date()
        for item in Self.corpus {
            _ = SentenceComposer.compose(readings: item.readings.split(separator: " ").map(String.init), lookup: store.lookup)
        }
        let perSyllableMs = Date().timeIntervalSince(composeStart) * 1000 / Double(readings.count)
        let after = residentMemoryMB()

        print("[resources] load \(String(format: "%.0f", loadMs)) ms, compose \(String(format: "%.3f", perSyllableMs)) ms/syllable, +\(String(format: "%.1f", after - before)) MB resident")
        XCTAssertLessThan(loadMs, 500)
        XCTAssertLessThan(perSyllableMs, 5)
        XCTAssertLessThan(after - before, 50)
    }

    private func residentMemoryMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
    }
}
