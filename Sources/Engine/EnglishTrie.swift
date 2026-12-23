import Foundation

public final class TrieNode: @unchecked Sendable {
    public static let maxTopCachePerNode = 8

    public var children: [Character: TrieNode] = [:]
    public var isEndOfWord: Bool = false
    public var frequency: Int = 0
    public var word: String? = nil
    public var topMatches: [(word: String, frequency: Int)] = []

    public init() {}

    public func recordTopMatch(word: String, frequency: Int) {
        if let idx = topMatches.firstIndex(where: { $0.word.caseInsensitiveCompare(word) == .orderedSame }) {
            let updatedFreq = max(topMatches[idx].frequency, frequency)
            topMatches[idx] = (word: word, frequency: updatedFreq)
        } else {
            topMatches.append((word: word, frequency: frequency))
        }
        topMatches.sort { $0.frequency > $1.frequency }
        if topMatches.count > Self.maxTopCachePerNode {
            topMatches.removeSubrange(Self.maxTopCachePerNode..<topMatches.count)
        }
    }
}

public final class EnglishTrie: @unchecked Sendable {
    public let root = TrieNode()

    public init() {}

    public func insert(word: String, frequency: Int = 1) {
        guard !word.isEmpty else { return }
        var current = root
        var pathNodes: [TrieNode] = []
        pathNodes.reserveCapacity(word.count)

        for char in word.lowercased() {
            if let next = current.children[char] {
                current = next
            } else {
                let newNode = TrieNode()
                current.children[char] = newNode
                current = newNode
            }
            pathNodes.append(current)
        }

        let finalFreq = max(current.frequency, frequency)
        current.isEndOfWord = true
        current.frequency = finalFreq
        current.word = word

        for node in pathNodes {
            node.recordTopMatch(word: word, frequency: finalFreq)
        }
    }

    /// Large read-only dictionary (SCOWL); the trie holds built-in, custom and learned words on top of it.
    public var wordList: EnglishWordList?

    public func searchExact(word: String) -> Bool {
        if wordList?.contains(word.lowercased()) == true { return true }
        var current = root
        for char in word.lowercased() {
            guard let next = current.children[char] else { return false }
            current = next
        }
        return current.isEndOfWord
    }

    /// Learned usage bonus per lowercased word, added at prediction time so it can be reset (see LocalHabitLearner).
    public var usageBoosts: [String: Int] = [:]

    public func predict(prefix: String, maxCount: Int = 5) -> [(word: String, frequency: Int)] {
        guard maxCount > 0 else { return [] }
        var merged = predictInTrie(prefix: prefix, maxCount: maxCount)
        let lowerPrefix = prefix.lowercased()
        if let wordList {
            let listed = wordList.predict(prefix: lowerPrefix, maxCount: maxCount)
            // Common prefixes: the trie alone fills the result and no list word outscores it, so there is nothing to merge.
            if usageBoosts.isEmpty, merged.count == maxCount, let lowest = merged.last, let best = listed.first,
               lowest.frequency >= best.frequency {
                return merged
            }
            merged += listed
        }
        // Boosted words may sit outside the per-node top cache, so pull them in explicitly.
        if !lowerPrefix.isEmpty {
            for word in usageBoosts.keys where word.hasPrefix(lowerPrefix) {
                merged.append(storedEntry(for: word))
            }
        }
        // One entry per word: first spelling (trie before list), its best score, plus the learned boost.
        var position: [String: Int] = [:]
        var unique: [(word: String, frequency: Int)] = []
        for entry in merged {
            let key = entry.word.lowercased()
            if let index = position[key] {
                unique[index].frequency = max(unique[index].frequency, entry.frequency)
            } else {
                position[key] = unique.count
                unique.append(entry)
            }
        }
        merged = unique.map { (word: $0.word, frequency: $0.frequency + (usageBoosts[$0.word.lowercased()] ?? 0)) }
        // Stable on ties: trie words (learned/custom) stay ahead of equally scored list words.
        let ranked = merged.enumerated().sorted {
            $0.element.frequency != $1.element.frequency ? $0.element.frequency > $1.element.frequency : $0.offset < $1.offset
        }
        return ranked.prefix(maxCount).map { $0.element }
    }

    /// One word's score with the user's usage boost, without collecting the words that share its prefix.
    public func frequency(of word: String) -> Int {
        let lower = word.lowercased()
        return storedEntry(for: lower).frequency + (usageBoosts[lower] ?? 0)
    }

    /// The word's own spelling (e.g. "iPhone") and unboosted score, from the trie or the word list.
    private func storedEntry(for lowercased: String) -> (word: String, frequency: Int) {
        var current: TrieNode? = root
        for char in lowercased { current = current?.children[char] }
        if let node = current, node.isEndOfWord, let word = node.word { return (word, node.frequency) }
        return (lowercased, wordList?.score(of: lowercased) ?? 0)
    }

    private func predictInTrie(prefix: String, maxCount: Int) -> [(word: String, frequency: Int)] {
        guard !prefix.isEmpty, maxCount > 0 else { return [] }
        var current = root
        for char in prefix.lowercased() {
            guard let next = current.children[char] else { return [] }
            current = next
        }

        if maxCount <= TrieNode.maxTopCachePerNode {
            return Array(current.topMatches.prefix(maxCount))
        }

        var results: [(word: String, frequency: Int)] = []
        collectWords(from: current, results: &results)
        results.sort { $0.frequency > $1.frequency }
        if results.count > maxCount {
            return Array(results.prefix(maxCount))
        }
        return results
    }

    private func collectWords(from node: TrieNode, results: inout [(word: String, frequency: Int)]) {
        if node.isEndOfWord, let word = node.word {
            results.append((word: word, frequency: node.frequency))
        }
        for (_, child) in node.children {
            collectWords(from: child, results: &results)
        }
    }

