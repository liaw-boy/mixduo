import Foundation

/// Read-only Chinese lexicon backed by a memory-mapped TSV (`reading<TAB>word<TAB>score`, sorted by
/// reading bytes, built by Tools/build_lexicon.py). Only a line-offset index lives in memory; the
/// text itself is paged in by the OS on demand, which keeps resident memory small.
public final class LexiconStore: @unchecked Sendable {
    public struct Entry: Equatable, Sendable {
        public let word: String
        public let score: Double  // log10 probability, higher = more common
    }

    private let data: Data
    private let lineStarts: [Int32]

    public var entryCount: Int { lineStarts.count }

    public init(url: URL) throws {
        data = try Data(contentsOf: url, options: .alwaysMapped)
        var starts: [Int32] = []
        starts.reserveCapacity(200_000)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            guard let base = raw.baseAddress, raw.count > 0 else { return }
            starts.append(0)
            // memchr is vectorised; a byte-by-byte Swift loop is ~10x slower in debug builds.
            var offset = 0
            while offset < raw.count, let hit = memchr(base + offset, 0x0A, raw.count - offset) {
                let next = base.distance(to: hit) + 1
                if next < raw.count { starts.append(Int32(next)) }
                offset = next
            }
        }
        lineStarts = starts
    }

    /// Bundled lexicon: Contents/Resources in the app, SwiftPM's resource bundle in tests and `swift run`.
    /// Never uses `Bundle.module`, whose accessor crashes when the bundle is absent; an input method
    /// must keep working (on the small built-in tables) rather than crash.
    public static let shared: LexiconStore? = {
        guard let url = bundledResourceURL(name: "lexicon", ext: "tsv") else { return nil }
        return try? LexiconStore(url: url)
    }()

    /// Word bigrams (`previous<TAB>word<TAB>log10 lift`, sorted by previous word, built by
    /// Tools/build_bigram.py); nil when not shipped, and composition then uses word frequencies alone.
    public static let bigrams: LexiconStore? = {
        guard let url = bundledResourceURL(name: "bigram", ext: "tsv") else { return nil }
        return try? LexiconStore(url: url)
    }()

    /// Finds a file shipped in the engine's resources (app bundle or SwiftPM resource bundle).
    public static func bundledResourceURL(name: String, ext: String) -> URL? {
        if let url = Bundle.main.url(forResource: name, withExtension: ext) {
            return url
        }
        let resourceBundleName = "Mixduo_MixduoEngine.bundle"
        let ownBundle = Bundle(for: LexiconStore.self)
        let searchDirectories = [
            Bundle.main.resourceURL, Bundle.main.bundleURL,
            ownBundle.resourceURL, ownBundle.bundleURL.deletingLastPathComponent(),
        ].compactMap { $0 }
        for directory in searchDirectories {
            if let bundle = Bundle(url: directory.appendingPathComponent(resourceBundleName)),
               let url = bundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }
        return nil
    }

    /// All entries for an exact reading (syllables separated by single spaces), most common first.
    public func lookup(_ reading: String) -> [Entry] {
        let key = Array(reading.utf8)
        guard !key.isEmpty else { return [] }
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [Entry] in
            let bytes = raw.bindMemory(to: UInt8.self)
            // Lower bound: first line whose reading >= key.
            var low = 0, high = lineStarts.count
            while low < high {
                let mid = (low + high) / 2
                if compareReading(bytes, line: mid, key: key) < 0 { low = mid + 1 } else { high = mid }
            }
            var results: [Entry] = []
            var line = low
            while line < lineStarts.count, compareReading(bytes, line: line, key: key) == 0 {
                if let entry = parseEntry(bytes, line: line, readingLength: key.count) { results.append(entry) }
                line += 1
            }
            return results
        }
    }

    /// Byte-wise comparison of a line's reading field (up to the first tab) against `key`.
    private func compareReading(_ bytes: UnsafeBufferPointer<UInt8>, line: Int, key: [UInt8]) -> Int {
        var i = Int(lineStarts[line])
        var k = 0
        while true {
            let atFieldEnd = i >= bytes.count || bytes[i] == 0x09 || bytes[i] == 0x0A
            if atFieldEnd { return k == key.count ? 0 : -1 }
            if k == key.count { return 1 }
            if bytes[i] != key[k] { return bytes[i] < key[k] ? -1 : 1 }
            i += 1
            k += 1
        }
    }

    private func parseEntry(_ bytes: UnsafeBufferPointer<UInt8>, line: Int, readingLength: Int) -> Entry? {
        let start = Int(lineStarts[line]) + readingLength + 1  // skip reading + tab
        var tab = start
        while tab < bytes.count, bytes[tab] != 0x09 { tab += 1 }
        var end = tab + 1
        while end < bytes.count, bytes[end] != 0x0A { end += 1 }
        guard tab < bytes.count, start < tab, tab + 1 < end else { return nil }
        let word = String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<tab]), as: UTF8.self)
        let scoreText = String(decoding: UnsafeBufferPointer(rebasing: bytes[(tab + 1)..<end]), as: UTF8.self)
        guard let score = Double(scoreText) else { return nil }
        return Entry(word: word, score: score)
    }
}

