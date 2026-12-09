import XCTest
@testable import MixduoEngine
/// Optional corpus evaluation: `CORPUS_TSV=<text<TAB>readings file> swift test --filter CorpusEvalTests` types each
/// line as Dachen keys and writes misses to `<file>.miss`. Skipped without the variable; corpora stay out of the repo.
/// `CORPUS_NO_BIGRAM=1` turns word-pair context off, for a baseline to compare a bigram rebuild against.
final class CorpusEvalTests: XCTestCase {
    func testCorpus() throws {
        guard let path = ProcessInfo.processInfo.environment["CORPUS_TSV"] else { throw XCTSkip("set CORPUS_TSV to run") }
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n")
        let bigrams = ProcessInfo.processInfo.environment["CORPUS_NO_BIGRAM"] == nil
        var ok = 0, chars = 0, right = 0, out = ""
        for line in lines {
            let p = line.split(separator: "\t").map(String.init)
            guard p.count == 2 else { continue }
            let got = AdversarialEvalTests.run(AdversarialEvalTests.keys(for: "{\(p[1])}"), bigrams: bigrams)
            let e = Array(p[0]), g = Array(got)
            chars += e.count
            if e.count == g.count { right += zip(e, g).filter { $0 == $1 }.count }
            if got == p[0] { ok += 1 } else { out += "\(p[0])\t\(got)\t\(p[1])\n" }
        }
        try out.write(toFile: path + ".miss", atomically: true, encoding: .utf8)
        print("[corpus] clauses \(ok)/\(lines.count) chars \(String(format: "%.2f", 100.0 * Double(right) / Double(chars)))%")
    }
}
