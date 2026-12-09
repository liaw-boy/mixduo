import XCTest
@testable import MixduoEngine

/// 300 fictional mixed Chinese-English sentences (Tests/Fixtures/mixed_eval.tsv, from mixed_eval_sentences.txt via
/// Tools/make_mixed_eval.py), typed as real keys and reported per category. Fails only below `baseline`.
final class MixedSentenceEvalTests: XCTestCase {
    static let baseline = 255

    func testMixedSentences() {
        let cases = AdversarialEvalTests.loadCases("mixed_eval.tsv")
        XCTAssertGreaterThanOrEqual(cases.count, 300, "mixed fixture missing")
        let passed = AdversarialEvalTests.evaluate(cases, tag: "mix")
        XCTAssertGreaterThanOrEqual(passed, Self.baseline, "mixed-typing regression")
    }

    /// Typed capitals never disappear: bopomofo keys are lowercase, so no capital can become a syllable.
    func testCapitalsAreNeverDropped() {
        for file in ["mixed_eval.tsv", "adversarial_eval.tsv"] {
            for item in AdversarialEvalTests.loadCases(file) {
                let typed = AdversarialEvalTests.keys(for: item.input)
                let output = AdversarialEvalTests.run(typed)
                XCTAssertGreaterThanOrEqual(output.filter(\.isUppercase).count, typed.filter(\.isUppercase).count,  // casing may add some
                                             "\(item.expected) → \(output)")
            }
        }
    }

    func testFixedMixedTypingCases() {
        let cases: [(input: String, expected: String)] = [
            ("{ㄅㄚˇ}URL␣{ㄊㄧㄝ ㄍㄟˇ ㄨㄛˇ}", "把 URL 貼給我"),            // capital settles the digit-typed 把
            ("{ㄒㄧㄢ}commit␣{ㄗㄞˋ ㄊㄨㄟ}", "先 commit 再推"),            // 先 from the earlier commit
            ("{ㄓㄜˋ ㄊㄞˊ ㄧㄠˋ}2000␣{ㄩㄢˊ}", "這台要 2000 元"),           // unit after a number
            ("{ㄉㄧˋ}3␣{ㄓㄤ}", "第 3 張"),                                   // tone-key digits stay in the sentence
            ("{ㄑㄧㄥˇ ㄎㄞ}pull␣request␣{ㄅㄚ˙}", "請開 pull request 吧"), // English between keeps the Chinese context
            ("{ㄉㄠˋ}icloud", "到 iCloud"),                                   // brand casing on Enter too
            ("{ㄩㄥˋ}openai␣{ㄉㄜ˙}", "用 OpenAI 的"),                        // brand names count as English words
        ]
        for item in cases {
            XCTAssertEqual(AdversarialEvalTests.run(AdversarialEvalTests.keys(for: item.input)), item.expected)
        }
    }
}