    public func loadBuiltinCommonWords() {
        let commonWords: [(String, Int)] = [
            ("the", 100000), ("be", 90000), ("to", 85000), ("of", 80000), ("and", 75000),
            ("in", 70000), ("that", 65000), ("have", 60000), ("it", 55000), ("for", 50000),
            ("not", 45000), ("on", 40000), ("with", 38000), ("he", 36000), ("as", 35000),
            ("you", 34000), ("do", 33000), ("at", 32000), ("this", 31000), ("but", 30000),
            ("development", 8500), ("developer", 8200), ("develop", 7500), ("device", 7000),
            ("github", 9500), ("git", 9000), ("google", 9600), ("chrome", 8900),
            ("apple", 8800), ("mac", 8700), ("macos", 8600), ("swift", 8400),
            ("code", 8300), ("project", 8100), ("review", 7900), ("meeting", 7800),
            ("feature", 7700), ("release", 7600), ("version", 7500), ("branch", 7400),
            ("commit", 7300), ("pull", 7200), ("push", 7100), ("status", 7000),
            ("message", 6900), ("client", 6800), ("server", 6700), ("api", 8500),
            ("onboarding", 6500), ("flow", 6400), ("design", 6300), ("product", 6200),
            ("asus", 9000), ("ime", 8500), ("input", 8000), ("keyboard", 7900),
            ("sure", 7200), ("suggest", 7100), ("support", 7000), ("system", 6900),
            ("test", 6800), ("update", 6700), ("install", 6600), ("build", 6500),
            ("ok", 6400)  // SCOWL lists only "OK"
        ]
        for (w, f) in commonWords {
            insert(word: w, frequency: f)
        }
        // Brand names with fixed casing are words too (openai, paypal), as prefixes for the split deferral as well.
        for word in EnglishCasing.table.keys where !searchExact(word: word) && word.allSatisfy(\.isLetter) {
            insert(word: word, frequency: 5000)
        }
        wordList = EnglishWordList.shared
    }
}

/// Sorted, immutable English word list (`word<TAB>level`, see Tools/build_english_words.py).
/// Kept as flat arrays instead of trie nodes: ~62k words cost about 2 MB this way.
public final class EnglishWordList: Sendable {
    public let words: [String]
    private let scores: [Int]
    /// Top word indices for every prefix of up to `cachedPrefixLength` letters, whose ranges are too long to scan per key.
    private let topByPrefix: [String: [Int]]
    private static let cachedPrefixLength = 3

    public static let shared: EnglishWordList? = {
        guard let url = LexiconStore.bundledResourceURL(name: "english", ext: "tsv"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return EnglishWordList(tsv: text)
    }()

    /// Score below the built-in common words (6000+); SCOWL level 10 (most common) scores highest,
    /// and within a level shorter words come first so a typed whole word beats its longer extensions.
    public static func score(level: Int, length: Int) -> Int {
        return max(1, (60 - level) * 100 - min(length, 30))
    }

    public init(tsv: String) {
        var pairs: [(String, Int)] = []
        for line in tsv.split(separator: "\n") {
            let fields = line.split(separator: "\t")
            guard fields.count == 2, let level = Int(fields[1]) else { continue }
            let word = String(fields[0])
            pairs.append((word, Self.score(level: level, length: word.count)))
        }
        pairs.sort { $0.0 < $1.0 }  // binary search must not depend on the file's ordering
        let words = pairs.map { $0.0 }
        let scores = pairs.map { $0.1 }
        self.words = words
        self.scores = scores

        var top: [String: [Int]] = [:]
        for (index, word) in words.enumerated() {
            for length in 1...min(Self.cachedPrefixLength, word.count) {
                let key = String(word.prefix(length))
                var list = top[key, default: []]
                let insertAt = list.firstIndex { scores[$0] < scores[index] } ?? list.count
                if insertAt < TrieNode.maxTopCachePerNode {
                    list.insert(index, at: insertAt)
                    if list.count > TrieNode.maxTopCachePerNode { list.removeLast() }
                    top[key] = list
                }
            }
        }
        topByPrefix = top
    }

    private func lowerBound(_ key: String) -> Int {
        var low = 0, high = words.count
        while low < high {
            let mid = (low + high) / 2
            if words[mid] < key { low = mid + 1 } else { high = mid }
        }
        return low
    }

    public func contains(_ word: String) -> Bool {
        return score(of: word) != nil
    }

    public func score(of word: String) -> Int? {
        let index = lowerBound(word)
        return index < words.count && words[index] == word ? scores[index] : nil
    }

    /// Highest-scoring words starting with `prefix` (lowercase).
    public func predict(prefix: String, maxCount: Int) -> [(word: String, frequency: Int)] {
        guard !prefix.isEmpty, maxCount > 0 else { return [] }
        if prefix.count <= Self.cachedPrefixLength, maxCount <= TrieNode.maxTopCachePerNode {
            return (topByPrefix[prefix] ?? []).prefix(maxCount).map { (word: words[$0], frequency: scores[$0]) }
        }
        var best: [(word: String, frequency: Int)] = []
        var index = lowerBound(prefix)
        while index < words.count, words[index].hasPrefix(prefix) {
            let candidate = (word: words[index], frequency: scores[index])
            if best.count < maxCount || candidate.frequency > best[best.count - 1].frequency {
                let insertAt = best.firstIndex { $0.frequency < candidate.frequency } ?? best.count
                best.insert(candidate, at: insertAt)
                if best.count > maxCount { best.removeLast() }
            }
            index += 1
        }
        return best
    }
}
