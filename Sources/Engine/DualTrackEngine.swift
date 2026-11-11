import Foundation

public enum EngineMode {
    case bilingual          // 雙軌中英混打模式 (預設)
    case pureEnglish        // 純英文模式 (Shift 鎖定)
    case candidateSelecting // 候選字選擇中 (支援 1~9 / asdfghjkl 選字與 Space 換頁)
}

public struct EngineAction: Equatable {
    public enum ActionType: Equatable {
        case passThrough                // 鍵盤事件不攔截，由系統處理
        case updateComposition          // 更新組字狀態 (Marked Text)
        case commitText(String)         // 送出文字上屏
        case showCandidates([String])   // 顯示選字清單
    }

    public let type: ActionType
    public let displayText: String        // 顯示在組字區或浮動視窗的文字
    public let englishPrediction: String? // 英文預測詞或中文聯想/常用句提示 (可按 Tab 補完)
    public let chineseCandidates: [String] // 中文候選字
    public let aiReranked: Bool           // 本輪是否觸發了 ANE AI 同音字自動校正

    public init(
        type: ActionType,
        displayText: String = "",
        englishPrediction: String? = nil,
        chineseCandidates: [String] = [],
        aiReranked: Bool = false
    ) {
        self.type = type
        self.displayText = displayText
        self.englishPrediction = englishPrediction
        self.chineseCandidates = chineseCandidates
        self.aiReranked = aiReranked
    }
}

public final class DualTrackEngine: @unchecked Sendable {
    public static let candidatePageSize = 9

    public private(set) var mode: EngineMode = .bilingual
    public private(set) var rawInputBuffer: String = ""
    public private(set) var currentSyllable: String = ""
    public private(set) var committedChineseSegments: [String] = []
    public private(set) var committedReadings: [String] = []
    public private(set) var manuallySelectedIndices: Set<Int> = []
    public private(set) var ambiguousSlots: [AmbiguousSlot] = []
    public private(set) var lastResolvedReading: String = ""
    public private(set) var activeCandidates: [String] = []
    public private(set) var selectedCandidateIndex: Int = 0

    /// 組字緩衝區內游標位置（0...committedChineseSegments.count），支援傳統輸入法 ← / → 游標回頭改字
    public private(set) var cursorIndex: Int = 0
    /// Shift + ← / → 圈詞加詞範圍
    public private(set) var selectionRange: Range<Int>? = nil
    /// 當前選字模式鎖定要替換的組字區索引（nil 表示附加符號如 ` 符號表）
    public private(set) var selectingTargetIndex: Int? = nil
    /// 最近一次透過 Shift + ← / → + Enter 現場圈詞加入的自訂詞彙
    public private(set) var lastAddedCustomPhrase: String? = nil

    public let englishTrie: EnglishTrie
    public let bopomofoParser: BopomofoParser
    public let aiReranker: ANEHomophoneReranker
    public let lifecycleManager: ANERerankerLifecycleManager
    public let customPhraseManager: CustomPhraseManager
    public let habitLearner: LocalHabitLearner

    // 配置開關
    public var autoSpaceAfterEnglish: Bool = true
    public var smartNumericDisambiguation: Bool = true
    public var autoFixInvertedBopomofo: Bool = true
    public var autoRecoverTyposAndOmissions: Bool = true
    public var singleIAsEnglish: Bool = false
    public var autoPairBrackets: Bool = false
    public var useHomeRowSelectionKeys: Bool = false
    public var autoCommitOnEndingPunctuation: Bool = true
    public var enableDeveloperTerms: Bool = false {
        didSet {
            if enableDeveloperTerms {
                SmartMacroConverter.loadDeveloperTerms(into: englishTrie)
            }
        }
    }

    // MARK: - Candidate Pagination Helpers (小麥注音 / 新注音多頁翻頁機制)

    public var candidatePageIndex: Int {
        guard !activeCandidates.isEmpty else { return 0 }
        return selectedCandidateIndex / Self.candidatePageSize
    }

    public var totalCandidatePages: Int {
        guard !activeCandidates.isEmpty else { return 0 }
        return (activeCandidates.count + Self.candidatePageSize - 1) / Self.candidatePageSize
    }

    public var currentPageCandidates: [String] {
        guard !activeCandidates.isEmpty else { return [] }
        let start = candidatePageIndex * Self.candidatePageSize
        let end = min(start + Self.candidatePageSize, activeCandidates.count)
        guard start < end else { return [] }
        return Array(activeCandidates[start..<end])
    }

    public var currentPageSelectedIndex: Int {
        return selectedCandidateIndex % Self.candidatePageSize
    }

    public init(
        englishTrie: EnglishTrie = EnglishTrie(),
        bopomofoParser: BopomofoParser = BopomofoParser(),
        aiReranker: ANEHomophoneReranker = ANEHomophoneReranker(),
        lifecycleManager: ANERerankerLifecycleManager = ANERerankerLifecycleManager(),
        customPhraseManager: CustomPhraseManager = CustomPhraseManager(),
        habitLearner: LocalHabitLearner = LocalHabitLearner()
    ) {
        self.englishTrie = englishTrie
        self.bopomofoParser = bopomofoParser
        self.aiReranker = aiReranker
        self.lifecycleManager = lifecycleManager
        self.customPhraseManager = customPhraseManager
        self.habitLearner = habitLearner
        self.englishTrie.loadBuiltinCommonWords()
    }

    public func togglePureEnglishMode() {
        if mode == .pureEnglish {
            mode = .bilingual
        } else {
            mode = .pureEnglish
        }
    }

