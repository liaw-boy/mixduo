import Foundation

public final class LocalHabitLearner: @unchecked Sendable {
    public struct HabitualSentenceRecord: Codable, Equatable, Sendable {
        public var sentence: String
        public var count: Int
        public var lastUsedTimestamp: TimeInterval
        public var isManual: Bool

        public init(
            sentence: String,
            count: Int,
            lastUsedTimestamp: TimeInterval,
            isManual: Bool
        ) {
            self.sentence = sentence
            self.count = count
            self.lastUsedTimestamp = lastUsedTimestamp
            self.isManual = isManual
        }
    }

    private struct PersistedPayload: Codable {
        var rememberHabitualSentences: Bool
        var enableChineseContinuation: Bool
        var habitualSentences: [String: HabitualSentenceRecord]
        var excludedWords: Set<String>
        var chinesePreferenceCounts: [String: [String: Int]]
        var userBigrams: [String: [String: Int]]
        var englishUsageCounts: [String: Int]
    }

    public var rememberHabitualSentences: Bool = true
    public let promotionThreshold: Int = 3
    public let expirationSeconds: TimeInterval = 90 * 24 * 3600

    public var enableChineseContinuation: Bool = true

    public private(set) var habitualSentences: [String: HabitualSentenceRecord] = [:]
    public private(set) var excludedWords: Set<String> = []
    public private(set) var chinesePreferenceCounts: [String: [String: Int]] = [:]
    public private(set) var userBigrams: [String: [String: Int]] = [:]
    public private(set) var englishUsageCounts: [String: Int] = [:]

    private static let clausePunctuation = CharacterSet(charactersIn: "，。！？；：,.;!?\n\r")

    private static let singleCharContinuations: [String: String] = [
        "你": "好",
        "謝": "謝",
        "今": "天",
        "大": "家",
        "沒": "問題",
        "確": "認",
        "早": "安",
        "晚": "安",
        "午": "安",
        "請": "問",
        "麻": "煩",
        "辛": "苦",
        "方": "便"
    ]

    private static let phraseContinuations: [String: String] = [
        "莫名其": "妙",
        "一模一": "樣",
        "順其自": "然",
        "小心翼": "翼",
        "迫不及": "待",
        "理所當": "然",
        "總而言": "之",
        "換句話": "說",
        "不知所": "措",
        "無可奈": "何",
        "實事求": "是",
        "全力以": "赴"
    ]

    public init() {}

    /// One instance per process (see CustomPhraseManager.shared): avoids controllers overwriting each other's learning.
    public static let shared: LocalHabitLearner = {
        let learner = LocalHabitLearner()
        try? learner.load(from: defaultStorageURL()) // absent on first run
        return learner
    }()

