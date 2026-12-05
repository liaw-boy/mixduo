import Foundation

public final class CustomPhraseManager: @unchecked Sendable {
    private struct PersistedStore: Codable {
        var chinesePhrases: [String: [String]]
        var englishWords: [String: Int]
        var snippets: [String: String]
    }

    public private(set) var chinesePhrases: [String: [String]] = [:]
    public private(set) var englishWords: [String: Int] = [:]
    public private(set) var snippets: [String: String] = [:]

    public init() {}

    /// One instance per process, shared by every input controller and the settings window so no stale
    /// copy can overwrite newer edits. Loaded from disk once.
    public static let shared: CustomPhraseManager = {
        let manager = CustomPhraseManager()
        manager.loadIfPresent()
        return manager
    }()

    /// Each engine owns its own English trie, so custom words must be inserted into it explicitly.
    public func registerEnglishWords(into trie: EnglishTrie) {
        for (word, frequency) in englishWords { trie.insert(word: word, frequency: frequency) }
    }

    public func addCustomChinesePhrase(reading: String, phrase: String) {
        let normalizedReading = InvertedBopomofoSorter.normalizeSyllable(reading)
        let key = normalizedReading.isEmpty ? reading : reading
        var list = chinesePhrases[key] ?? []
        if !list.contains(phrase) {
            list.insert(phrase, at: 0)
            chinesePhrases[key] = list
        }
        if normalizedReading != reading && !normalizedReading.isEmpty {
            var normList = chinesePhrases[normalizedReading] ?? []
            if !normList.contains(phrase) {
                normList.insert(phrase, at: 0)
                chinesePhrases[normalizedReading] = normList
            }
        }
    }

    public func lookupChinesePhrases(reading: String) -> [String] {
        return chinesePhrases[reading] ?? []
    }

    public func addCustomEnglishWord(_ word: String, frequency: Int = 50000, into trie: EnglishTrie) {
        guard !word.isEmpty else { return }
        englishWords[word] = frequency
        trie.insert(word: word, frequency: frequency)
    }

    public func extractSelectionForPhrase(
        from segments: [String],
        cursorOffsetFromEnd: Int,
        length: Int
    ) -> String? {
        guard !segments.isEmpty, length > 0, cursorOffsetFromEnd >= 0 else {
            return nil
        }
        let endIndex = segments.count - cursorOffsetFromEnd
        let startIndex = endIndex - length
        guard startIndex >= 0, endIndex <= segments.count, startIndex < endIndex else {
            return nil
        }
        return segments[startIndex..<endIndex].joined()
    }

    public func addSnippet(trigger: String, expansion: String) {
        guard !trigger.isEmpty, !expansion.isEmpty else { return }
        let normalizedKey = normalizeSnippetTrigger(trigger)
        snippets[normalizedKey] = expansion
    }

    public func matchSnippet(trigger: String) -> String? {
        guard !trigger.isEmpty else { return nil }
        if let direct = snippets[trigger] {
            return direct
        }
        let normalizedKey = normalizeSnippetTrigger(trigger)
        if trigger.hasPrefix("~~") {
            return snippets[normalizedKey]
        }
        return snippets[normalizedKey]
    }

    /// Shared on-disk location used by both the Studio editor and the input method process.
    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Mixduo", isDirectory: true)
            .appendingPathComponent("custom_phrases.json")
    }

    /// Loads the file if it exists; a missing or unreadable file leaves current data untouched.
    @discardableResult
    public func loadIfPresent(from url: URL = CustomPhraseManager.defaultFileURL) -> Bool {
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        return (try? load(from: url)) != nil
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let store = PersistedStore(
            chinesePhrases: chinesePhrases,
            englishWords: englishWords,
            snippets: snippets
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(store)
        try data.write(to: url, options: .atomic)
        // Snippets may hold addresses or other personal text: readable by this user only.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public func load(from url: URL) throws {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        let store = try decoder.decode(PersistedStore.self, from: data)
        self.chinesePhrases = store.chinesePhrases
        self.englishWords = store.englishWords
        self.snippets = store.snippets
    }

    private func normalizeSnippetTrigger(_ trigger: String) -> String {
        if trigger.hasPrefix("~~") {
            return trigger
        }
        return "~~" + trigger
    }
}
