import XCTest
@testable import MixduoEngine

/// 300 fictional mixed Chinese-English sentences (Tests/Fixtures/mixed_eval.tsv, from mixed_eval_sentences.txt via
/// Tools/make_mixed_eval.py), typed as real keys and reported per category. Fails only below `baseline`.
final class MixedSentenceEvalTests: XCTestCase {
    static let baseline = 235

    func testMixedSentences() {
        let cases = AdversarialEvalTests.loadCases("mixed_eval.tsv")
        XCTAssertGreaterThanOrEqual(cases.count, 300, "mixed fixture missing")
        let passed = AdversarialEvalTests.evaluate(cases, tag: "mix")
        XCTAssertGreaterThanOrEqual(passed, Self.baseline, "mixed-typing regression")
    }
}
