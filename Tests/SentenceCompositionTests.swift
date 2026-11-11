import XCTest
import Darwin
@testable import BilingualBopomofoEngine

/// Accuracy and resource benchmark for the McBopomofo-derived lexicon + whole-sentence composition.
final class SentenceCompositionTests: XCTestCase {
    /// Everyday sentences with their standard readings (first tone unmarked, neutral tone ˙).
    static let corpus: [(text: String, readings: String)] = [
        ("我們今天去看電影", "ㄨㄛˇ ㄇㄣ˙ ㄐㄧㄣ ㄊㄧㄢ ㄑㄩˋ ㄎㄢˋ ㄉㄧㄢˋ ㄧㄥˇ"),
        ("明天早上開會", "ㄇㄧㄥˊ ㄊㄧㄢ ㄗㄠˇ ㄕㄤˋ ㄎㄞ ㄏㄨㄟˋ"),
        ("這個問題很重要", "ㄓㄜˋ ㄍㄜ˙ ㄨㄣˋ ㄊㄧˊ ㄏㄣˇ ㄓㄨㄥˋ ㄧㄠˋ"),
        ("謝謝你的幫忙", "ㄒㄧㄝˋ ㄒㄧㄝ˙ ㄋㄧˇ ㄉㄜ˙ ㄅㄤ ㄇㄤˊ"),
        ("我已經吃飽了", "ㄨㄛˇ ㄧˇ ㄐㄧㄥ ㄔ ㄅㄠˇ ㄌㄜ˙"),
        ("請問洗手間在哪裡", "ㄑㄧㄥˇ ㄨㄣˋ ㄒㄧˇ ㄕㄡˇ ㄐㄧㄢ ㄗㄞˋ ㄋㄚˇ ㄌㄧˇ"),
        ("台灣的天氣很熱", "ㄊㄞˊ ㄨㄢ ㄉㄜ˙ ㄊㄧㄢ ㄑㄧˋ ㄏㄣˇ ㄖㄜˋ"),
        ("我們下午三點見面", "ㄨㄛˇ ㄇㄣ˙ ㄒㄧㄚˋ ㄨˇ ㄙㄢ ㄉㄧㄢˇ ㄐㄧㄢˋ ㄇㄧㄢˋ"),
        ("這家餐廳的東西很好吃", "ㄓㄜˋ ㄐㄧㄚ ㄘㄢ ㄊㄧㄥ ㄉㄜ˙ ㄉㄨㄥ ㄒㄧ˙ ㄏㄣˇ ㄏㄠˇ ㄔ"),
        ("他正在準備考試", "ㄊㄚ ㄓㄥˋ ㄗㄞˋ ㄓㄨㄣˇ ㄅㄟˋ ㄎㄠˇ ㄕˋ"),
        ("想清楚再回答我", "ㄒㄧㄤˇ ㄑㄧㄥ ㄔㄨˇ ㄗㄞˋ ㄏㄨㄟˊ ㄉㄚˊ ㄨㄛˇ"),
        ("出門記得帶鑰匙", "ㄔㄨ ㄇㄣˊ ㄐㄧˋ ㄉㄜ˙ ㄉㄞˋ ㄧㄠˋ ㄕ˙"),
        ("電腦突然當機了", "ㄉㄧㄢˋ ㄋㄠˇ ㄊㄨ ㄖㄢˊ ㄉㄤˋ ㄐㄧ ㄌㄜ˙"),
        ("我覺得這樣比較好", "ㄨㄛˇ ㄐㄩㄝˊ ㄉㄜ˙ ㄓㄜˋ ㄧㄤˋ ㄅㄧˇ ㄐㄧㄠˋ ㄏㄠˇ"),
        ("學生在圖書館讀書", "ㄒㄩㄝˊ ㄕㄥ ㄗㄞˋ ㄊㄨˊ ㄕㄨ ㄍㄨㄢˇ ㄉㄨˊ ㄕㄨ"),
        ("你什麼時候有空", "ㄋㄧˇ ㄕㄣˊ ㄇㄜ˙ ㄕˊ ㄏㄡˋ ㄧㄡˇ ㄎㄨㄥˋ"),
        ("這件事情要盡快處理", "ㄓㄜˋ ㄐㄧㄢˋ ㄕˋ ㄑㄧㄥˊ ㄧㄠˋ ㄐㄧㄣˇ ㄎㄨㄞˋ ㄔㄨˇ ㄌㄧˇ"),
        ("公司明年會擴大營業", "ㄍㄨㄥ ㄙ ㄇㄧㄥˊ ㄋㄧㄢˊ ㄏㄨㄟˋ ㄎㄨㄛˋ ㄉㄚˋ ㄧㄥˊ ㄧㄝˋ"),
        ("祝你生日快樂", "ㄓㄨˋ ㄋㄧˇ ㄕㄥ ㄖˋ ㄎㄨㄞˋ ㄌㄜˋ"),
        ("我晚點再回你訊息", "ㄨㄛˇ ㄨㄢˇ ㄉㄧㄢˇ ㄗㄞˋ ㄏㄨㄟˊ ㄋㄧˇ ㄒㄩㄣˋ ㄒㄧˊ"),
    ]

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

    func testUnknownSyllableIsKeptNotDropped() {
        let out = SentenceComposer.compose(readings: ["ㄨㄛˇ", "ㄅㄧㄤ"], lookup: lexicon.lookup)
        XCTAssertEqual(out.map(\.word).joined(), "我ㄅㄧㄤ")
    }

    /// Reports character accuracy; fails only below a floor so the number can be tracked as the engine improves.
    func testWholeSentenceAccuracy() {
        var correctChars = 0, totalChars = 0, exactSentences = 0
        var misses: [String] = []
        for item in Self.corpus {
            let readings = item.readings.split(separator: " ").map(String.init)
            let output = SentenceComposer.compose(readings: readings, lookup: lexicon.lookup).map(\.word).joined()
            let expected = Array(item.text), actual = Array(output)
            totalChars += expected.count
            correctChars += zip(expected, actual).filter { $0 == $1 }.count
            if output == item.text { exactSentences += 1 } else { misses.append("\(item.text) → \(output)") }
        }
        let charAccuracy = Double(correctChars) / Double(totalChars)
        print("[accuracy] chars \(String(format: "%.1f", charAccuracy * 100))%  sentences \(exactSentences)/\(Self.corpus.count)")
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
