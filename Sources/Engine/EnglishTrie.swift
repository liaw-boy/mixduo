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

    public func searchExact(word: String) -> Bool {
        var current = root
        for char in word.lowercased() {
            guard let next = current.children[char] else { return false }
            current = next
        }
        return current.isEndOfWord
    }

    public func predict(prefix: String, maxCount: Int = 5) -> [(word: String, frequency: Int)] {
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
            ("test", 6800), ("update", 6700), ("install", 6600), ("build", 6500)
        ]
        for (w, f) in commonWords {
            insert(word: w, frequency: f)
        }
    }
}
