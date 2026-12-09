import XCTest
@testable import MixduoEngine
/// Every English word between every Chinese prefix and suffix: the word must come out whole and the Chinese
/// around it complete (line + ㄐㄧㄚˋ must not become liner + 訝, excel + ㄅㄚ˙ not 高吧).
final class EnglishBetweenChineseSweepTests: XCTestCase {
    func testEnglishWordsSurviveBetweenChinese() {
        let trie = DualTrackEngine().englishTrie
        let english = ["email","git","python","iphone","app","line","google","chrome","excel","word","zoom","meeting","project","server","bug","code","test","file","update","login","password","youtube","mac","windows","office","api","data","report","deadline","demo","push","merge","review","cache","hotel","model","label","level","channel","pixel","travel","tunnel","panel","cancel","total","tool","pool","pull","call","mail","fail","sale","style","table","title","simple","apple","angle","debug","deploy","commit","branch","issue","ticket","query","video","photo","music","game","phone","laptop","online","offline","router","budget","invoice","order","menu","course","class","exam","note","slide","sheet","form","link","site","web","blog","post","story","live","stream"].filter { trie.searchExact(word: $0) }
        let prefixes = ["{ㄨㄛˇ ㄧㄠˋ}"]  // other prefixes gave the same failures, at 3x the time
        let suffixes = ["{ㄐㄧㄚˋ}", "{ㄅㄚ˙}", "{ㄉㄜ˙}", "{ㄗㄞˋ}", "{ㄎㄢˋ}", "{ㄓㄜˋ}", "{ㄢ}", "{ㄞˋ}", "{ㄏㄠˇ}", "{ㄕˋ}", "{ㄧ ㄒㄧㄚˋ}", "{ㄏㄣˇ ㄎㄨㄞˋ}", "{ㄉㄚˇ ㄎㄞ}", "{ㄅㄨˋ ㄐㄧㄢˋ ㄌㄜ˙}", "{ㄉㄠˋ ㄌㄜ˙}", "{ㄆㄠˇ}", "{ㄇㄚ˙}", "{ㄈㄚ}", "{ㄊㄚ}", "{ㄋㄧˇ}"]
        let han = { (x: String) in x.unicodeScalars.filter { (0x4E00...0x9FFF).contains($0.value) }.count }
        var cache: [String: Int] = [:]
        func hanOf(_ x: String) -> Int {
            if let n = cache[x] { return n }
            let n = han(AdversarialEvalTests.run(AdversarialEvalTests.keys(for: x))); cache[x] = n; return n
        }
        var fails: [String] = [], total = 0
        for w in english { for p in prefixes { for s in suffixes {
            total += 1
            let out = AdversarialEvalTests.run(AdversarialEvalTests.keys(for: p + w + s))
            let want = hanOf(p) + hanOf(s)
            let eng = String(out.lowercased().filter { $0.isASCII && $0.isLetter })
            if eng != w || han(out) < want { fails.append("\(w)\(s) → \(out)") }
        } } }
        print("[sweep] \(total - fails.count)/\(total)", fails.prefix(10))
        XCTAssertGreaterThanOrEqual(total - fails.count, 1858, "baseline: raise it when a gap is fixed")
    }
}