    public func reset() {
        if mode == .candidateSelecting {
            mode = .bilingual
        }
        rawInputBuffer = ""
        currentSyllable = ""
        committedChineseSegments.removeAll()
        committedReadings.removeAll()
        manuallySelectedIndices.removeAll()
        ambiguousSlots.removeAll()
        activeCandidates.removeAll()
        selectedCandidateIndex = 0
        cursorIndex = 0
        selectionRange = nil
        selectingTargetIndex = nil
    }

    // MARK: - Cursor & Candidate Selection Mechanics (融合小麥注音 / 新注音 / macOS 內建注音)

    /// 根據指定字元索引重新組裝同音候選詞（包含多字詞與單字同音字）
    private func rebuildCandidatesForSegment(at targetIdx: Int) {
        guard targetIdx >= 0 && targetIdx < committedChineseSegments.count else { return }
        selectingTargetIndex = targetIdx

        guard targetIdx < committedReadings.count, !committedReadings[targetIdx].isEmpty else {
            activeCandidates = [committedChineseSegments[targetIdx]]
            selectedCandidateIndex = 0
            return
        }

        let reading = committedReadings[targetIdx]
        lastResolvedReading = reading

        var candidates: [String] = []
        let currentChar = committedChineseSegments[targetIdx]

        // 1. 檢查以 targetIdx 結尾的 2~4 字同音詞彙
        for length in [4, 3, 2] where targetIdx + 1 >= length {
            let startIdx = targetIdx + 1 - length
            let sliceReadings = Array(committedReadings[startIdx...targetIdx])
            if sliceReadings.allSatisfy({ !$0.isEmpty }) {
                let customMatches = customPhraseManager.lookupChinesePhrases(reading: sliceReadings.joined())
                let builtinMatches = bopomofoParser.lookupPhrases(readings: sliceReadings)
                for phrase in customMatches + builtinMatches where !candidates.contains(phrase) {
                    candidates.append(phrase)
                }
            }
        }

        // 2. 單字自訂詞與內建同音字（完整保留所有同音字供 Space 換頁挑選）
        let prevWord = targetIdx > 0 ? committedChineseSegments[targetIdx - 1] : nil
        let singleCustom = customPhraseManager.lookupChinesePhrases(reading: reading)
        let singleBuiltin = bopomofoParser.lookup(syllables: reading)
        let mergedSingles = singleCustom + singleBuiltin.filter { !singleCustom.contains($0) }
        let rankedSingles = habitLearner.rankChineseCandidates(
            mergedSingles,
            reading: reading,
            previousWord: prevWord
        )

        if !candidates.contains(currentChar) {
            candidates.insert(currentChar, at: 0)
        }
        for item in rankedSingles where !candidates.contains(item) {
            candidates.append(item)
        }

        if autoRecoverTyposAndOmissions {
            for fuzzySyllable in BopomofoTypoRecovery.expandFuzzySyllables(reading) {
                for fuzzyChar in bopomofoParser.lookup(syllables: fuzzySyllable).prefix(2) {
                    if !candidates.contains(fuzzyChar) {
                        candidates.append(fuzzyChar)
                    }
                }
            }
        }

        activeCandidates = candidates
        selectedCandidateIndex = candidates.firstIndex(of: currentChar) ?? 0
    }

    /// 傳統輸入法 ← 左方向鍵：
    /// - 若選字窗已開啟 (.candidateSelecting)：切換至上一個候選字
    /// - 若在組字模式 (.bilingual)：將組字區游標往左移一格（若按住 Shift 則向左擴展圈詞範圍）
    public func handleLeftArrow(isShiftPressed: Bool = false) -> EngineAction? {
        if mode == .candidateSelecting {
            return moveCandidateSelection(delta: -1)
        }
        guard rawInputBuffer.isEmpty && !committedChineseSegments.isEmpty else { return nil }

        if isShiftPressed {
            guard cursorIndex > 0 else { return nil }
            let newPos = cursorIndex - 1
            if let existing = selectionRange {
                let lower = min(existing.lowerBound, newPos)
                let upper = max(existing.upperBound, cursorIndex)
                selectionRange = lower..<upper
            } else {
                selectionRange = newPos..<cursorIndex
            }
            cursorIndex = newPos
        } else {
            selectionRange = nil
            if cursorIndex > 0 {
                cursorIndex -= 1
            }
        }

        let targetIdx = cursorIndex > 0 ? (cursorIndex - 1) : 0
        rebuildCandidatesForSegment(at: targetIdx)
        return buildCompositionAction()
    }

    /// 傳統輸入法 → 右方向鍵：
    /// - 若選字窗已開啟 (.candidateSelecting)：切換至下一個候選字
    /// - 若在組字模式 (.bilingual)：將組字區游標往右移一格（若按住 Shift 則向右擴展圈詞範圍）
    public func handleRightArrow(isShiftPressed: Bool = false) -> EngineAction? {
        if mode == .candidateSelecting {
            return moveCandidateSelection(delta: 1)
        }
        guard rawInputBuffer.isEmpty && !committedChineseSegments.isEmpty else { return nil }

        if isShiftPressed {
            guard cursorIndex < committedChineseSegments.count else { return nil }
            let newPos = cursorIndex + 1
            if let existing = selectionRange {
                let lower = min(existing.lowerBound, cursorIndex)
                let upper = max(existing.upperBound, newPos)
                selectionRange = lower..<upper
            } else {
                selectionRange = cursorIndex..<newPos
            }
            cursorIndex = newPos
        } else {
            selectionRange = nil
            if cursorIndex < committedChineseSegments.count {
                cursorIndex += 1
            }
        }

        let targetIdx = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : 0
        rebuildCandidatesForSegment(at: targetIdx)
        return buildCompositionAction()
    }

