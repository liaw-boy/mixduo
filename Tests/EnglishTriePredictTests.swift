import XCTest
@testable import MixduoEngine

final class EnglishTriePredictTests: XCTestCase {
    /// The trie may answer alone only when no list word outscores it.
    func testListWordsAreMergedByScoreEvenWhenTheTrieFillsTheResult() {
        let list = EnglishWordList(tsv: "help\t10\n")
        let listScore = EnglishWordList.score(level: 10, length: 4)
        let cases: [(frequency: Int, first: String)] = [
            (1, "help"), (listScore - 1, "help"),
            (listScore, "helzzz"), (listScore + 1, "helzzz"),  // on a tie the user's own word stays first
        ]
        for (frequency, first) in cases {
            let trie = EnglishTrie()
            trie.wordList = list
            trie.insert(word: "helzzz", frequency: frequency)
            XCTAssertEqual(trie.predict(prefix: "hel", maxCount: 1).map(\.word), [first], "frequency \(frequency)")
        }
    }
}