    public func tokenizeSentence(_ text: String) -> [String] {
        var tokens: [String] = []
        var asciiBuffer = ""

        for scalar in text.unicodeScalars {
            if scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar)) {
                asciiBuffer.unicodeScalars.append(scalar)
            } else {
                if !asciiBuffer.isEmpty {
                    tokens.append(asciiBuffer)
                    asciiBuffer.removeAll(keepingCapacity: true)
                }
                if (0x4E00...0x9FFF).contains(scalar.value) {
                    tokens.append(String(scalar))
                }
            }
        }

        if !asciiBuffer.isEmpty {
            tokens.append(asciiBuffer)
        }

        return tokens
    }

    public func recordCommittedText(
        _ text: String,
        isPureEnglishMode: Bool = false,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        guard !isPureEnglishMode, rememberHabitualSentences else { return }

        let clauses = text.components(separatedBy: Self.clausePunctuation)
        for rawClause in clauses {
            let clause = rawClause.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clause.isEmpty else { continue }
            guard tokenizeSentence(clause).count >= 6 else { continue }

            if var existing = habitualSentences[clause] {
                existing.count += 1
                existing.lastUsedTimestamp = timestamp
                habitualSentences[clause] = existing
            } else {
                habitualSentences[clause] = HabitualSentenceRecord(
                    sentence: clause,
                    count: 1,
                    lastUsedTimestamp: timestamp,
                    isManual: false
                )
            }
        }
    }

    public func addManualHabitualSentence(
        _ sentence: String,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let activeCount = max(promotionThreshold, 3)
        if var existing = habitualSentences[trimmed] {
            existing.count = max(existing.count, activeCount)
            existing.lastUsedTimestamp = timestamp
            existing.isManual = true
            habitualSentences[trimmed] = existing
        } else {
            habitualSentences[trimmed] = HabitualSentenceRecord(
                sentence: trimmed,
                count: activeCount,
                lastUsedTimestamp: timestamp,
                isManual: true
            )
        }
    }

    public func removeHabitualSentence(_ sentence: String) {
        habitualSentences.removeValue(forKey: sentence)
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        habitualSentences.removeValue(forKey: trimmed)
    }

    public func clearAllHabitualSentences() {
        habitualSentences.removeAll()
    }

    public func predictHabitualSentenceContinuation(
        forPrefix prefix: String,
        timestamp: TimeInterval = Date().timeIntervalSince1970
    ) -> [String] {
        guard rememberHabitualSentences else { return [] }
        guard tokenizeSentence(prefix).count >= 2 else { return [] }

        let lowerPrefix = prefix.lowercased()
        let matchingRecords = habitualSentences.values.filter { record in
            let isPromoted = record.isManual || record.count >= promotionThreshold
            let isFresh = (timestamp - record.lastUsedTimestamp) <= expirationSeconds
            let hasPrefix = record.sentence.lowercased().hasPrefix(lowerPrefix)
            let hasContinuation = record.sentence.count > prefix.count
            return isPromoted && isFresh && hasPrefix && hasContinuation
        }

        let sorted = matchingRecords.sorted { a, b in
            if a.count != b.count {
                return a.count > b.count
            }
            if a.lastUsedTimestamp != b.lastUsedTimestamp {
                return a.lastUsedTimestamp > b.lastUsedTimestamp
            }
            return a.sentence < b.sentence
        }

        return sorted.map { String($0.sentence.dropFirst(prefix.count)) }
    }

    public func predictNextChineseContinuation(forSegments segments: [String]) -> String? {
        guard enableChineseContinuation, !segments.isEmpty else { return nil }
        let joined = segments.joined()
        guard !joined.isEmpty else { return nil }

        if let lastSegment = segments.last,
           let nextCandidates = userBigrams[lastSegment] {
            let validCandidates = nextCandidates.filter { !excludedWords.contains($0.key) && $0.value > 0 }
            if let best = validCandidates.max(by: { a, b in
                if a.value != b.value { return a.value < b.value }
                return a.key > b.key
            }) {
                return best.key
            }
        }

        if joined.count >= 3 {
            let suffix3 = String(joined.suffix(3))
            if let phraseMatch = Self.phraseContinuations[suffix3],
               !excludedWords.contains(phraseMatch) {
                return phraseMatch
            }
        }

        if joined.count == 1,
           let singleMatch = Self.singleCharContinuations[joined],
           !excludedWords.contains(singleMatch) {
            return singleMatch
        }

        return nil
    }

    public func addExcludedWord(_ word: String) {
        guard !word.isEmpty else { return }
        excludedWords.insert(word)
    }

    public func removeExcludedWord(_ word: String) {
        excludedWords.remove(word)
    }

    public func recordChineseSelection(
        reading: String,
        candidate: String,
        previousWord: String? = nil
    ) {
        guard !reading.isEmpty, !candidate.isEmpty else { return }
        chinesePreferenceCounts[reading, default: [:]][candidate, default: 0] += 1
        if let prev = previousWord, !prev.isEmpty {
            userBigrams[prev, default: [:]][candidate, default: 0] += 1
        }
    }

    public func rankChineseCandidates(
        _ candidates: [String],
        reading: String,
        previousWord: String? = nil
    ) -> [String] {
        let filtered = candidates.filter { !excludedWords.contains($0) }
        let readingCounts = chinesePreferenceCounts[reading] ?? [:]
        let bigramCounts = previousWord.flatMap { userBigrams[$0] } ?? [:]

        return filtered.enumerated()
            .sorted { lhs, rhs in
                let lhsUnigram = readingCounts[lhs.element] ?? 0
                let lhsBigram = bigramCounts[lhs.element] ?? 0
                let lhsScore = lhsBigram * 3 + lhsUnigram * 2

                let rhsUnigram = readingCounts[rhs.element] ?? 0
                let rhsBigram = bigramCounts[rhs.element] ?? 0
                let rhsScore = rhsBigram * 3 + rhsUnigram * 2

                if lhsScore != rhsScore {
                    return lhsScore > rhsScore
                }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    public func recordEnglishUsage(word: String, into trie: EnglishTrie) {
        guard !word.isEmpty else { return }
        let count = (englishUsageCounts[word] ?? 0) + 1
        englishUsageCounts[word] = count

        let currentFrequency = lookupFrequency(of: word, in: trie)
        let baseFrequency = currentFrequency > 0
            ? max(0, currentFrequency - (count - 1) * 500)
            : 0
        trie.insert(word: word, frequency: baseFrequency + count * 500)
    }

    private func lookupFrequency(of word: String, in trie: EnglishTrie) -> Int {
        var current = trie.root
        for char in word.lowercased() {
            guard let next = current.children[char] else { return 0 }
            current = next
        }
        return current.isEndOfWord ? current.frequency : 0
    }

    public func save(to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let payload = PersistedPayload(
            rememberHabitualSentences: rememberHabitualSentences,
            enableChineseContinuation: enableChineseContinuation,
            habitualSentences: habitualSentences,
            excludedWords: excludedWords,
            chinesePreferenceCounts: chinesePreferenceCounts,
            userBigrams: userBigrams,
            englishUsageCounts: englishUsageCounts
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        try data.write(to: url, options: .atomic)
    }

    public func load(from url: URL) throws {
        let data = try Data(contentsOf: url)
        let payload = try JSONDecoder().decode(PersistedPayload.self, from: data)
        rememberHabitualSentences = payload.rememberHabitualSentences
        enableChineseContinuation = payload.enableChineseContinuation
        habitualSentences = payload.habitualSentences
        excludedWords = payload.excludedWords
        chinesePreferenceCounts = payload.chinesePreferenceCounts
        userBigrams = payload.userBigrams
        englishUsageCounts = payload.englishUsageCounts
    }

    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("BilingualBopomofo", isDirectory: true)
            .appendingPathComponent("local_habits.json", isDirectory: false)
    }
}