    /// 按下 ↓ 下方向鍵：針對游標所在字元開啟選字模式，或切換至下一個候選字
    public func handleDownArrow() -> EngineAction? {
        if mode == .candidateSelecting {
            return moveCandidateSelection(delta: 1)
        }
        guard rawInputBuffer.isEmpty && !committedChineseSegments.isEmpty else { return nil }
        let targetIdx = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : 0
        rebuildCandidatesForSegment(at: targetIdx)
        guard !activeCandidates.isEmpty else { return nil }
        mode = .candidateSelecting
        if activeCandidates.count > 1 {
            return moveCandidateSelection(delta: 1)
        }
        return buildCompositionAction()
    }

    /// 按下 ↑ 上方向鍵：在選字模式中切換至上一個候選字
    public func handleUpArrow() -> EngineAction? {
        if mode == .candidateSelecting {
            return moveCandidateSelection(delta: -1)
        }
        return nil
    }

    /// 按下 ↓ 下方向鍵進入選字模式（進入後可直接按 1~9 數字鍵或 Space 換頁選字）
    public func enterCandidateSelectingMode() -> EngineAction? {
        guard rawInputBuffer.isEmpty && !committedChineseSegments.isEmpty else {
            return nil
        }
        let targetIdx = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : 0
        if activeCandidates.isEmpty || selectingTargetIndex != targetIdx {
            rebuildCandidatesForSegment(at: targetIdx)
        }
        guard !activeCandidates.isEmpty else { return nil }
        mode = .candidateSelecting
        return EngineAction(
            type: .showCandidates(activeCandidates),
            displayText: committedChineseSegments.joined(),
            chineseCandidates: activeCandidates
        )
    }

    /// 在選字模式中按 Space 或 PageDown 翻至下一頁（每頁 9 個候選字）
    public func nextCandidatePage() -> EngineAction? {
        guard !activeCandidates.isEmpty else { return nil }
        mode = .candidateSelecting
        let totalPages = max(1, totalCandidatePages)
        let nextPage = (candidatePageIndex + 1) % totalPages
        let nextIndex = nextPage * Self.candidatePageSize
        if selectingTargetIndex == nil {
            selectedCandidateIndex = nextIndex
            return buildCompositionAction()
        }
        return selectCandidateByIndex(nextIndex, exitSelectingMode: false)
    }

    /// 在選字模式中按 PageUp 翻至上一頁
    public func previousCandidatePage() -> EngineAction? {
        guard !activeCandidates.isEmpty else { return nil }
        mode = .candidateSelecting
        let totalPages = max(1, totalCandidatePages)
        let prevPage = (candidatePageIndex - 1 + totalPages) % totalPages
        let prevIndex = prevPage * Self.candidatePageSize
        if selectingTargetIndex == nil {
            selectedCandidateIndex = prevIndex
            return buildCompositionAction()
        }
        return selectCandidateByIndex(prevIndex, exitSelectingMode: false)
    }

    /// 使用方向鍵即時切換同音候選字（支援跨頁自動翻頁）
    public func moveCandidateSelection(delta: Int) -> EngineAction? {
        let count = activeCandidates.count
        guard rawInputBuffer.isEmpty && count > 0 else {
            return nil
        }
        if selectingTargetIndex == nil && !committedChineseSegments.isEmpty {
            selectingTargetIndex = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : 0
        }
        mode = .candidateSelecting
        let nextIndex = (selectedCandidateIndex + delta + count) % count
        if selectingTargetIndex == nil {
            selectedCandidateIndex = nextIndex
            return buildCompositionAction()
        }
        return selectCandidateByIndex(nextIndex, exitSelectingMode: false)
    }

    /// 透過全域 0-based 索引選取候選字
    public func selectCandidateByIndex(_ index: Int, exitSelectingMode: Bool = true) -> EngineAction? {
        guard index >= 0 && index < activeCandidates.count else { return nil }
        let chosen = activeCandidates[index]
        selectedCandidateIndex = index

        if let targetIdx = selectingTargetIndex, targetIdx >= 0 && targetIdx < committedChineseSegments.count {
            let reading = targetIdx < committedReadings.count ? committedReadings[targetIdx] : lastResolvedReading
            selectChineseCandidate(chosen, forReading: reading, atSegmentIndex: targetIdx)
        } else if selectingTargetIndex == nil && mode == .candidateSelecting {
            // 從 ` 符號表選取全形標點符號插入游標位置
            insertSegmentAtCursor(text: chosen, reading: "")
        } else if !lastResolvedReading.isEmpty {
            selectChineseCandidate(chosen, forReading: lastResolvedReading)
        }

        if exitSelectingMode && mode == .candidateSelecting {
            mode = .bilingual
        }
        return buildCompositionAction()
    }

    /// 透過當前分頁內的 0...8 索引（對應鍵盤 1~9 或 asdfghjkl）選取候選字
    public func selectCandidateInCurrentPage(_ pageRelativeIndex: Int, exitSelectingMode: Bool = true) -> EngineAction? {
        guard pageRelativeIndex >= 0 && pageRelativeIndex < Self.candidatePageSize else { return nil }
        let globalIndex = candidatePageIndex * Self.candidatePageSize + pageRelativeIndex
        return selectCandidateByIndex(globalIndex, exitSelectingMode: exitSelectingMode)
    }