/// Whole-sentence composition: picks the segmentation and words with the highest total
/// log-probability (Viterbi over a unigram model), the approach used by McBopomofo-style engines.
public enum SentenceComposer {
    public struct Segment: Equatable, Sendable {
        public let word: String
        public let readingCount: Int
    }

    /// Penalty for a syllable with no lexicon entry; its reading is emitted as-is so input is never lost.
    static let unknownScore = -20.0
    /// User-defined phrases outrank any lexicon word (lexicon scores are log10 probabilities, always < 0).
    public static let userPhraseScore = 0.0
    /// Words only in the legacy built-in tables: typeable, but below anything with real frequency data.
    public static let builtinOnlyScore = -9.0

    /// Bonus per log10 of lift for a word after a known previous word, and its cap. Small and bounded: every
    /// boundary can earn it, so a large bonus would favour splitting words into pairs (相關 → 即向關).
    /// Chosen on the Common Voice corpus eval: 0.5/1.0 fixed 341 clauses and broke 89; 1.0/1.0 broke 146.
    /// With bigram v2, cap 1.5 fixed 41 more and broke 13 (scale 0.75 broke 89).
    static let bigramScale = 0.5
    static let bigramCap = 1.5

    /// - Parameter bigram: log10 lift of a word after the previous word, for a word spanning the given readings,
    ///   or nil when the pair is unknown or should not count. Without it the
    ///   search keeps one path per position and the top word per span (plain unigram Viterbi). With it,
    ///   several paths per position survive so the previous word can steer the next pick; a known pair
    ///   only ever adds to a word's score, so unknown pairs score exactly as before.
    public static func compose(
        readings: [String],
        maxPhraseLength: Int = 6,
        bigram: ((_ previous: String, _ word: String, _ readings: String) -> Double?)? = nil,
        lookup: (String) -> [LexiconStore.Entry]
    ) -> [Segment] {
        let n = readings.count
        guard n > 0 else { return [] }
        struct Path { let score: Double; let segment: Segment?; let previous: Int?; let end: Int }
        let beam = bigram == nil ? 1 : 6, candidatesPerSpan = bigram == nil ? 1 : 4
        var paths: [Path] = [Path(score: 0, segment: nil, previous: nil, end: 0)]
        var frontier: [[Int]] = Array(repeating: [], count: n + 1)  // best path indices ending at each position
        frontier[0] = [0]
        for end in 1...n {
            var found: [Path] = []
            for start in max(0, end - maxPhraseLength)..<end {
                guard !frontier[start].isEmpty else { continue }
                let key = readings[start..<end].joined(separator: " ")
                var options = lookup(key).prefix(candidatesPerSpan).map { ($0.word, $0.score) }
                if options.isEmpty && end - start == 1 { options = [(readings[start], unknownScore)] }
                for pathIndex in frontier[start] {
                    let path = paths[pathIndex]
                    for (word, score) in options {
                        var total = score
                        if let bigram, let previousWord = path.segment?.word, let lift = bigram(previousWord, word, key) {
                            total += min(bigramCap, bigramScale * max(0, lift))
                        }
                        found.append(Path(score: path.score + total, segment: Segment(word: word, readingCount: end - start),
                                          previous: pathIndex, end: end))
                    }
                }
            }
            // Keep the best path per last word, then the best few of those.
            var seenWords = Set<String>()
            for path in found.sorted(by: { $0.score > $1.score }) where seenWords.insert(path.segment!.word).inserted {
                paths.append(path)
                frontier[end].append(paths.count - 1)
                if frontier[end].count == beam { break }
            }
        }
        var segments: [Segment] = []
        var cursor = frontier[n].first
        while let index = cursor, let segment = paths[index].segment {
            segments.append(segment)
            cursor = paths[index].previous
        }
        return segments.reversed()
    }
}
