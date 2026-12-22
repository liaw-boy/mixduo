import Foundation

public final class CustomPhraseManager: @unchecked Sendable {
    private struct PersistedStore: Codable {
        var chinesePhrases: [String: [String]]
        var englishWords: [String: Int]
        var snippets: [String: String]
    }

    public private(set) var chinesePhrases: [String: [String]] = [:]
    public private(set) var englishWords: [String: Int] = [:] { didSet { englishRevision += 1 } }
    /// Changes with `englishWords`, so an engine re-registers them only when needed.
    public private(set) var englishRevision = 0
    public private(set) var snippets: [String: String] = [:]

    /// Modification date of the file as last read or written here; another process may have changed it since.
    private var syncedDate: Date?

    public init() {}

    /// One instance per process, shared by every input controller and the settings window so no stale
    /// copy can overwrite newer edits. The Studio may run as another process, so call `reloadIfChanged`
    /// before every edit and save right after it.
    /// shortcut: no lock between that reload and save, add a file lock if both processes ever edit within milliseconds.
    public static let shared: CustomPhraseManager = {
        let manager = CustomPhraseManager()
        manager.reloadIfChanged()
        return manager
    }()

    /// Each engine owns its own English trie, so custom words must be inserted into it explicitly.
    public func registerEnglishWords(into trie: EnglishTrie) {
        for (word, frequency) in englishWords { trie.insert(word: word, frequency: frequency) }
    }

    public func addCustomChinesePhrase(reading: String, phrase: String) {
        let key = Self.joinedReading(reading)
        // Sorting is per syllable: on a whole phrase it would scramble the reading.
        let isOneSyllable = phrase.count == 1 && Dictionary(grouping: key, by: InvertedBopomofoSorter.symbolRank).values.allSatisfy { $0.count == 1 }
        let normalizedReading = isOneSyllable ? InvertedBopomofoSorter.normalizeSyllable(key) : key
        var list = chinesePhrases[key] ?? []
        if !list.contains(phrase) {
            list.insert(phrase, at: 0)
            chinesePhrases[key] = list
        }
        if normalizedReading != key {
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

    /// Re-reads the file when something else wrote it since our last load or save.
    @discardableResult
    public func reloadIfChanged(from url: URL = CustomPhraseManager.defaultFileURL) -> Bool {
        guard let date = Self.modificationDate(of: url), date != syncedDate else { return false }
        if loadIfPresent(from: url) { return true }
        // Damaged: keep a copy, because the next edit saves over it.
        let copy = url.appendingPathExtension("damaged")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: url, to: copy)
        syncedDate = date
        return false
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    // MARK: - Import

    public struct ImportResult: Equatable {
        public var added = 0, alreadyPresent = 0, invalid = 0
    }

    public enum ImportError: Error { case tooLarge, notAVocabularyFile, tooManyEntries }

    static let maxImportBytes = 5_000_000
    static let maxEntries = 10_000

    /// Adds the entries of an exported file. The user's own entries stay, ahead of the imported ones, and
    /// win over a snippet with the same trigger. Throws without changing anything if the file is unusable.
    public func importMerging(from url: URL) throws -> ImportResult {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maxImportBytes + 1) ?? Data()
        guard data.count <= Self.maxImportBytes else { throw ImportError.tooLarge }
        guard let store = try? JSONDecoder().decode(PersistedStore.self, from: data) else { throw ImportError.notAVocabularyFile }

        // Before the loops, which would take minutes on a crafted file.
        guard store.chinesePhrases.values.reduce(0, { $0 + $1.count }) + store.englishWords.count + store.snippets.count <= Self.maxEntries
        else { throw ImportError.tooManyEntries }

        var phrases = chinesePhrases, words = englishWords, texts = snippets, result = ImportResult()
        for (rawReading, list) in store.chinesePhrases.sorted(by: { $0.key < $1.key }) {
            let reading = Self.joinedReading(rawReading)
            let isReading = Self.isPlainText(reading, maxLength: 64) && reading.allSatisfy { InvertedBopomofoSorter.symbolRank($0) != nil }
            for phrase in list {
                if !isReading || !Self.isPlainText(phrase, maxLength: 64) {
                    result.invalid += 1
                } else if phrases[reading]?.contains(phrase) == true {
                    result.alreadyPresent += 1
                } else {
                    phrases[reading, default: []].append(phrase)
                    result.added += 1
                }
            }
        }
        var knownWords = Set(words.keys.map { $0.lowercased() })  // completion ignores case
        for (word, frequency) in store.englishWords.sorted(by: { $0.key < $1.key }) {
            // Words are offered for Tab completion, so nothing a shell would run.
            if !Self.isPlainText(word, maxLength: 64) || !word.allSatisfy({ $0.isLetter || $0.isNumber || "-'’.+#_".contains($0) }) {
                result.invalid += 1
            } else if !knownWords.insert(word.lowercased()).inserted {
                result.alreadyPresent += 1
            } else {
                words[word] = min(max(frequency, 1), 60_000)
                result.added += 1
            }
        }
        for (rawTrigger, expansion) in store.snippets {
            let trigger = normalizeSnippetTrigger(rawTrigger)
            if trigger == "~~" || !Self.isPlainText(trigger, maxLength: 64) || !Self.isPlainText(expansion, maxLength: 2_000) {
                result.invalid += 1
            } else if texts[trigger] != nil {
                result.alreadyPresent += 1
            } else {
                texts[trigger] = expansion
                result.added += 1
            }
        }
        guard phrases.values.reduce(0, { $0 + $1.count }) + words.count + texts.count <= Self.maxEntries else {
            throw ImportError.tooManyEntries
        }
        (chinesePhrases, englishWords, snippets) = (phrases, words, texts)
        return result
    }

    /// The form lookups use: no spaces, and no mark for the first tone.
    private static func joinedReading(_ reading: String) -> String {
        reading.filter { !$0.isWhitespace && $0 != "ˉ" }
    }

    /// No control characters or line breaks (an imported snippet must not press Enter in a terminal), and no
    /// invisible characters that make the list show something else than what gets typed. Emoji need the joiner.
    private static func isPlainText(_ text: String, maxLength: Int) -> Bool {
        text.unicodeScalars.count <= maxLength && text.contains { !$0.isWhitespace } && !text.unicodeScalars.contains {
            $0 != "\u{200D}" && [.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try exportedData().write(to: url, options: .atomic)
        // Snippets may hold addresses or other personal text: readable by this user only.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        syncedDate = Self.modificationDate(of: url)
    }

    /// Writes a copy to a place the user chose; never readable by others, not even while writing.
    public func export(to url: URL) throws {
        let files = FileManager.default
        let folder = try files.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        defer { try? files.removeItem(at: folder) }
        let draft = folder.appendingPathComponent("export.json")
        guard files.createFile(atPath: draft.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try exportedData().write(to: draft)
        guard rename(draft.path, url.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    private func exportedData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(PersistedStore(chinesePhrases: chinesePhrases, englishWords: englishWords, snippets: snippets))
    }

    public func load(from url: URL) throws {
        let date = Self.modificationDate(of: url)  // before reading, so a write in between is seen next time
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        let store = try decoder.decode(PersistedStore.self, from: data)
        self.chinesePhrases = store.chinesePhrases
        self.englishWords = store.englishWords
        self.snippets = store.snippets
        syncedDate = date
    }

    private func normalizeSnippetTrigger(_ trigger: String) -> String {
        if trigger.hasPrefix("~~") {
            return trigger
        }
        return "~~" + trigger
    }
}