    /// 使用者手動從候選清單挑選特定字詞時，記錄於本機習慣學習器並替換目標位置字詞
    public func selectChineseCandidate(_ candidate: String, forReading reading: String, atSegmentIndex targetIndex: Int? = nil) {
        let idx = targetIndex ?? (committedChineseSegments.count - 1)
        let prevWord = (idx > 0 && idx <= committedChineseSegments.count) ? committedChineseSegments[idx - 1] : nil
        if !reading.isEmpty {
            habitLearner.recordChineseSelection(reading: reading, candidate: candidate, previousWord: prevWord)
        }
        if !committedChineseSegments.isEmpty && idx >= 0 && idx < committedChineseSegments.count {
            if candidate.count > 1 && (idx + 1) >= candidate.count {
                let startIdx = idx + 1 - candidate.count
                // Also remember the whole phrase under its full reading so sentence composition prefers it next time.
                if idx < committedReadings.count, !committedReadings[startIdx...idx].contains(where: \.isEmpty) {
                    habitLearner.recordChineseSelection(
                        reading: committedReadings[startIdx...idx].joined(separator: " "),
                        candidate: candidate
                    )
                }
                for (offset, ch) in candidate.enumerated() {
                    committedChineseSegments[startIdx + offset] = String(ch)
                    manuallySelectedIndices.insert(startIdx + offset)
                }
            } else {
                committedChineseSegments[idx] = candidate
                manuallySelectedIndices.insert(idx)
            }
        } else {
            insertSegmentAtCursor(text: candidate, reading: reading, markManual: true)
        }
    }

    /// 三段式階層 Esc 處理（對齊小麥注音與新注音行為）：
    /// 1. 若在選字模式 (.candidateSelecting)：只關閉選字窗回到 .bilingual，保留已打好的整句中文字
    /// 2. 若正在拼打未完成的注音符號 (rawInputBuffer 非空) 且已有中文字：只清除未完成的注音符號，保留已打好的中文字
    /// 3. 否則清空整個組字緩衝區
    public func handleEscape() -> EngineAction? {
        if mode == .candidateSelecting {
            mode = .bilingual
            return buildCompositionAction()
        }
        if (!rawInputBuffer.isEmpty || !currentSyllable.isEmpty) && !committedChineseSegments.isEmpty {
            rawInputBuffer = ""
            currentSyllable = ""
            return buildCompositionAction()
        }
        if !rawInputBuffer.isEmpty || !committedChineseSegments.isEmpty || selectionRange != nil {
            reset()
            return EngineAction(type: .updateComposition, displayText: "")
        }
        return nil
    }

    private func insertSegmentAtCursor(text: String, reading: String, markManual: Bool = false) {
        let insertIdx = min(max(0, cursorIndex), committedChineseSegments.count)
        committedChineseSegments.insert(text, at: insertIdx)
        if committedReadings.count >= insertIdx {
            committedReadings.insert(reading, at: insertIdx)
        } else {
            committedReadings.append(reading)
        }

        // 平移後續的 manuallySelectedIndices 與 ambiguousSlots
        var shiftedManual = Set<Int>()
        for mIdx in manuallySelectedIndices {
            shiftedManual.insert(mIdx >= insertIdx ? mIdx + 1 : mIdx)
        }
        if markManual {
            shiftedManual.insert(insertIdx)
        }
        manuallySelectedIndices = shiftedManual

        ambiguousSlots = ambiguousSlots.map { slot in
            if slot.segmentIndex >= insertIdx {
                return AmbiguousSlot(
                    segmentIndex: slot.segmentIndex + 1,
                    reading: slot.reading,
                    candidates: slot.candidates
                )
            }
            return slot
        }

        cursorIndex = insertIdx + 1
        selectingTargetIndex = insertIdx
        selectionRange = nil
    }

    private func buildCompositionAction(aiReranked: Bool = false) -> EngineAction {
        let combined = committedChineseSegments.joined()
        let habitualNext = habitLearner.predictHabitualSentenceContinuation(forPrefix: combined).first
        let continuationNext = habitualNext ?? habitLearner.predictNextChineseContinuation(forSegments: committedChineseSegments)
        return EngineAction(
            type: .updateComposition,
            displayText: combined,
            englishPrediction: continuationNext,
            chineseCandidates: activeCandidates,
            aiReranked: aiReranked
        )
    }

    /// 根據前後注音音節自動配詞（例如連打 hk4 g4「ㄘㄜˋ ㄕˋ」自動將「測是」組詞修正為「測試」）
    private func applyPhraseCollocation(endingAt endCount: Int? = nil) -> (didMatch: Bool, lastCharOverride: String?, alternativePhrases: [String]) {
        let total = endCount ?? committedReadings.count
        guard committedReadings.count == committedChineseSegments.count,
              total >= 2,
              total <= committedReadings.count else {
            return (false, nil, [])
        }

        // Whole-sentence composition (Viterbi) over each run of segments the user has not fixed by hand.
        var changed = false
        var runStart = 0
        for index in 0...total {
            let isBoundary = index == total
                || manuallySelectedIndices.contains(index)
                || committedReadings[index].isEmpty
            guard isBoundary else { continue }
            if index - runStart >= 2, recompose(range: runStart..<index) { changed = true }
            runStart = index + 1
        }

        // Alternatives for the phrase that ends at the cursor, for the candidate window.
        var alternatives: [String] = []
        for length in [4, 3, 2] where length <= total {
            let range = (total - length)..<total
            guard !range.contains(where: { manuallySelectedIndices.contains($0) || committedReadings[$0].isEmpty }) else { continue }
            let words = compositionCandidates(Array(committedReadings[range])).map(\.word)
            if words.contains(committedChineseSegments[range].joined()) {
                alternatives = words.filter { $0 != committedChineseSegments[range].joined() }
                break
            }
        }
        return (changed, changed ? committedChineseSegments[total - 1] : nil, alternatives)
    }

