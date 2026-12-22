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

    /// A pick of `candidate` for a reading right after a given character, fading with time.
    public struct ContextPick: Codable, Equatable, Sendable {
        public var count: Int
        public var lastUsed: TimeInterval
    }

    private struct PersistedPayload: Codable {
        var rememberHabitualSentences: Bool
        var enableChineseContinuation: Bool
        var habitualSentences: [String: HabitualSentenceRecord]
        var excludedWords: Set<String>
        var chinesePreferenceCounts: [String: [String: Int]]
        var userBigrams: [String: [String: Int]]
        var englishUsageCounts: [String: Int]
        var contextPicks: [String: [String: ContextPick]]?  // optional: files saved before it existed still load
        var englishOverChinese: [String: Int]?
    }

    public var rememberHabitualSentences: Bool = true
    public let promotionThreshold: Int = 3
    public let expirationSeconds: TimeInterval = 90 * 24 * 3600
    /// Sentences seen fewer than `promotionThreshold` times are only candidates: they are kept briefly and
    /// in limited number, so the file never becomes a log of everything typed.
    public let pendingExpirationSeconds: TimeInterval = 14 * 24 * 3600
    public let maxPendingSentences = 200
    /// Pick counts saturate so one habit cannot grow without bound and drown the lexicon scores.
    public static let maxSelectionCount = 30

    public var enableChineseContinuation: Bool = true

    public private(set) var habitualSentences: [String: HabitualSentenceRecord] = [:]
    public private(set) var excludedWords: Set<String> = []
    public private(set) var chinesePreferenceCounts: [String: [String: Int]] = [:]
    public private(set) var userBigrams: [String: [String: Int]] = [:]
    public private(set) var englishUsageCounts: [String: Int] = [:]
    /// Keys the user turned from Chinese back into English with ↓, and how often.
    public private(set) var englishOverChinese: [String: Int] = [:]
    /// Turned back this often, the keys are English from then on.
    public static let englishOverChineseThreshold = 2
    /// "previous character<TAB>reading" → candidate picks (McBopomofo-style user override memory).
    public private(set) var contextPicks: [String: [String: ContextPick]] = [:]
    /// A context pick counts half after a week, so a one-off pick stops steering after a few weeks.
    public static let contextHalfLife: TimeInterval = 7 * 24 * 3600
    public static let maxContextKeys = 3000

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

    /// Modification date of the file as last read or written here; another process may have changed it since.
    private var syncedDate: Date?

    public init() {}

    /// One instance per process (see CustomPhraseManager.shared): avoids controllers overwriting each other's learning.
    public static let shared: LocalHabitLearner = {
        let learner = LocalHabitLearner()
        learner.reloadIfChanged() // absent on first run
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
        pruneHabitualSentences(now: timestamp)
    }

    /// Whether a record is a learned sentence (shown and used for continuation) rather than a candidate.
    public func isPromoted(_ record: HabitualSentenceRecord) -> Bool {
        return record.isManual || record.count >= promotionThreshold
    }

    /// Drops expired records (candidates after 14 days, learned sentences after 90) and the oldest
    /// candidates beyond `maxPendingSentences`.
    public func pruneHabitualSentences(now: TimeInterval = Date().timeIntervalSince1970) {
        habitualSentences = habitualSentences.filter { _, record in
            if record.isManual { return true }
            let age = now - record.lastUsedTimestamp
            return age <= (isPromoted(record) ? expirationSeconds : pendingExpirationSeconds)
        }
        let pending = habitualSentences.values.filter { !isPromoted($0) }
        if pending.count > maxPendingSentences {
            let oldest = pending.sorted { $0.lastUsedTimestamp < $1.lastUsedTimestamp }
            for record in oldest.prefix(pending.count - maxPendingSentences) {
                habitualSentences.removeValue(forKey: record.sentence)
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
        let cap = Self.maxSelectionCount
        // Picking another word halves its rivals, so a changed habit wins after a few picks instead of having to
        // outnumber the old count. A phrase is also recorded under its last syllable: it is no rival to single characters.
        for rival in (chinesePreferenceCounts[reading] ?? [:]).keys where rival != candidate && rival.count == candidate.count {
            Self.halve(&chinesePreferenceCounts, reading, rival)
            if let previousWord { Self.halve(&userBigrams, previousWord, rival) }
        }
        chinesePreferenceCounts[reading, default: [:]][candidate] = min(cap, (chinesePreferenceCounts[reading]?[candidate] ?? 0) + 1)
        if let prev = previousWord, !prev.isEmpty {
            userBigrams[prev, default: [:]][candidate] = min(cap, (userBigrams[prev]?[candidate] ?? 0) + 1)
        }
    }

    private static func halve(_ counts: inout [String: [String: Int]], _ key: String, _ word: String) {
        guard let count = counts[key]?[word] else { return }
        counts[key]?[word] = count > 1 ? count / 2 : nil
    }

    public func recordContextPick(previous: String, reading: String, candidate: String,
                                  now: TimeInterval = Date().timeIntervalSince1970) {
        guard !previous.isEmpty, !reading.isEmpty, !candidate.isEmpty else { return }
        let key = previous + "\t" + reading
        var picks = contextPicks[key] ?? [:]
        for (rival, pick) in picks where rival != candidate {  // as in recordChineseSelection
            picks[rival] = pick.count > 1 ? ContextPick(count: pick.count / 2, lastUsed: pick.lastUsed) : nil
        }
        let count = min(Self.maxSelectionCount, (picks[candidate]?.count ?? 0) + 1)
        picks[candidate] = ContextPick(count: count, lastUsed: now)
        contextPicks[key] = picks
        if contextPicks.count > Self.maxContextKeys {
            let stalest = contextPicks.min { a, b in
                (a.value.values.map(\.lastUsed).max() ?? 0) < (b.value.values.map(\.lastUsed).max() ?? 0)
            }
            if let stalest { contextPicks.removeValue(forKey: stalest.key) }
        }
    }

    /// The candidate the user picked for `reading` after `previous`, while that memory is still strong:
    /// the most recent pick wins over an older one with the same count.
    public func contextPick(previous: String, reading: String, now: TimeInterval = Date().timeIntervalSince1970) -> String? {
        guard let picks = contextPicks[previous + "\t" + reading] else { return nil }
        let scored = picks.compactMap { candidate, pick -> (String, Double)? in
            guard !excludedWords.contains(candidate) else { return nil }
            let age = max(0, now - pick.lastUsed)
            return (candidate, Double(pick.count) * pow(0.5, age / Self.contextHalfLife))
        }
        guard let best = scored.max(by: { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 > $1.0 }), best.1 >= 0.5 else { return nil }
        return best.0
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

    public static let englishUsageBoostPerUse = 500

    public func recordEnglishOverChinese(keys: String) {
        let keys = keys.lowercased()
        guard !keys.isEmpty else { return }
        englishOverChinese[keys] = min(Self.maxSelectionCount, (englishOverChinese[keys] ?? 0) + 1)
    }

    public func prefersEnglish(keys: String) -> Bool {
        (englishOverChinese[keys.lowercased()] ?? 0) >= Self.englishOverChineseThreshold
    }

    public func recordEnglishUsage(word: String, into trie: EnglishTrie) {
        let word = word.lowercased()
        guard !word.isEmpty else { return }
        englishUsageCounts[word] = min(Self.maxSelectionCount, (englishUsageCounts[word] ?? 0) + 1)
        applyEnglishUsage(to: trie)
    }

    /// Mirrors the persisted counts into the trie; call after load or clear so stale boosts don't linger.
    public func applyEnglishUsage(to trie: EnglishTrie) {
        trie.usageBoosts = englishUsageCounts.mapValues { $0 * Self.englishUsageBoostPerUse }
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
            englishUsageCounts: englishUsageCounts,
            contextPicks: contextPicks,
            englishOverChinese: englishOverChinese
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        try data.write(to: url, options: .atomic)
        // Typing habits are personal: readable by this user only.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        syncedDate = url.fileModificationDate
    }

    /// Re-reads the file when something else wrote it since our last load or save. Call before an edit in the Studio.
    @discardableResult
    public func reloadIfChanged(from url: URL = LocalHabitLearner.defaultStorageURL()) -> Bool {
        guard let date = url.fileModificationDate, date != syncedDate else { return false }
        if (try? load(from: url)) != nil { return true }
        url.keepDamagedCopy()
        syncedDate = date
        return false
    }

    /// Saves what typing taught, unless the Studio wrote the file meanwhile: it only does so when the user deletes
    /// or edits something, which must not come back. What was learned since the last save is dropped then.
    /// shortcut: no lock between that check and the write, add a file lock if both processes ever save within milliseconds.
    public func saveLearning(to url: URL = LocalHabitLearner.defaultStorageURL()) throws {
        if !reloadIfChanged(from: url) { try save(to: url) }
    }

    /// Forgets which candidates were picked (reading preferences and word-pair habits).
    public func clearSelectionMemory() {
        chinesePreferenceCounts.removeAll()
        userBigrams.removeAll()
        contextPicks.removeAll()
    }

    /// Forgets one learned pick: `candidate` for `reading`, in every context it was picked in.
    public func forgetPick(reading: String, candidate: String) {
        func drop<V>(_ dict: inout [String: [String: V]], _ key: String) {
            dict[key]?[candidate] = nil
            if dict[key]?.isEmpty == true { dict[key] = nil }
        }
        drop(&chinesePreferenceCounts, reading)
        for key in contextPicks.keys where key.hasSuffix("\t" + reading) { drop(&contextPicks, key) }
        for key in userBigrams.keys { drop(&userBigrams, key) }
    }

    /// Forgets one English word's usage boost and its preference over the Chinese read from the same keys.
    public func forgetEnglishWord(_ word: String) {
        let word = word.lowercased()
        englishUsageCounts[word] = nil
        englishOverChinese[word] = nil
    }

    /// Forgets English words' usage boosts (the words themselves stay in the dictionary).
    public func clearEnglishUsage() {
        englishUsageCounts.removeAll()
        englishOverChinese.removeAll()
    }

    /// Replaces everything learned with `other`'s, e.g. for Studio's 試打, which learns into a copy
    /// that is never saved so trying keys out does not end up in the user's data.
    public func copyContents(from other: LocalHabitLearner) {
        rememberHabitualSentences = other.rememberHabitualSentences
        enableChineseContinuation = other.enableChineseContinuation
        habitualSentences = other.habitualSentences
        excludedWords = other.excludedWords
        chinesePreferenceCounts = other.chinesePreferenceCounts
        userBigrams = other.userBigrams
        englishUsageCounts = other.englishUsageCounts
        contextPicks = other.contextPicks
        englishOverChinese = other.englishOverChinese
    }

    public func load(from url: URL) throws {
        let date = url.fileModificationDate  // before reading, so a write in between is seen next time
        let data = try Data(contentsOf: url)
        let payload = try JSONDecoder().decode(PersistedPayload.self, from: data)
        rememberHabitualSentences = payload.rememberHabitualSentences
        enableChineseContinuation = payload.enableChineseContinuation
        // Counts are clamped: an absurd one in the file would overflow and crash on every activation.
        func clamp(_ count: Int) -> Int { min(max(count, 0), Self.maxSelectionCount) }
        habitualSentences = payload.habitualSentences.mapValues { record in
            var record = record
            record.count = min(max(record.count, 0), 1_000_000)
            return record
        }
        excludedWords = payload.excludedWords
        chinesePreferenceCounts = payload.chinesePreferenceCounts.mapValues { $0.mapValues(clamp) }
        userBigrams = payload.userBigrams.mapValues { $0.mapValues(clamp) }
        englishUsageCounts = payload.englishUsageCounts.mapValues(clamp)
        contextPicks = (payload.contextPicks ?? [:]).mapValues {
            $0.mapValues { ContextPick(count: clamp($0.count), lastUsed: $0.lastUsed) }
        }
        englishOverChinese = (payload.englishOverChinese ?? [:]).mapValues(clamp)
        pruneHabitualSentences()
        syncedDate = date
    }

    public static func defaultStorageURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("Mixduo", isDirectory: true)
            .appendingPathComponent("local_habits.json", isDirectory: false)
    }
}