    /// Re-picks the characters in `range` with SentenceComposer; returns whether anything changed.
    private func recompose(range: Range<Int>) -> Bool {
        let readings = Array(committedReadings[range])
        let segments = SentenceComposer.compose(readings: readings) { key in
            compositionCandidates(key.components(separatedBy: " "))
        }
        var changed = false
        var position = range.lowerBound
        for segment in segments {
            let chars = Array(segment.word).map(String.init)
            // Unknown syllables come back as their reading; keep whatever the user already has there.
            if chars.count == segment.readingCount {
                for (offset, char) in chars.enumerated() where committedChineseSegments[position + offset] != char {
                    committedChineseSegments[position + offset] = char
                    changed = true
                }
            }
            position += segment.readingCount
        }
        return changed
    }

    /// Scored candidates for a reading sequence: user phrases first, then the lexicon; excluded words removed.
    private func compositionCandidates(_ readings: [String]) -> [LexiconStore.Entry] {
        let custom = customPhraseManager.lookupChinesePhrases(reading: readings.joined())
            .filter { $0.count == readings.count }
            .map { LexiconStore.Entry(word: $0, score: SentenceComposer.userPhraseScore) }
        var lexicon = bopomofoParser.scoredLookup(readings: readings)
        // Words the user picked for this reading before move to the top (each extra pick adds a little).
        let learned = habitLearner.chinesePreferenceCounts[readings.joined(separator: " ")] ?? [:]
        if !learned.isEmpty, let top = lexicon.map(\.score).max() {
            lexicon = lexicon.map { entry in
                guard let picks = learned[entry.word], picks > 0 else { return entry }
                return LexiconStore.Entry(word: entry.word, score: top + 0.1 * Double(min(picks, 20)))
            }.sorted { $0.score > $1.score }
        }
        var seen = Set<String>()
        return (custom + lexicon).filter { !habitLearner.excludedWords.contains($0.word) && seen.insert($0.word).inserted }
    }

    /// 供整句組字時加入多字詞（例如雙字詞「紀錄/記錄」、「反應/反映」）並觸發 ANE AI 重讀
    @discardableResult
    public func appendChinesePhrase(text: String, reading: String) -> Bool {
        let index = committedChineseSegments.count
        committedChineseSegments.append(text)
        committedReadings.append(reading)
        cursorIndex = committedChineseSegments.count
        if let confusionList = aiReranker.confusionCandidates(for: reading) {
            ambiguousSlots.append(
                AmbiguousSlot(segmentIndex: index, reading: reading, candidates: confusionList)
            )
        }
        return lifecycleManager.rerankSentence(
            segments: &committedChineseSegments,
            ambiguousSlots: ambiguousSlots
        )
    }

    public func handleTab() -> EngineAction? {
        guard mode != .pureEnglish else { return nil }

        // 情境 A：當剛打完中文字（rawInputBuffer 為空），按 Tab 接受「常用句」或「中文聯想字」接續！
        if rawInputBuffer.isEmpty && !committedChineseSegments.isEmpty {
            let currentPrefix = committedChineseSegments.joined()
            if let habitualSuffix = habitLearner.predictHabitualSentenceContinuation(forPrefix: currentPrefix).first {
                insertSegmentAtCursor(text: habitualSuffix, reading: "")
                let updated = committedChineseSegments.joined()
                let nextContinuation = habitLearner.predictNextChineseContinuation(forSegments: committedChineseSegments)
                return EngineAction(
                    type: .updateComposition,
                    displayText: updated,
                    englishPrediction: nextContinuation
                )
            }
            if let nextChar = habitLearner.predictNextChineseContinuation(forSegments: committedChineseSegments) {
                insertSegmentAtCursor(text: nextChar, reading: "")
                let updated = committedChineseSegments.joined()
                let furtherContinuation = habitLearner.predictNextChineseContinuation(forSegments: committedChineseSegments)
                return EngineAction(
                    type: .updateComposition,
                    displayText: updated,
                    englishPrediction: furtherContinuation
                )
            }
            return nil
        }

        guard !rawInputBuffer.isEmpty else { return nil }

        // 情境 B：檢查是否符合 ~~ 快捷文字展開
        if rawInputBuffer.hasPrefix("~~"), let expanded = customPhraseManager.matchSnippet(trigger: rawInputBuffer) {
            let prefixChinese = committedChineseSegments.joined()
            reset()
            return EngineAction(type: .commitText(prefixChinese + expanded))
        }

        // 情境 C：接受英文第一順位預測補完（過濾排除詞庫，並進行本機詞頻自適應加權學習）
        let predictions = englishTrie.predict(prefix: rawInputBuffer, maxCount: 5)
            .filter { !habitLearner.excludedWords.contains($0.word) }
        if let topWord = predictions.first?.word {
            habitLearner.recordEnglishUsage(word: topWord, into: englishTrie)
            let prefixChinese = committedChineseSegments.joined()
            let combined = prefixChinese + topWord
            let formatted = autoSpaceAfterEnglish ? ChineseEnglishAutoSpacer.format(combined) + " " : combined
            habitLearner.recordCommittedText(formatted, isPureEnglishMode: false)
            reset()
            return EngineAction(type: .commitText(formatted))
        }

        let combined = committedChineseSegments.joined() + rawInputBuffer
        let formatted = autoSpaceAfterEnglish ? ChineseEnglishAutoSpacer.format(combined) + " " : combined
        habitLearner.recordCommittedText(formatted, isPureEnglishMode: false)
        reset()
        return EngineAction(type: .commitText(formatted))
    }

    public func handleEnter() -> EngineAction? {
        // 若正在使用 Shift + ← / → 現場圈詞加詞，按 Enter 立即將圈選範圍註冊進個人詞庫（不直接上屏）
        if let range = selectionRange,
           range.count >= 2,
           range.upperBound <= committedChineseSegments.count,
           range.upperBound <= committedReadings.count {
            let phrase = committedChineseSegments[range].joined()
            let reading = committedReadings[range].joined()
            if !phrase.isEmpty && !reading.isEmpty {
                customPhraseManager.addCustomChinesePhrase(reading: reading, phrase: phrase)
                lastAddedCustomPhrase = phrase
                selectionRange = nil
                return buildCompositionAction()
            }
        }

        // 若在選字模式按 Enter，則確認當前選字並回到組字狀態
        if mode == .candidateSelecting {
            mode = .bilingual
            return buildCompositionAction()
        }

        guard !rawInputBuffer.isEmpty || !committedChineseSegments.isEmpty else { return nil }

        if rawInputBuffer.hasPrefix("~~"), let expanded = customPhraseManager.matchSnippet(trigger: rawInputBuffer) {
            let prefixChinese = committedChineseSegments.joined()
            reset()
            return EngineAction(type: .commitText(prefixChinese + expanded))
        }

        let reranked = lifecycleManager.rerankSentence(
            segments: &committedChineseSegments,
            ambiguousSlots: ambiguousSlots
        )

        let rawCombined: String
        if !committedChineseSegments.isEmpty {
            rawCombined = committedChineseSegments.joined() + rawInputBuffer
        } else {
            rawCombined = rawInputBuffer
        }

        let textToCommit = autoSpaceAfterEnglish ? ChineseEnglishAutoSpacer.format(rawCombined) : rawCombined
        habitLearner.recordCommittedText(textToCommit, isPureEnglishMode: mode == .pureEnglish)
        reset()
        return EngineAction(type: .commitText(textToCommit), aiReranked: reranked)
    }

    public func handleBackspace() -> EngineAction {
        if mode == .candidateSelecting {
            mode = .bilingual
        }
        selectionRange = nil

        if !rawInputBuffer.isEmpty {
            rawInputBuffer.removeLast()
            if !currentSyllable.isEmpty {
                currentSyllable.removeLast()
            }
        } else if !committedChineseSegments.isEmpty {
            let removeIdx = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : (committedChineseSegments.count - 1)
            committedChineseSegments.remove(at: removeIdx)
            if removeIdx < committedReadings.count {
                committedReadings.remove(at: removeIdx)
            }
            var updatedManual = Set<Int>()
            for mIdx in manuallySelectedIndices where mIdx != removeIdx {
                updatedManual.insert(mIdx > removeIdx ? mIdx - 1 : mIdx)
            }
            manuallySelectedIndices = updatedManual

            ambiguousSlots = ambiguousSlots.compactMap { slot in
                if slot.segmentIndex == removeIdx { return nil }
                if slot.segmentIndex > removeIdx {
                    return AmbiguousSlot(
                        segmentIndex: slot.segmentIndex - 1,
                        reading: slot.reading,
                        candidates: slot.candidates
                    )
                }
                return slot
            }
            cursorIndex = removeIdx
            if !committedChineseSegments.isEmpty {
                let targetIdx = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : 0
                rebuildCandidatesForSegment(at: targetIdx)
            } else {
                activeCandidates.removeAll()
                selectedCandidateIndex = 0
                selectingTargetIndex = nil
            }
        }

        if rawInputBuffer.isEmpty && committedChineseSegments.isEmpty {
            return EngineAction(type: .updateComposition, displayText: "")
        }

        return updateCurrentState()
    }

    public func handleInput(
        char: Character,
        isShiftPressed: Bool = false,
        isCtrlPressed: Bool = false
    ) -> EngineAction {
        // 1. 純英文模式
        if mode == .pureEnglish {
            return EngineAction(type: .passThrough)
        }

        // 1.2 選字模式 (支援空白鍵 Space 翻頁、1~9 與 asdfghjkl 快速選字)
        if mode == .candidateSelecting {
            if char == " " {
                if let pageAction = nextCandidatePage() {
                    return pageAction
                }
            }
            if let pageRelIdx = PunctuationAndSymbolTable.candidateIndex(
                for: char,
                enableHomeRow: useHomeRowSelectionKeys
            ), let selectedAction = selectCandidateInCurrentPage(pageRelIdx, exitSelectingMode: true) {
                return selectedAction
            }
            mode = .bilingual
        }

        // 1.3 反引號 ` 呼叫多頁中文標點與特殊符號表（對齊小麥注音 / 新注音）
        if char == "`" && !isShiftPressed && rawInputBuffer.isEmpty {
            activeCandidates = PunctuationAndSymbolTable.symbolPaletteCandidates
            selectedCandidateIndex = 0
            selectingTargetIndex = nil
            mode = .candidateSelecting
            return EngineAction(
                type: .showCandidates(activeCandidates),
                displayText: committedChineseSegments.joined(),
                chineseCandidates: activeCandidates
            )
        }

        // 1.4 傳統注音全形中文標點符號（Shift+, -> ， / Shift+. -> 。自動上屏 / [ ] -> 「 」 / ' -> 、）
        if rawInputBuffer.isEmpty,
           let punct = PunctuationAndSymbolTable.resolveChinesePunctuation(
               char: char,
               isShiftPressed: isShiftPressed,
               isCtrlPressed: isCtrlPressed,
               hasPrecedingChineseContext: !committedChineseSegments.isEmpty
           ) {
            insertSegmentAtCursor(text: punct.text, reading: "")
            if punct.shouldAutoCommitSentence && autoCommitOnEndingPunctuation {
                if let commitAction = handleEnter() {
                    return commitAction
                }
            }
            return buildCompositionAction()
        }

        // 1.5 自動成對括號 (例如打「自動補」)
        if autoPairBrackets, let closing = SmartMacroConverter.pairedClosingBracket(for: char) {
            insertSegmentAtCursor(text: String(char) + String(closing), reading: "")
            return buildCompositionAction()
        }

        // 1.8 「單獨的 i 當英文」偏好設定：i + 空白鍵送出英文 "i " 而非「喔」
        if singleIAsEnglish && committedChineseSegments.isEmpty && rawInputBuffer == "i" && char == " " {
            reset()
            return EngineAction(type: .commitText("i "))
        }

        // 2. 數值與日期智慧去歧義 (Smart Numeric Disambiguation + 數字轉大寫/羅馬數字候選)
        if smartNumericDisambiguation && committedChineseSegments.isEmpty && !isShiftPressed && !isCtrlPressed && isNumericPatternKey(char) {
            let nextBuffer = rawInputBuffer + String(char)
            if isPureNumberOrDatePattern(nextBuffer) {
                rawInputBuffer = nextBuffer
                if let bopomofoKey = BopomofoParser.bopomofoSymbol(for: char), bopomofoKey.type != .tone {
                    currentSyllable.append(bopomofoKey.symbol)
                }
                let numberMacros = SmartMacroConverter.convertNumberString(rawInputBuffer)
                return EngineAction(
                    type: .updateComposition,
                    displayText: rawInputBuffer,
                    englishPrediction: rawInputBuffer,
                    chineseCandidates: numberMacros
                )
            }
        }

        // 3. 聲調觸發檢測 (Tone Trigger: 3, 4, 6, 7 或 空白鍵)
        if !isShiftPressed && !isCtrlPressed && BopomofoParser.isToneKey(char) && !currentSyllable.isEmpty {
            if let toneSymbol = BopomofoParser.bopomofoSymbol(for: char)?.symbol {
                let normalizedBase = autoFixInvertedBopomofo
                    ? InvertedBopomofoSorter.normalizeSyllable(currentSyllable)
                    : currentSyllable
                let fullSyllable = normalizedBase + (char == " " ? "" : String(toneSymbol))

                let customCandidates = customPhraseManager.lookupChinesePhrases(reading: fullSyllable)
                let builtinCandidates = bopomofoParser.lookup(syllables: fullSyllable)
                var mergedCandidates = customCandidates + builtinCandidates.filter { !customCandidates.contains($0) }
                var resolvedSyllable = fullSyllable

                // 若打字太快漏打介母/韻母、簡拼、台灣國語模糊音或鄰近鍵誤觸，啟動自動補強
                if mergedCandidates.isEmpty && autoRecoverTyposAndOmissions {
                    let recovery = BopomofoTypoRecovery.lookupWithRecovery(
                        syllable: fullSyllable,
                        rawKeys: rawInputBuffer + String(char),
                        parser: bopomofoParser
                    )
                    if !recovery.candidates.isEmpty {
                        resolvedSyllable = recovery.recoveredSyllable
                        let customRecovered = customPhraseManager.lookupChinesePhrases(reading: resolvedSyllable)
                        mergedCandidates = customRecovered + recovery.candidates.filter { !customRecovered.contains($0) }
                    }
                }

                // 透過本機學習器過濾排除詞並依個人常用頻率重排候選字
                let insertIdx = min(max(0, cursorIndex), committedChineseSegments.count)
                let prevWord = insertIdx > 0 ? committedChineseSegments[insertIdx - 1] : nil
                let rankedCandidates = habitLearner.rankChineseCandidates(
                    mergedCandidates,
                    reading: resolvedSyllable,
                    previousWord: prevWord
                )

                if let firstCandidate = rankedCandidates.first {
                    insertSegmentAtCursor(text: firstCandidate, reading: resolvedSyllable)
                    let segIndex = cursorIndex - 1

                    if let confusionList = aiReranker.confusionCandidates(for: resolvedSyllable) {
                        ambiguousSlots.append(
                            AmbiguousSlot(
                                segmentIndex: segIndex,
                                reading: resolvedSyllable,
                                candidates: confusionList
                            )
                        )
                    }

                    let collocation = applyPhraseCollocation(endingAt: cursorIndex)
                    let didSentenceRerank = lifecycleManager.rerankSentence(
                        segments: &committedChineseSegments,
                        ambiguousSlots: ambiguousSlots
                    )
                    let didRerank = collocation.didMatch || didSentenceRerank

                    rawInputBuffer = ""
                    currentSyllable = ""
                    lastResolvedReading = resolvedSyllable

                    let combined = committedChineseSegments.joined()

                    // 檢查是否觸發日期或單位智慧擴充（例如打出「今天」、「公里」）與模糊音補充候選
                    var finalCandidates = rankedCandidates
                    if let overrideChar = collocation.lastCharOverride {
                        finalCandidates.removeAll { $0 == overrideChar }
                        finalCandidates.insert(overrideChar, at: 0)
                    }
                    for altPhrase in collocation.alternativePhrases {
                        if !finalCandidates.contains(altPhrase) {
                            finalCandidates.insert(altPhrase, at: min(1, finalCandidates.count))
                        }
                    }
                    if autoRecoverTyposAndOmissions {
                        for fuzzySyllable in BopomofoTypoRecovery.expandFuzzySyllables(resolvedSyllable) {
                            for fuzzyChar in bopomofoParser.lookup(syllables: fuzzySyllable).prefix(2) {
                                if !finalCandidates.contains(fuzzyChar) {
                                    finalCandidates.append(fuzzyChar)
                                }
                            }
                        }
                    }
                    let suffix2 = String(combined.suffix(2))
                    let macroExtras = SmartMacroConverter.expandMacroCandidates(forText: suffix2)
                    if !macroExtras.isEmpty {
                        finalCandidates.append(contentsOf: macroExtras)
                    }

                    activeCandidates = finalCandidates
                    selectedCandidateIndex = 0
                    selectingTargetIndex = segIndex

                    // 預測下一個中文聯想字或常用句後半段（供 Tab 鍵一鍵補上）
                    let habitualNext = habitLearner.predictHabitualSentenceContinuation(forPrefix: combined).first
                    let continuationNext = habitualNext ?? habitLearner.predictNextChineseContinuation(forSegments: committedChineseSegments)

                    return EngineAction(
                        type: .updateComposition,
                        displayText: combined,
                        englishPrediction: continuationNext,
                        chineseCandidates: finalCandidates,
                        aiReranked: didRerank
                    )
                }
            }
        }

        // 4. 空白鍵且注音為空 -> 送出目前已定稿文字加空格並記錄本機學習
        if char == " " {
            if !committedChineseSegments.isEmpty {
                let rawText = committedChineseSegments.joined()
                habitLearner.recordCommittedText(rawText, isPureEnglishMode: false)
                let text = rawText + " "
                reset()
                return EngineAction(type: .commitText(text))
            } else if !rawInputBuffer.isEmpty {
                let text = rawInputBuffer + " "
                habitLearner.recordCommittedText(rawInputBuffer, isPureEnglishMode: false)
                reset()
                return EngineAction(type: .commitText(text))
            }
            return EngineAction(type: .passThrough)
        }

        // 5. 一般英文字母或標點輸入
        rawInputBuffer.append(char)

        if !isShiftPressed && !isCtrlPressed, let bopomofoKey = BopomofoParser.bopomofoSymbol(for: char) {
            if bopomofoKey.type == .initial && !currentSyllable.isEmpty {
                let hasInitialAlready = currentSyllable.contains { InvertedBopomofoSorter.symbolRank($0) == 0 }
                let hasMedialOrFinal = currentSyllable.contains {
                    let rank = InvertedBopomofoSorter.symbolRank($0)
                    return rank == 1 || rank == 2
                }
                if autoFixInvertedBopomofo && !hasInitialAlready {
                    currentSyllable.append(bopomofoKey.symbol)
                } else {
                    // 一聲漏按空白鍵連打自動斷詞（例如連打「今天」rupwu0 忘了在 rup 後按空白鍵）
                    if autoRecoverTyposAndOmissions && hasInitialAlready && hasMedialOrFinal &&
                       !rawInputBuffer.hasPrefix("~~") &&
                       englishTrie.predict(prefix: rawInputBuffer, maxCount: 1).isEmpty {
                        let normalizedFirstTone = autoFixInvertedBopomofo
                            ? InvertedBopomofoSorter.normalizeSyllable(currentSyllable)
                            : currentSyllable
                        let firstToneLookup = BopomofoTypoRecovery.lookupWithRecovery(
                            syllable: normalizedFirstTone,
                            parser: bopomofoParser
                        )
                        if !firstToneLookup.candidates.isEmpty {
                            let insertIdx = min(max(0, cursorIndex), committedChineseSegments.count)
                            let prevWord = insertIdx > 0 ? committedChineseSegments[insertIdx - 1] : nil
                            let ranked = habitLearner.rankChineseCandidates(
                                firstToneLookup.candidates,
                                reading: firstToneLookup.recoveredSyllable,
                                previousWord: prevWord
                            )
                            if let firstChar = ranked.first {
                                insertSegmentAtCursor(text: firstChar, reading: firstToneLookup.recoveredSyllable)
                                let segIndex = cursorIndex - 1
                                if let confusionList = aiReranker.confusionCandidates(for: firstToneLookup.recoveredSyllable) {
                                    ambiguousSlots.append(
                                        AmbiguousSlot(
                                            segmentIndex: segIndex,
                                            reading: firstToneLookup.recoveredSyllable,
                                            candidates: confusionList
                                        )
                                    )
                                }
                                _ = applyPhraseCollocation(endingAt: cursorIndex)
                                rawInputBuffer = String(char)
                            }
                        }
                    }
                    currentSyllable = String(bopomofoKey.symbol)
                }
            } else {
                currentSyllable.append(bopomofoKey.symbol)
            }
        }

        return updateCurrentState()
    }

    private func updateCurrentState() -> EngineAction {
        let predictions = englishTrie.predict(prefix: rawInputBuffer, maxCount: 5)
            .filter { !habitLearner.excludedWords.contains($0.word) }
        let topPrediction = predictions.first?.word

        var chinesePreview = committedChineseSegments.joined()
        if !currentSyllable.isEmpty {
            chinesePreview += "[\(currentSyllable)]"
        }

        let display = chinesePreview.isEmpty ? rawInputBuffer : (chinesePreview + " (" + rawInputBuffer + ")")

        return EngineAction(
            type: .updateComposition,
            displayText: display,
            englishPrediction: topPrediction,
            chineseCandidates: activeCandidates
        )
    }

    private func isNumericPatternKey(_ char: Character) -> Bool {
        return char.isNumber || char == "/" || char == "-" || char == "."
    }

    private func isPureNumberOrDatePattern(_ str: String) -> Bool {
        let pattern = "^[0-9]+([/\\.-][0-9]*)?$"
        return str.range(of: pattern, options: .regularExpression) != nil
    }
}
