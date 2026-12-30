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
    /// The omitted-first-tone split was skipped because the keys so far are an English prefix.
    private var firstToneSplitDeferred = false
    private var isReplayingDeferredSplit = false
    /// Keys are being re-typed by the engine itself; they continue the current run instead of starting one.
    private var isReplayingRun = false
    /// Re-typing a number-looking run as Chinese: the numeric branch must not claim its digit keys again.
    private var isReplayingAsChinese = false
    /// Keys of the current run (since the last tone key or commit) that an omitted-first-tone split already
    /// turned into `committedChineseSegments[runSegmentStart...]`; the whole run is `splitOffKeys + rawInputBuffer`.
    private var splitOffKeys = ""
    /// Keys the user pressed for the last run (not replays), and the readings right after the last key:
    /// ↓ offers the run's keys as English while nothing has been edited since (ui read as 唷 → ui).
    private var lastRunKeys = ""
    private var readingsAfterLastKey: [String] = []
    private var inputDepth = 0
    /// The English word ↓ added to the candidates, and the first segment it replaces.
    private var englishAlternative: (word: String, start: Int)?
    private var runSegmentStart = 0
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
    private var isSymbolPaletteActive: Bool = false
    private var symbolCategoryIndex = 0
    /// Name of the symbol category being shown, nil when the list holds something else.
    public var symbolCategoryName: String? {
        mode == .candidateSelecting && isSymbolPaletteActive ? PunctuationAndSymbolTable.symbolCategories[symbolCategoryIndex].name : nil
    }
    /// 最近一次透過 Shift + ← / → + Enter 現場圈詞加入的自訂詞彙
    public private(set) var lastAddedCustomPhrase: String? = nil

    public let englishTrie: EnglishTrie
    public let bopomofoParser: BopomofoParser
    public let aiReranker: ANEHomophoneReranker
    public let lifecycleManager: ANERerankerLifecycleManager
    public let customPhraseManager: CustomPhraseManager
    public let habitLearner: LocalHabitLearner
    /// Word-pair statistics for composition; the bundled file by default, replaceable in tests.
    public var bigramStore: LexiconStore? = LexiconStore.bigrams

    // 配置開關
    public var autoSpaceAfterEnglish: Bool = true
    public var smartNumericDisambiguation: Bool = true
    public var autoFixInvertedBopomofo: Bool = true
    public var autoRecoverTyposAndOmissions: Bool = true
    public var singleIAsEnglish: Bool = false
    public var autoPairBrackets: Bool = false
    public var useHomeRowSelectionKeys: Bool = false
    public var halfWidthPunctuation: Bool = false
    /// -> makes →, ... makes …… (`PunctuationAndSymbolTable.typedSymbols`).
    public var symbolShortcuts: Bool = true
    /// Space with no bopomofo pending opens the candidates like ↓ (macOS Zhuyin) instead of sending the text.
    public var spaceOpensCandidates: Bool = false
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
        habitLearner.applyEnglishUsage(to: englishTrie)
    }

    public func togglePureEnglishMode() {
        if mode == .pureEnglish {
            mode = .bilingual
        } else {
            mode = .pureEnglish
        }
    }

    /// Starts an app in a given mode. Does nothing while something is being composed.
    public func setPureEnglishMode(_ on: Bool) {
        guard rawInputBuffer.isEmpty, committedChineseSegments.isEmpty, on != (mode == .pureEnglish) else { return }
        togglePureEnglishMode()
    }

    public func reset() {
        spaceEndedNumberIndex = nil
        digitRunWords.removeAll()
        if mode == .candidateSelecting {
            mode = .bilingual
        }
        rawInputBuffer = ""
        currentSyllable = ""
        firstToneSplitDeferred = false
        splitOffKeys = ""
        runSegmentStart = 0
        committedChineseSegments.removeAll()
        committedReadings.removeAll()
        manuallySelectedIndices.removeAll()
        ambiguousSlots.removeAll()
        activeCandidates.removeAll()
        englishAlternative = nil
        selectedCandidateIndex = 0
        cursorIndex = 0
        selectionRange = nil
        selectingTargetIndex = nil
        isSymbolPaletteActive = false
        precedingChinese = ""  // handleInput sets it again after a space commit
    }

    // MARK: - Cursor & Candidate Selection Mechanics (融合小麥注音 / 新注音 / macOS 內建注音)

    /// 根據指定字元索引重新組裝同音候選詞（包含多字詞與單字同音字）
    private func rebuildCandidatesForSegment(at targetIdx: Int) {
        guard targetIdx >= 0 && targetIdx < committedChineseSegments.count else { return }
        selectingTargetIndex = targetIdx
        englishAlternative = nil

        guard targetIdx < committedReadings.count, !committedReadings[targetIdx].isEmpty else {
            let text = committedChineseSegments[targetIdx]
            activeCandidates = PunctuationAndSymbolTable.variants(of: text) ?? [text]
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

        if !rankedSingles.contains(currentChar) && !candidates.contains(currentChar) {
            candidates.append(currentChar)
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
        // Highlight what the composition shows now: the longest listed word ending here, else the character.
        let shownWord = [4, 3, 2].lazy
            .filter { targetIdx + 1 >= $0 }
            .map { self.committedChineseSegments[(targetIdx + 1 - $0)...targetIdx].joined() }
            .first { candidates.contains($0) }
        selectedCandidateIndex = candidates.firstIndex(of: shownWord ?? currentChar) ?? 0
        if let alternative = englishRunAlternative(endingAt: targetIdx) {
            let shown = activeCandidates[selectedCandidateIndex]
            activeCandidates.removeAll { $0 == alternative.word }
            selectedCandidateIndex = activeCandidates.firstIndex(of: shown) ?? 0
            activeCandidates.insert(alternative.word, at: min(selectedCandidateIndex + 1, activeCandidates.count))
            englishAlternative = alternative
        }
    }

    /// The last run's keys as an English word when they were read as Chinese and nothing changed since:
    /// letters only (a trailing space ended the syllable), at least two, ending at `targetIdx`.
    private func englishRunAlternative(endingAt targetIdx: Int) -> (word: String, start: Int)? {
        let start = runSegmentStart
        let keys = lastRunKeys.hasSuffix(" ") ? String(lastRunKeys.dropLast()) : lastRunKeys
        guard rawInputBuffer.isEmpty, keys.count >= 2, keys.allSatisfy({ $0.isASCII && $0.isLetter }),
              committedReadings == readingsAfterLastKey, cursorIndex == committedChineseSegments.count,
              targetIdx == committedChineseSegments.count - 1, start <= targetIdx,
              committedReadings.count == committedChineseSegments.count,
              !committedReadings[start...].contains(where: \.isEmpty),
              // only words, so ordinary syllables (su = ㄋㄧ) keep their candidate numbers
              englishTrie.searchExact(word: keys.lowercased()) || EnglishCasing.acronyms.contains(keys.lowercased())
                || habitLearner.englishOverChinese[keys.lowercased()] != nil
        else { return nil }
        let isAcronym = keys == keys.lowercased() && EnglishCasing.acronyms.contains(keys)
        return (isAcronym ? keys.uppercased() : EnglishCasing.apply(keys), start)
    }

    /// 傳統輸入法 ← 左方向鍵：
    /// - 若選字窗已開啟 (.candidateSelecting)：切換至上一個候選字
    /// - 若在組字模式 (.bilingual)：將組字區游標往左移一格（若按住 Shift 則向左擴展圈詞範圍）
    public func handleLeftArrow(isShiftPressed: Bool = false) -> EngineAction? {
        if mode == .candidateSelecting {
            return moveCandidateSelection(delta: -1)
        }
        // Unfinished keys: swallow ← so the app's caret does not move under an open composition.
        if !rawInputBuffer.isEmpty { return updateCurrentState() }
        guard !committedChineseSegments.isEmpty else { precedingChinese = ""; return nil }  // app caret moves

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
        // At the end of unfinished keys → accepts the English suggestion like Tab; without one it is
        // swallowed so the app's caret does not move under an open composition.
        if !rawInputBuffer.isEmpty && !isShiftPressed {
            let hasSuggestion = englishTrie.predict(prefix: rawInputBuffer, maxCount: 5)
                .contains { !habitLearner.excludedWords.contains($0.word) }
            return hasSuggestion ? handleTab() : updateCurrentState()
        }
        guard rawInputBuffer.isEmpty && !committedChineseSegments.isEmpty else { precedingChinese = ""; return nil }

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
        // Unfinished keys are never handed to the app (it would drop them): a whole toneless syllable (ui = ㄧㄛ)
        // is settled as space would and its candidates open; anything else (8ㄊ, an English word) stays as typed.
        if !rawInputBuffer.isEmpty {
            guard isLoneTonelessSyllable() || loneFinalDigitJoiningSyllable(toneSymbol: "") != nil else { return updateCurrentState() }
            _ = handleInput(char: " ")
            guard rawInputBuffer.isEmpty, !committedChineseSegments.isEmpty else { return updateCurrentState() }
        }
        guard !committedChineseSegments.isEmpty else { return nil }
        let targetIdx = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : 0
        rebuildCandidatesForSegment(at: targetIdx)
        guard !activeCandidates.isEmpty else { return nil }
        mode = .candidateSelecting
        return buildCompositionAction()
    }

    /// The lone 8/9/0 just before the unfinished keys, when it is their syllable's final typed first (8w = ㄊㄚ).
    private func loneFinalDigitJoiningSyllable(toneSymbol: String) -> String? {
        guard autoFixInvertedBopomofo, !isReplayingAsChinese, !currentSyllable.isEmpty,
              cursorIndex == committedChineseSegments.count, let last = committedChineseSegments.indices.last,
              committedReadings.count == committedChineseSegments.count, committedReadings[last].isEmpty,
              case let digit = committedChineseSegments[last], digit.count == 1, "890".contains(digit),
              let final = BopomofoParser.bopomofoSymbol(for: Character(digit))?.symbol else { return nil }
        let reading = InvertedBopomofoSorter.normalizeSyllable(String(final) + currentSyllable) + toneSymbol
        return bopomofoParser.lookup(syllables: reading).contains { !Self.isBopomofoText($0) } ? digit : nil
    }

    /// The unfinished keys are exactly one toneless syllable and not an English word: space would make it Chinese.
    private func isLoneTonelessSyllable() -> Bool {
        let keys = rawInputBuffer
        guard !keys.isEmpty, splitOffKeys.isEmpty, currentSyllable.count == keys.count,
              keys.allSatisfy({ BopomofoParser.bopomofoSymbol(for: $0).map { $0.type != .tone } ?? false }),
              !englishTrie.searchExact(word: keys.lowercased()) else { return false }
        let syllable = autoFixInvertedBopomofo ? InvertedBopomofoSorter.normalizeSyllable(currentSyllable) : currentSyllable
        return bopomofoParser.lookup(syllables: syllable).contains { !Self.isBopomofoText($0) }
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
        selectedCandidateIndex = nextPage * Self.candidatePageSize
        return buildCompositionAction()
    }

    /// 在選字模式中按 PageUp 翻至上一頁
    public func previousCandidatePage() -> EngineAction? {
        guard !activeCandidates.isEmpty else { return nil }
        mode = .candidateSelecting
        let totalPages = max(1, totalCandidatePages)
        let prevPage = (candidatePageIndex - 1 + totalPages) % totalPages
        selectedCandidateIndex = prevPage * Self.candidatePageSize
        return buildCompositionAction()
    }

    /// 使用方向鍵即時切換同音候選字（支援跨頁自動翻頁）
    public func moveCandidateSelection(delta: Int) -> EngineAction? {
        let count = activeCandidates.count
        guard rawInputBuffer.isEmpty && count > 0 else {
            return nil
        }
        if !isSymbolPaletteActive && selectingTargetIndex == nil && !committedChineseSegments.isEmpty {
            selectingTargetIndex = cursorIndex > 0 ? min(cursorIndex - 1, committedChineseSegments.count - 1) : 0
        }
        mode = .candidateSelecting
        selectedCandidateIndex = (selectedCandidateIndex + delta + count) % count
        return buildCompositionAction()
    }

    /// 透過全域 0-based 索引選取候選字
    public func selectCandidateByIndex(_ index: Int, exitSelectingMode: Bool = true) -> EngineAction? {
        guard index >= 0 && index < activeCandidates.count else { return nil }
        let chosen = activeCandidates[index]
        selectedCandidateIndex = index

        if let alternative = englishAlternative, chosen == alternative.word,
           alternative.start < committedChineseSegments.count, committedReadings.count == committedChineseSegments.count {
            // The run was English: replace its Chinese with the word, and remember the keys for next time.
            habitLearner.recordEnglishOverChinese(keys: alternative.word.lowercased())
            committedChineseSegments.removeSubrange(alternative.start...)
            committedReadings.removeSubrange(alternative.start...)
            manuallySelectedIndices = manuallySelectedIndices.filter { $0 < alternative.start }
            ambiguousSlots.removeAll { $0.segmentIndex >= alternative.start }
            cursorIndex = alternative.start
            insertSegmentAtCursor(text: alternative.word, reading: "", markManual: true)
            englishAlternative = nil
            selectingTargetIndex = nil
            readingsAfterLastKey = []
        } else if let targetIdx = selectingTargetIndex, targetIdx >= 0 && targetIdx < committedChineseSegments.count {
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
            isSymbolPaletteActive = false
        }
        return buildCompositionAction()
    }

    /// A mouse click on a candidate. nil unless the list is open and still shows `text` there: the click may have
    /// been aimed at a list that has just changed.
    public func selectClickedCandidate(at index: Int, showing text: String) -> EngineAction? {
        guard mode == .candidateSelecting, activeCandidates.indices.contains(index), activeCandidates[index] == text else { return nil }
        return selectCandidateByIndex(index)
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
            // shortcut: context memory covers single characters only; phrase picks rely on the reading preference.
            if candidate.count == 1, let prevWord { habitLearner.recordContextPick(previous: prevWord, reading: reading, candidate: candidate) }
        }
        if !committedChineseSegments.isEmpty && idx >= 0 && idx < committedChineseSegments.count {
            // Only a phrase replaces the characters before it; a symbol (→ back to ->) has no reading and is one segment.
            if !reading.isEmpty && candidate.count > 1 && (idx + 1) >= candidate.count {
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
        // A hand-picked character is final: context rules must not flip it later (相 → 向).
        ambiguousSlots.removeAll { manuallySelectedIndices.contains($0.segmentIndex) }
    }

    /// 三段式階層 Esc 處理（對齊小麥注音與新注音行為）：
    /// 1. 若在選字模式 (.candidateSelecting)：只關閉選字窗回到 .bilingual，保留已打好的整句中文字
    /// 2. 若正在拼打未完成的注音符號 (rawInputBuffer 非空) 且已有中文字：只清除未完成的注音符號，保留已打好的中文字
    /// 3. 否則清空整個組字緩衝區
    public func handleEscape() -> EngineAction? {
        if mode == .candidateSelecting {
            mode = .bilingual
            isSymbolPaletteActive = false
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
        // ㄉㄧˋ right before a number is the ordinal 第 (第 3 個), never 地/弟.
        if reading.isEmpty, text.first?.isNumber == true, insertIdx > 0, insertIdx <= committedReadings.count,
           committedReadings[insertIdx - 1] == "ㄉㄧˋ", !manuallySelectedIndices.contains(insertIdx - 1) {
            committedChineseSegments[insertIdx - 1] = "第"
            manuallySelectedIndices.insert(insertIdx - 1)  // or recomposing the run would turn it back into 地
        }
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
        var total = endCount ?? committedReadings.count
        if mergeEarlyToneFinal(endingAt: total) { total -= 1 }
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
            if index - runStart >= 1, recompose(range: runStart..<index) { changed = true }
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

    /// Tone key pressed before the final when typing fast (現 typed ㄒㄧ ˋ ㄢ comes out 系安): once the syllable
    /// after them arrives, the toneless initial-less syllable is merged back when that reads far better in
    /// context (現在 over 系安在), but not when both stand (去安排 stays, not 勸排).
    private func mergeEarlyToneFinal(endingAt end: Int) -> Bool {
        let i = end - 3
        guard autoRecoverTyposAndOmissions, i >= 0, end <= committedReadings.count,
              committedReadings.count == committedChineseSegments.count,
              !(i...(i + 2)).contains(where: manuallySelectedIndices.contains), !committedReadings[i + 2].isEmpty
        else { return false }
        let first = committedReadings[i], second = committedReadings[i + 1]
        let toneMarks = "ˊˇˋ˙"
        guard let tone = first.last, toneMarks.contains(tone),
              let head = second.first, let tail = second.last, !toneMarks.contains(tail),
              let rank = InvertedBopomofoSorter.symbolRank(head), rank > 0 else { return false }
        let merged = String(first.dropLast()) + second + String(tone)
        guard let word = compositionCandidates([merged]).first?.word else { return false }

        var lo = i
        while lo > max(0, i - 3), !committedReadings[lo - 1].isEmpty, !manuallySelectedIndices.contains(lo - 1) { lo -= 1 }
        let window = Array(committedReadings[lo..<end])
        var mergedWindow = window
        mergedWindow.replaceSubrange((i - lo)...(i - lo + 1), with: [merged])
        // 1.0 in log10: the merged reading must be ~10x likelier, since the keys did spell the split version.
        guard compositionScore(mergedWindow) > compositionScore(window) + 1.0 else { return false }

        committedReadings.replaceSubrange(i...(i + 1), with: [merged])
        committedChineseSegments.replaceSubrange(i...(i + 1), with: [word])
        manuallySelectedIndices = Set(manuallySelectedIndices.map { $0 > i ? $0 - 1 : $0 })
        ambiguousSlots = ambiguousSlots.compactMap { slot in
            if slot.segmentIndex == i || slot.segmentIndex == i + 1 { return nil }
            guard slot.segmentIndex > i else { return slot }
            return AmbiguousSlot(segmentIndex: slot.segmentIndex - 1, reading: slot.reading, candidates: slot.candidates)
        }
        if cursorIndex > i { cursorIndex -= 1 }
        if let target = selectingTargetIndex, target > i { selectingTargetIndex = target - 1 }
        if runSegmentStart > i { runSegmentStart -= 1 }
        return true
    }

    /// Total log10 score of the best whole-sentence composition of `readings`.
    private func compositionScore(_ readings: [String]) -> Double {
        var offset = 0
        return SentenceComposer.compose(readings: readings) { compositionCandidates($0.components(separatedBy: " ")) }
            .reduce(0) { sum, segment in
                defer { offset += segment.readingCount }
                let key = Array(readings[offset..<(offset + segment.readingCount)])
                return sum + (compositionCandidates(key).first?.score ?? SentenceComposer.unknownScore)
            }
    }

    /// Re-picks the characters in `range` with SentenceComposer; returns whether anything changed.
    private func recompose(range: Range<Int>) -> Bool {
        let readings = Array(committedReadings[range])
        var bigram: ((String, String, String) -> Double?)?
        if let store = bigramStore {
            var followers: [String: [String: Double]] = [:]  // per-call memo: each previous word is looked up once
            let learned = habitLearner.chinesePreferenceCounts
            bigram = { previous, word, spanReadings in
                // Readings the user has picked words for keep those picks ahead: corpus context never outvotes them.
                guard learned[spanReadings]?.isEmpty ?? true else { return nil }
                if followers[previous] == nil {
                    followers[previous] = Dictionary(store.lookup(previous).map { ($0.word, $0.score) },
                                                     uniquingKeysWith: { first, _ in first })
                }
                return followers[previous]?[word]
            }
        }
        let segments = SentenceComposer.compose(readings: readings, bigram: bigram) { key in
            compositionCandidates(key.components(separatedBy: " "))
        }
        var keys: [String] = []
        var offset = 0
        for segment in segments {
            keys.append(readings[offset..<min(offset + segment.readingCount, readings.count)].joined())
            offset += segment.readingCount
        }
        let composed = segments.map(\.word)
        let words = aiReranker.isEnabled ? HomophoneRefiner.refineWords(composed, keys: keys) : composed  // 權利/權力 …
        var changed = false
        var position = range.lowerBound
        for (segment, word) in zip(segments, words) {
            let chars = Array(word).map(String.init)
            // Unknown syllables come back as their reading; keep whatever the user already has there.
            if chars.count == segment.readingCount {
                for (offset, char) in chars.enumerated() where committedChineseSegments[position + offset] != char {
                    committedChineseSegments[position + offset] = char
                    changed = true
                }
            }
            position += segment.readingCount
        }
        // A lone character right after a number is its unit or measure word (2000 元, not 員; 40 頁, not 業),
        // unless the user has picked words for that reading before.
        if let first = segments.first, first.readingCount == 1, range.lowerBound > 0,
           let number = committedChineseSegments[range.lowerBound - 1].last, number.isASCII, number.isNumber,
           habitLearner.chinesePreferenceCounts[readings[0]]?.isEmpty ?? true,
           !Self.unitsAfterNumber.contains(committedChineseSegments[range.lowerBound]),
           let unit = compositionCandidates([readings[0]]).first(where: { Self.unitsAfterNumber.contains($0.word) })?.word {
            committedChineseSegments[range.lowerBound] = unit
            changed = true
        }
        // Pick 的/得/地, 在/再 … from context; the composer only knows word frequencies.
        let current = Array(committedChineseSegments[range])
        if aiReranker.isEnabled, current.allSatisfy({ $0.count == 1 }) {
            let refined = HomophoneRefiner.refine(chars: current, readings: readings,
                                                  leading: chineseContext(before: range.lowerBound),
                                                  trailing: chineseContext(after: range.upperBound))
            for (offset, char) in refined.enumerated() where current[offset] != char {
                committedChineseSegments[range.lowerBound + offset] = char
                changed = true
            }
        }
        // What the user picked before in the same spot (same previous character, same reading) wins last.
        for position in range where position > 0 {
            guard let pick = habitLearner.contextPick(previous: committedChineseSegments[position - 1],
                                                      reading: committedReadings[position]),
                  pick.count == 1, committedChineseSegments[position] != pick else { continue }
            committedChineseSegments[position] = pick
            ambiguousSlots.removeAll { $0.segmentIndex == position }  // as for a manual pick: no reranking it back
            changed = true
        }
        return changed
    }

    /// 5, 10, 20, 28 + space spell 之, 般, 單, 搭 and stay Chinese alone; a unit right after shows they were
    /// numbers (跑了 5 公里, 溫度是 28 度), unless the pair is a word itself (單元, 八度) or a Chinese numeral comes
    /// before (十八公斤). Only at commit: mid-typing characters still change (安歲 becomes 安隧道).
    private func restoreNumbersBeforeUnits() {
        let total = committedChineseSegments.count
        guard committedReadings.count == total else { return }
        for run in digitRunWords.reversed() {  // last first: a later run's `before` covers the earlier ones
            guard let end = digitRunWordEnd(run), end < total else { continue }
            if Self.englishUnits.contains(committedChineseSegments[end]) {
                restoreDigitRunWord(run, trailing: " ")
            } else if startsWithUnit(at: end) {
                // ㄩㄢˊ after a word composes to 員; after a number it is 元.
                if committedChineseSegments[end] == "員" { committedChineseSegments[end] = "元" }
                restoreDigitRunWord(run)
            }
        }
        for i in 0..<max(0, total - 1) where !manuallySelectedIndices.contains(i) {
            guard let digits = Self.digitsSpelled(by: committedReadings[i]),
                  !(i > 0 && committedChineseSegments[i - 1].last.map { "零一二三四五六七八九十百千萬億兩幾".contains($0) } == true)
            else { continue }
            let following = committedChineseSegments[(i + 1)..<min(i + 3, total)].joined()
            guard let unit = Self.unitsMarkingNumber.first(where: { following.hasPrefix($0) }),
                  i + unit.count < total,
                  !committedReadings[(i + 1)...(i + unit.count)].contains(where: \.isEmpty),
                  !compositionCandidates(Array(committedReadings[i...(i + unit.count)]))
                      .contains(where: { $0.word == committedChineseSegments[i] + unit }) else { continue }
            setNumberSegment(at: i, to: digits)
        }
    }

    /// 剩 10 GB: the 般 that 10 + space spelled right before an English unit was the number.
    private func restoreNumber(beforeEnglishUnit word: String) {
        // 檔案有 25 + space + MB: the number kept no space of its own, so give back the one typed.
        if let i = spaceEndedNumberIndex, i == committedChineseSegments.count - 1, cursorIndex == i + 1,
           word.first?.isLetter == true, word.allSatisfy(\.isASCII), committedReadings.indices.contains(i),
           committedReadings[i].isEmpty, committedChineseSegments[i].allSatisfy({ $0.isASCII && !$0.isLetter && $0 != " " }) {
            committedChineseSegments[i] += " "
            spaceEndedNumberIndex = nil
            return
        }
        if Self.englishUnits.contains(word), let run = digitRunWords.last, digitRunWordEnd(run) == committedChineseSegments.count {
            restoreDigitRunWord(run, trailing: " ")  // the space was typed
            return
        }
        guard Self.englishUnits.contains(word), cursorIndex == committedChineseSegments.count,
              let last = committedReadings.indices.last, last == committedChineseSegments.count - 1,
              !manuallySelectedIndices.contains(last), !isCommonWord(at: (last - 1)..<(last + 1)),  // 大安 + MB is no 大 0 MB
              let digits = Self.digitsSpelled(by: committedReadings[last]) else { return }
        setNumberSegment(at: last, to: digits + " ")  // the space was typed
    }

    /// The segment after a digit-run word; nil once anything up to there was edited, or the word picked by hand.
    private func digitRunWordEnd(_ run: DigitRunWord) -> Int? {
        let start = run.before.count, end = run.readings.count
        guard end <= committedReadings.count, committedReadings.count == committedChineseSegments.count,
              Array(committedReadings[..<end]) == run.readings,
              !manuallySelectedIndices.contains(where: { (start..<end).contains($0) }) else { return nil }
        return end
    }

    /// A unit follows a digit-run word at `i`, and is no part of a word with its neighbours (員工, 度假, 之人).
    private func startsWithUnit(at i: Int) -> Bool {
        let following = committedChineseSegments[i...].joined()
        guard let unit = (Self.unitsMarkingNumber + Self.unitsAfterDigitRunWord).first(where: { following.hasPrefix($0) }),
              unit != "員" || !manuallySelectedIndices.contains(i),
              unit != "人" || committedChineseSegments[i - 1] != "之" else { return false }  // 有志之人
        return !isCommonWord(at: (i - 1)..<(i + unit.count)) && !isCommonWord(at: i..<(i + unit.count + 1))
    }

    private func isCommonWord(at range: Range<Int>) -> Bool {
        guard range.lowerBound >= 0, range.upperBound <= committedReadings.count,
              !committedReadings[range].contains(where: \.isEmpty) else { return false }
        let word = committedChineseSegments[range].joined()
        return compositionCandidates(Array(committedReadings[range])).contains { $0.word == word && $0.score > Self.digitRunWordScore }
    }

    /// Only while committing: the run's other segments stay, empty, so no index moves.
    private func restoreDigitRunWord(_ run: DigitRunWord, trailing: String = "") {
        for (i, text) in run.before.enumerated() where !manuallySelectedIndices.contains(i) { committedChineseSegments[i] = text }
        for i in run.before.count..<run.readings.count {
            setNumberSegment(at: i, to: i == run.before.count ? run.digits + trailing : "")
        }
    }

    private func setNumberSegment(at i: Int, to digits: String) {
        committedChineseSegments[i] = digits
        committedReadings[i] = ""
        manuallySelectedIndices.insert(i)
        ambiguousSlots.removeAll { $0.segmentIndex == i }
    }

    /// The digits a first-tone reading was typed with, when every key was a digit (ㄉㄚ = 28); else nil.
    static func digitsSpelled(by reading: String) -> String? {
        guard !reading.isEmpty, !reading.contains(where: { "ˊˇˋ˙ ".contains($0) }) else { return nil }
        let digits = reading.compactMap { digitForSymbol[$0] }
        return digits.count == reading.count ? String(digits) : nil
    }

    private static let digitForSymbol: [Character: Character] = Dictionary(uniqueKeysWithValues:
        "012589".compactMap { digit in BopomofoParser.bopomofoSymbol(for: digit).map { ($0.symbol, digit) } })
    static let unitsMarkingNumber = ["公里", "公斤", "公分", "公尺", "分鐘", "小時", "度", "趴", "歲", "倍", "折", "塊", "元"]
    private static let unitsAfterDigitRunWord = ["員", "人", "個", "萬", "張", "年", "次", "名", "隻"]
    static let englishUnits: Set<String> = ["KB", "MB", "GB", "TB", "Mbps", "Gbps", "GHz", "MHz", "Hz",
                                            "cm", "mm", "km", "kg", "ms", "fps", "mAh"]

    static let unitsAfterNumber: Set<String> = Set(
        "元塊角頁題吋度張個次年月日號點分秒歲人台臺支本件條樓名位天週章集層碼倍折趴字行份篇首部間隻輛杯碗瓶包盒雙對套項種場班級期區站克斤磅尺米升".map(String.init))

    /// Chinese characters before segment `index` (English segments skipped, then the earlier commit's), up to 8.
    private func chineseContext(before index: Int) -> String {
        let text = precedingChinese + committedChineseSegments[..<index].joined()
        return String(text.unicodeScalars.filter { $0.properties.isIdeographic }.map(Character.init).suffix(8))
    }

    /// Chinese characters from segment `index` on, English segments skipped, up to 8.
    private func chineseContext(after index: Int) -> String {
        let text = committedChineseSegments[min(index, committedChineseSegments.count)...].joined()
        return String(text.unicodeScalars.filter { $0.properties.isIdeographic }.map(Character.init).prefix(8))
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

        // Complete the whole letter run (claude), not just the keys after its split-off Chinese (蒿咪 + de).
        if !splitOffKeys.isEmpty { _ = englishRunToCommit() }

        // 情境 C：接受英文第一順位預測補完（過濾排除詞庫，並進行本機詞頻自適應加權學習）
        let predictions = englishTrie.predict(prefix: rawInputBuffer, maxCount: 5)
            .filter { !habitLearner.excludedWords.contains($0.word) }
        if let topWord = predictions.first?.word {
            habitLearner.recordEnglishUsage(word: topWord, into: englishTrie)
            return commitBufferAsEnglish(topWord)
        }

        return commitBufferAsEnglish(rawInputBuffer)
    }

    /// Enter that committed only ASCII (an English word, a command, a number) also goes to the app, as if typed
    /// without an input method: `claude` + Enter runs in a terminal. Text with Chinese keeps Enter as commit-only.
    public static func enterAlsoSubmits(committed text: String) -> Bool {
        return !text.isEmpty && text.allSatisfy(\.isASCII)
    }

    /// Enter would expand a snippet. That Enter must not also reach the app: in a terminal it would run the text unseen.
    public var enterExpandsSnippet: Bool {
        rawInputBuffer.hasPrefix("~~") && customPhraseManager.matchSnippet(trigger: rawInputBuffer) != nil
    }

    /// Commits the composed Chinese prefix followed by `word` (auto-spaced) and clears the composition.
    private func commitBufferAsEnglish(_ word: String, trailing: String = "") -> EngineAction {
        restoreNumbersBeforeUnits()
        restoreNumber(beforeEnglishUnit: word)
        let combined = committedChineseSegments.joined() + EnglishCasing.apply(word) + trailing
        let formatted = autoSpaceAfterEnglish ? ChineseEnglishAutoSpacer.format(combined) + " " : combined
        habitLearner.recordCommittedText(formatted, isPureEnglishMode: false)
        reset()
        return EngineAction(type: .commitText(formatted))
    }

    /// Shift+Enter: commits the composed text with the unfinished keys exactly as typed (no conversion).
    public func handleRawCommit() -> EngineAction? {
        guard mode != .pureEnglish, !rawInputBuffer.isEmpty || !committedChineseSegments.isEmpty else { return nil }
        let text = committedChineseSegments.joined() + rawInputBuffer
        reset()
        return EngineAction(type: .commitText(text))
    }

    /// Ends the composition for a focus change or mode switch: commits like Enter, but never only confirms a
    /// candidate. Returns nil when nothing was composing, "" when only unfinished bopomofo was dropped.
    public func flushComposition() -> String? {
        precedingChinese = ""
        // Before the guard: the symbol menu can be open with nothing composed.
        if mode == .candidateSelecting {
            mode = .bilingual
            isSymbolPaletteActive = false
        }
        guard !rawInputBuffer.isEmpty || !committedChineseSegments.isEmpty else { return nil }
        if let action = handleEnter(), case .commitText(let text) = action.type { return text }
        reset()
        return ""
    }

    /// Shift+Enter on a Shift+←/→ selection: saves it to the user's phrases and keeps composing.
    public func addSelectionAsPhrase() -> EngineAction? {
        if let range = selectionRange,
           range.count >= 2,
           range.upperBound <= committedChineseSegments.count,
           range.upperBound <= committedReadings.count,
           !committedReadings[range].contains(where: \.isEmpty) {  // an English segment (Mac電腦) has no reading
            let phrase = committedChineseSegments[range].joined()
            let reading = committedReadings[range].joined()
            if !phrase.isEmpty && !reading.isEmpty {
                customPhraseManager.addCustomChinesePhrase(reading: reading, phrase: phrase)
                lastAddedCustomPhrase = phrase
                selectionRange = nil
                return buildCompositionAction()
            }
        }
        return nil
    }

    /// Ctrl+Enter: commits the readings instead of the characters (ㄨㄛˇ ㄞˋ), as McBopomofo does. Keys not yet
    /// resolved become the symbols printed on them, in typed order (1qa = ㄅㄆㄇ); English already in the sentence stays.
    /// shortcut: text completed with Tab has no readings and stays as characters, look them up if users ask.
    public func handleBopomofoCommit() -> EngineAction? {
        guard mode != .pureEnglish, !rawInputBuffer.isEmpty || !committedChineseSegments.isEmpty else { return nil }
        var parts = committedChineseSegments.enumerated().map { index, text in
            let reading = index < committedReadings.count ? committedReadings[index] : ""
            return reading.isEmpty ? text : reading
        }
        if isShiftRun || rawInputBuffer.hasPrefix("~~") {
            parts.append(rawInputBuffer)  // English begun with Shift, or a snippet trigger: not bopomofo keys
        } else if !rawInputBuffer.isEmpty {
            // Digits split off as a number while typing this same run (1q) are its first keys; a number ended by space is not.
            var keys = rawInputBuffer
            if let digits = parts.last, digits.allSatisfy({ $0.isASCII && $0.isNumber }), lastRunKeys == digits + keys {
                keys = parts.removeLast() + keys
            }
            var symbols = ""
            for key in keys {
                if let last = symbols.last, "ˊˇˋ˙".contains(last) { symbols += " " }
                symbols.append(BopomofoParser.bopomofoSymbol(for: key)?.symbol ?? key)
            }
            parts.append(symbols)
        }
        reset()
        precedingChinese = ""
        sentenceEnded = true
        return EngineAction(type: .commitText(parts.joined(separator: " ").replacingOccurrences(of: "ˉ", with: "")))
    }

    public func handleEnter() -> EngineAction? {
        // Enter always commits (as in Apple Zhuyin); a Shift+arrow selection is only a highlight here.
        selectionRange = nil
        defer { precedingChinese = ""; sentenceEnded = true }

        // 若在選字模式按 Enter，則確認當前選字並回到組字狀態（符號表模式下直接插入高亮符號）
        if mode == .candidateSelecting {
            return selectCandidateByIndex(selectedCandidateIndex, exitSelectingMode: true) ?? {
                mode = .bilingual
                return buildCompositionAction()
            }()
        }

        guard !rawInputBuffer.isEmpty || !committedChineseSegments.isEmpty else { return nil }

        if rawInputBuffer.hasPrefix("~~"), let expanded = customPhraseManager.matchSnippet(trigger: rawInputBuffer) {
            let prefixChinese = committedChineseSegments.joined()
            reset()
            return EngineAction(type: .commitText(prefixChinese + expanded))
        }

        // An English compound (capslock) whose keys were split into Chinese fragments while typing: restore it.
        if isEnglishCompound(splitOffKeys + rawInputBuffer) { _ = englishRunToCommit() }

        // Digits after Chinese ending in a real tonal syllable were Chinese (我們很 + 284 = 大), not a number.
        if smartNumericDisambiguation, !committedChineseSegments.isEmpty || followsChinese, rawInputBuffer.contains(where: \.isNumber),
           isPureNumberOrDatePattern(rawInputBuffer), digitRunEndsInTonalSyllable() {
            _ = replayAsChinese(keys: rawInputBuffer)
        }

        if let word = englishWordBeforePunctuation(),
           case .commitText(let text) = commitBufferAsEnglish(word, trailing: String(rawInputBuffer.last!)).type {
            return EngineAction(type: .commitText(text.hasSuffix(" ") ? String(text.dropLast()) : text))
        }

        // Toneless bopomofo that space would resolve (今天 with 天's first tone omitted, 基金, docker undone
        // from 虧喝) is decided as space does, without the space.
        if enterResolvesLikeSpace() {
            let chineseBefore = committedChineseSegments.joined()
            let keys = rawInputBuffer
            if case .commitText(let text) = handleInput(char: " ").type {
                // Space dropped keys it could not use (我 + capslock): send them as typed, as Enter did before.
                guard text != chineseBefore + " " else {
                    let raw = chineseBefore + keys
                    return EngineAction(type: .commitText(autoSpaceAfterEnglish ? ChineseEnglishAutoSpacer.format(raw) : raw))
                }
                return EngineAction(type: .commitText(text.hasSuffix(" ") ? String(text.dropLast()) : text))
            }
        }

        // A syllable typed final first (8w = ㄊㄚ) takes the first tone rather than leaving a stray 8.
        if loneFinalDigitJoiningSyllable(toneSymbol: "") != nil {
            let chineseBefore = committedChineseSegments.joined()
            if case .commitText(let text) = handleInput(char: " ").type, text != chineseBefore + " " {
                return EngineAction(type: .commitText(text.hasSuffix(" ") ? String(text.dropLast()) : text))
            }
            if rawInputBuffer.isEmpty, !committedChineseSegments.isEmpty {
                let text = committedChineseSegments.joined()
                habitLearner.recordCommittedText(text, isPureEnglishMode: false)
                reset()
                return EngineAction(type: .commitText(text))
            }
        }

        // Unfinished bopomofo (no tone yet) is dropped rather than leaking its key letters ("我 e").
        if isUnfinishedBopomofoFragment(rawInputBuffer) {
            rawInputBuffer = ""
            currentSyllable = ""
            if committedChineseSegments.isEmpty {
                reset()
                return EngineAction(type: .updateComposition, displayText: "")
            }
        }

        let reranked = lifecycleManager.rerankSentence(
            segments: &committedChineseSegments,
            ambiguousSlots: ambiguousSlots
        )

        restoreNumbersBeforeUnits()
        let rawCombined: String
        if !committedChineseSegments.isEmpty {
            restoreNumber(beforeEnglishUnit: rawInputBuffer)
            rawCombined = committedChineseSegments.joined() + EnglishCasing.apply(rawInputBuffer)
        } else {
            rawCombined = EnglishCasing.apply(rawInputBuffer)
        }

        let textToCommit = autoSpaceAfterEnglish ? ChineseEnglishAutoSpacer.format(rawCombined) : rawCombined
        habitLearner.recordCommittedText(textToCommit, isPureEnglishMode: mode == .pureEnglish)
        reset()
        return EngineAction(type: .commitText(textToCommit), aiReranked: reranked)
    }

    /// The buffer continues a run of toneless syllables (or is 4+ keys) that space would turn into Chinese or
    /// restore as English; English words, 3-letter English prefixes and numbers are excluded.
    private func enterResolvesLikeSpace() -> Bool {
        let keys = rawInputBuffer
        guard !keys.isEmpty, mode == .bilingual,
              keys.allSatisfy({ BopomofoParser.bopomofoSymbol(for: $0).map { $0.type != .tone } ?? false }),
              !isPureNumberOrDatePattern(keys), !englishTrie.searchExact(word: keys.lowercased()) else { return false }
        if keys.count > 3 { return true }
        // A lone toneless syllable (我 + ㄍㄨ) stays unfinished and is dropped; after earlier toneless
        // syllables in the same run (今 + ㄊㄧㄢ) its first tone was omitted too.
        return !splitOffKeys.isEmpty && isUnfinishedBopomofoFragment(keys)
    }

    /// Up to one syllable's worth of keys (initial+medial+final) that is not English or a number.
    func isUnfinishedBopomofoFragment(_ keys: String) -> Bool {
        guard !keys.isEmpty, keys.count <= 3,
              keys.allSatisfy({ BopomofoParser.bopomofoSymbol(for: $0) != nil }),
              !keys.allSatisfy({ $0.isNumber || "./,:-".contains($0) }) || !keys.contains(where: \.isNumber)
        else { return false }  // digits with separators are a number or date: 5/4, 3.5
        let lower = keys.lowercased()
        if lower.count >= 2 && englishTrie.searchExact(word: lower) { return false }  // ok, go, up
        if lower.count == 3 && !englishTrie.predict(prefix: lower, maxCount: 1).isEmpty { return false }  // hel…
        return true
    }

    public func handleBackspace() -> EngineAction {
        if mode == .candidateSelecting {
            mode = .bilingual
            isSymbolPaletteActive = false
        }
        selectionRange = nil
        if rawInputBuffer.isEmpty && committedChineseSegments.isEmpty {
            precedingChinese = ""  // the app deletes what we committed: its context is gone
        }

        if !rawInputBuffer.isEmpty {
            rawInputBuffer.removeLast()
            if !lastRunKeys.isEmpty { lastRunKeys.removeLast() }
            var rebuilt = ""
            for ch in rawInputBuffer {
                if let sym = BopomofoParser.bopomofoSymbol(for: ch), sym.type != .tone {
                    if sym.type == .initial && rebuilt.contains(where: { InvertedBopomofoSorter.symbolRank($0) == 0 }) {
                        rebuilt = String(sym.symbol)
                    } else {
                        rebuilt.append(sym.symbol)
                    }
                }
            }
            currentSyllable = rebuilt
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

    /// The last space-triggered commits held Chinese, so a digit run spelling a tonal syllable next is Chinese
    /// too (趕快 commit + 187 = 吧). Cleared by Enter and focus changes, which end that sentence.
    public var followsChinese: Bool { !precedingChinese.isEmpty }
    /// The last Chinese characters of that sentence (English dropped): context for 再/在 … after a commit (先 commit 再).
    private(set) var precedingChinese = ""
    /// Set by handleEnter, so a sentence auto-committed by 。 inside handleInput keeps the context cleared.
    private var sentenceEnded = false
    /// The number segment that space ended after Chinese (檔案有 25 + space), until something else follows it.
    private var spaceEndedNumberIndex: Int?
    /// Digit runs + space read as a word (2840 = 大安), so a unit after one can turn it back into the number.
    /// `before`: the segments ahead of it, which composing the word may have re-picked (剩 + 大 = 盛大);
    /// `readings`: of everything up to its end.
    private typealias DigitRunWord = (digits: String, before: [String], readings: [String])
    private var digitRunWords: [DigitRunWord] = []

    public func handleInput(
        char: Character,
        isShiftPressed: Bool = false,
        isCtrlPressed: Bool = false
    ) -> EngineAction {
        let before = precedingChinese  // processInput's reset() clears it
        sentenceEnded = false
        // A space that only opens the candidates (spaceOpensCandidates) is not a key of a new run.
        let opensCandidates = spaceOpensCandidates && char == " " && rawInputBuffer.isEmpty && !committedChineseSegments.isEmpty
        if inputDepth == 0 && !opensCandidates {
            if rawInputBuffer.isEmpty { lastRunKeys = "" }
            lastRunKeys.append(char)
        }
        inputDepth += 1
        defer {
            inputDepth -= 1
            if inputDepth == 0 { readingsAfterLastKey = committedReadings }
        }
        let action = processInput(char: char, isShiftPressed: isShiftPressed, isCtrlPressed: isCtrlPressed)
        if sentenceEnded { return action }
        if case .passThrough = action.type {
            precedingChinese = ""  // Backspace/arrows reached the app: what we committed may be gone
        } else if case .commitText(let text) = action.type, !text.isEmpty {
            let chinese = String(text.unicodeScalars.filter { $0.properties.isIdeographic }.map(Character.init))
            if !chinese.isEmpty {
                precedingChinese = String((before + chinese).suffix(8))
            } else if text.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == " ") }) {
                precedingChinese = before  // English words between (請開 pull request + 187) keep the context
            }
        }
        return action
    }

    /// The symbol that `char` completes. `replacesPunctuation`: its first key already made the punctuation before the cursor.
    private func typedSymbol(endingWith char: Character) -> (symbol: String, replacesPunctuation: Bool)? {
        let keys = (rawInputBuffer + String(char)).lowercased()
        guard keys.count <= 4, !(halfWidthPunctuation && keys == "...") else { return nil }
        if committedChineseSegments.indices.contains(cursorIndex - 1),
           let first = PunctuationAndSymbolTable.punctuationKeys[committedChineseSegments[cursorIndex - 1]],
           first + keys != "(c)",  // 選項(c) is a list label
           let symbol = PunctuationAndSymbolTable.typedSymbols[first + keys] {
            return (symbol, true)
        }
        // Right after a number the keys stay (1.5->), unless a space ended it (25 ->).
        if committedChineseSegments.indices.contains(cursorIndex - 1), spaceEndedNumberIndex != cursorIndex - 1,
           let last = committedChineseSegments[cursorIndex - 1].last, last.isASCII, last.isNumber { return nil }
        return PunctuationAndSymbolTable.typedSymbols[keys].map { ($0, false) }
    }

    /// Adds a symbol of the keyboard layout (Option keys) to the sentence; nil leaves the key to the app.
    public func insertSymbol(_ text: String) -> EngineAction? {
        guard mode == .bilingual, rawInputBuffer.isEmpty, !committedChineseSegments.isEmpty, text.count == 1,
              let symbol = text.first, !symbol.isASCII, symbol.isSymbol || symbol.isPunctuation || symbol.isLetter else { return nil }
        insertSegmentAtCursor(text: text, reading: "")
        activeCandidates = []  // they belong to the character before it
        return buildCompositionAction()
    }

    private func showSymbolCategory(_ index: Int) -> EngineAction {
        symbolCategoryIndex = index
        activeCandidates = PunctuationAndSymbolTable.symbolCategories[index].symbols
        englishAlternative = nil
        selectedCandidateIndex = 0
        selectingTargetIndex = nil
        isSymbolPaletteActive = true
        mode = .candidateSelecting
        return EngineAction(
            type: .showCandidates(activeCandidates),
            displayText: committedChineseSegments.joined(),
            chineseCandidates: activeCandidates
        )
    }

    private func processInput(
        char: Character,
        isShiftPressed: Bool,
        isCtrlPressed: Bool
    ) -> EngineAction {
        // 1. 純英文模式
        if mode == .pureEnglish {
            return EngineAction(type: .passThrough)
        }

        // 1.1 Shift+Space: the keys being typed go out exactly as typed, plus a space, when the automatic
        // Chinese/English decision got it wrong (the English keys split into Chinese fragments come back too).
        if char == " " && isShiftPressed && mode != .candidateSelecting && !(splitOffKeys + rawInputBuffer).isEmpty {
            let keys = splitOffKeys + rawInputBuffer
            if cursorIndex == committedChineseSegments.count, runSegmentStart <= committedChineseSegments.count {
                committedChineseSegments.removeSubrange(runSegmentStart...)
                if committedReadings.count > runSegmentStart { committedReadings.removeSubrange(runSegmentStart...) }
            }
            let combined = committedChineseSegments.joined() + keys
            let text = (autoSpaceAfterEnglish ? ChineseEnglishAutoSpacer.format(combined) : combined) + " "
            habitLearner.recordCommittedText(text, isPureEnglishMode: false)
            reset()
            return EngineAction(type: .commitText(text))
        }

        // 1.2 選字模式 (支援空白鍵 Space 翻頁、1~9 與 asdfghjkl 快速選字)
        if mode == .candidateSelecting {
            if char == " " {
                if let pageAction = nextCandidatePage() {
                    return pageAction
                }
            }
            if char == "`", !isShiftPressed, isSymbolPaletteActive {
                return showSymbolCategory((symbolCategoryIndex + 1) % PunctuationAndSymbolTable.symbolCategories.count)
            }
            if let pageRelIdx = PunctuationAndSymbolTable.candidateIndex(
                for: char,
                enableHomeRow: useHomeRowSelectionKeys
            ), let selectedAction = selectCandidateInCurrentPage(pageRelIdx, exitSelectingMode: true) {
                return selectedAction
            }
            mode = .bilingual
            isSymbolPaletteActive = false
        }

        if spaceOpensCandidates, char == " ", !isShiftPressed, !isCtrlPressed, rawInputBuffer.isEmpty,
           !committedChineseSegments.isEmpty, let action = handleDownArrow() {
            return action
        }

        // 1.25 Keys that make a symbol: -> makes →
        if symbolShortcuts, !isCtrlPressed, let typed = typedSymbol(endingWith: char) {
            rawInputBuffer = ""
            currentSyllable = ""
            if typed.replacesPunctuation {
                committedChineseSegments[cursorIndex - 1] = typed.symbol
            } else if !(typed.symbol == "……" && cursorIndex > 0 && committedChineseSegments[cursorIndex - 1] == "……") {  // six dots are one ……
                insertSegmentAtCursor(text: typed.symbol, reading: "")
            }
            activeCandidates = []  // they belong to the character before it
            startRun()
            return buildCompositionAction()
        }

        // 1.3 反引號 ` 呼叫多頁中文標點與特殊符號表（對齊小麥注音 / 新注音）
        if char == "`" && !isShiftPressed && rawInputBuffer.isEmpty {
            return showSymbolCategory(0)
        }

        // 1.4 傳統注音全形中文標點符號（Shift+, -> ， / Shift+. -> 。自動上屏 / [ ] -> 「 」 / ' -> 、）
        if rawInputBuffer.isEmpty,
           let punct = PunctuationAndSymbolTable.resolveChinesePunctuation(
               char: char,
               isShiftPressed: isShiftPressed,
               isCtrlPressed: isCtrlPressed,
               hasPrecedingChineseContext: !committedChineseSegments.isEmpty
           ) {
            insertSegmentAtCursor(text: halfWidthPunctuation ? PunctuationAndSymbolTable.halfWidth(punct.text) : punct.text, reading: "")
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
        // Also after Chinese (價格是 3.5 萬); the run is settled by the next key, space or Enter below.
        if smartNumericDisambiguation && cursorIndex == committedChineseSegments.count && selectionRange == nil &&
           (!isShiftPressed || char == ":") && !isCtrlPressed && isNumericPatternKey(char) {
            let nextBuffer = rawInputBuffer + String(char)
            if isPureNumberOrDatePattern(nextBuffer) && !isReplayingAsChinese {
                if rawInputBuffer.isEmpty { startRun() }
                rawInputBuffer = nextBuffer
                if let bopomofoKey = BopomofoParser.bopomofoSymbol(for: char), bopomofoKey.type != .tone {
                    currentSyllable.append(bopomofoKey.symbol)
                }
                let numberMacros = SmartMacroConverter.convertNumberString(rawInputBuffer)
                return EngineAction(
                    type: .updateComposition,
                    displayText: committedChineseSegments.joined() + rawInputBuffer,  // keep 價格是 visible while typing 3.5
                    englishPrediction: rawInputBuffer,
                    chineseCandidates: numberMacros
                )
            }
        }

        // 2.5 A run started with a Shift capital is English (BopoMola's rule): its lowercase keys are not spelled
        // as bopomofo. Space or a tone key may still end it in Chinese: capitals + one syllable in MixedWords
        // (CP + ㄓˊ = CP值, K + ㄕㄨ = K書), or a tone key after a syllable at its end (Kevin + ji3 = Kevin 我).
        if isShiftRun, !isShiftPressed, !isCtrlPressed, char == " " || BopomofoParser.isToneKey(char),
           cursorIndex == committedChineseSegments.count, let split = shiftRunSplit(endingWith: char) {
            rawInputBuffer = ""
            currentSyllable = ""
            if let word = split.mixedWord {
                _ = appendChinesePhrase(text: word, reading: "")
                startRun()
                return buildCompositionAction()
            }
            _ = appendChinesePhrase(text: EnglishCasing.apply(split.english), reading: "")
            startRun()
            isReplayingRun = true
            defer { isReplayingRun = false }
            var last = EngineAction(type: .updateComposition)
            for key in split.rest + String(char) { last = handleInput(char: key) }
            return last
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

                // 嗎 typed final first (8a7 = ㄚㄇ˙): the initial after the lone 8 settled it as a number (買 8 個),
                // but the keys left are no syllable while the 8 joined to them is, so it was one inverted syllable.
                if !mergedCandidates.contains(where: { !Self.isBopomofoText($0) }),
                   let digit = loneFinalDigitJoiningSyllable(toneSymbol: char == " " ? "" : String(toneSymbol)) {
                    let last = committedChineseSegments.count - 1
                    committedChineseSegments.removeLast()
                    committedReadings.removeLast()
                    manuallySelectedIndices.remove(last)
                    ambiguousSlots.removeAll { $0.segmentIndex == last }
                    cursorIndex = committedChineseSegments.count
                    return replayAsChinese(keys: digit + rawInputBuffer + String(char))
                }

                // Space after a whole English word that is not one valid bopomofo syllable: commit it as English
                // (before typo recovery, which would otherwise force some Chinese character out of it).
                // A syllable shorter than the buffer means it restarted mid-word, so the keys never formed one syllable.
                let isSingleValidSyllable = !mergedCandidates.isEmpty && currentSyllable.count == rawInputBuffer.count
                if char == " ", !isReplayingRun, let word = englishWordBeforePunctuation() {
                    let committed = commitBufferAsEnglish(word, trailing: String(rawInputBuffer.last!))
                    guard case .commitText(let text) = committed.type, !autoSpaceAfterEnglish else { return committed }
                    return EngineAction(type: .commitText(text + " "))
                }
                // An abbreviation that is no one syllable either (ig would become 喔師, gpt 身吃) is English too.
                if char == " ", !isSingleValidSyllable || !splitOffKeys.isEmpty, !isReplayingRun,
                   EnglishCasing.acronyms.contains(splitOffKeys + rawInputBuffer), let word = englishRunToCommit() {
                    let committed = commitBufferAsEnglish(habitLearner.prefersEnglish(keys: word) ? word.uppercased() : word)
                    guard case .commitText(let text) = committed.type, !autoSpaceAfterEnglish else { return committed }
                    return EngineAction(type: .commitText(text + " "))
                }
                if char == " " && !isSingleValidSyllable &&
                   englishTrie.searchExact(word: rawInputBuffer.lowercased()) &&
                   !habitLearner.excludedWords.contains(rawInputBuffer.lowercased()) {
                    let committed = commitBufferAsEnglish(rawInputBuffer)
                    guard case .commitText(let text) = committed.type, !autoSpaceAfterEnglish else { return committed }
                    return EngineAction(type: .commitText(text + " "))
                }

                // English word typed straight into Chinese (chromeji3): keep the word as an English segment and
                // continue with the rest as a new syllable, so no Enter or space is needed in between.
                if (!isSingleValidSyllable || !splitOffKeys.isEmpty), !isReplayingRun,
                   let split = splitAfterEnglishPrefix(toneSymbol: char == " " ? "" : String(toneSymbol)),
                   englishRunToCommit(lettersOnly: false) != nil {  // drops the Chinese fragments the English keys were split into
                    appendChinesePhrase(text: EnglishCasing.apply(split.prefix), reading: "")
                    habitLearner.recordEnglishUsage(word: split.prefix.lowercased(), into: englishTrie)
                    rawInputBuffer = ""
                    currentSyllable = ""
                    startRun()
                    isReplayingRun = true
                    defer { isReplayingRun = false }
                    var last = EngineAction(type: .updateComposition)
                    for key in split.rest + String(char) { last = handleInput(char: key) }
                    return last
                }

                // Not English after all: redo the keys with the split the English prefix had held back.
                if firstToneSplitDeferred && !isReplayingDeferredSplit {
                    return replayDeferredSplit(keys: rawInputBuffer + String(char))
                }

                // A number such as 3.5 or 2026/11 (digits and . / - are also bopomofo keys): keep it as typed.
                // Only when the keys cannot be Chinese: a tone key inside them (3.5, 2.3, 203) means they are no
                // single syllable; otherwise they must form no syllable, so 5 stays 之 and 10 stays 般.
                let hasToneKey = rawInputBuffer.contains(where: BopomofoParser.isToneKey)
                if char == " " && smartNumericDisambiguation && !isReplayingAsChinese &&
                   (hasToneKey || !mergedCandidates.contains(where: { !Self.isBopomofoText($0) })) &&
                   rawInputBuffer.contains(where: \.isNumber) && isPureNumberOrDatePattern(rawInputBuffer) {
                    if digitRunSpellsWord() {
                        let digits = rawInputBuffer, before = committedChineseSegments
                        let action = replayAsChinese(keys: digits + " ")
                        if before.count < committedReadings.count { digitRunWords.append((digits, before, committedReadings)) }
                        return action
                    }
                    if committedChineseSegments.isEmpty && !(followsChinese && digitRunEndsInTonalSyllable()) {
                        let text = rawInputBuffer + " "
                        reset()
                        return EngineAction(type: .commitText(text))
                    }
                    // After Chinese, digits ending in a real tonal syllable were Chinese (很 + 284 = 大).
                    if digitRunEndsInTonalSyllable() { return replayAsChinese(keys: rawInputBuffer) }
                    // No complete number (大都 typed 2842. + space): Chinese when space's first tone ends it.
                    let isCompleteNumber = rawInputBuffer.range(of: "^[0-9]+([./:-][0-9]+)*$", options: .regularExpression) != nil
                    if !isCompleteNumber && digitRunEndsInTonalSyllable(firstToneAtEnd: true) {
                        return replayAsChinese(keys: rawInputBuffer + " ")
                    }
                    insertSegmentAtCursor(text: rawInputBuffer, reading: "", markManual: true)
                    spaceEndedNumberIndex = cursorIndex - 1
                    rawInputBuffer = ""
                    currentSyllable = ""
                    return buildCompositionAction()
                }

                // First tone omitted after a syllable without an initial (一天 typed uwu0): split before the
                // second initial when the whole run is no syllable but both halves are.
                if mergedCandidates.isEmpty && autoRecoverTyposAndOmissions,
                   let split = splitAtSecondInitial(toneSymbol: char == " " ? "" : String(toneSymbol)) {
                    rawInputBuffer = ""
                    currentSyllable = ""
                    isReplayingRun = true
                    defer { isReplayingRun = false }
                    var last = EngineAction(type: .updateComposition)
                    for key in split.first + " " + split.second + String(char) { last = handleInput(char: key) }
                    return last
                }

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

                // Nothing but bare bopomofo symbols (ㄍ) came out of an all-letter run: it was English
                // outside the dictionary (iphone, docker), so undo its split-off characters and commit the keys.
                // Also a compound of dictionary words (capslock = caps + lock), which no dictionary lists whole,
                // and a run where new initials replaced 2+ keys (kubectl would leave only 超).
                // Also keys the user turned back into English with ↓ often enough (ui, pm).
                if char == " " && (!mergedCandidates.contains(where: { !Self.isBopomofoText($0) }) || isEnglishCompound(splitOffKeys + rawInputBuffer)
                                   || discardedRunKeyCount() >= 2 || habitLearner.prefersEnglish(keys: splitOffKeys + rawInputBuffer)),
                   let english = englishRunToCommit() {
                    // ↓ turned it into UI: keep the capitals the user picked.
                    let learnedAcronym = habitLearner.prefersEnglish(keys: english) && english == english.lowercased()
                        && EnglishCasing.acronyms.contains(english)
                    let committed = commitBufferAsEnglish(learnedAcronym ? english.uppercased() : english)
                    guard case .commitText(let text) = committed.type, !autoSpaceAfterEnglish else { return committed }
                    return EngineAction(type: .commitText(text + " "))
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
                    englishAlternative = nil
                    selectedCandidateIndex = 0
                    selectingTargetIndex = cursorIndex - 1  // segIndex is stale if mergeEarlyToneFinal merged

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
            // Keys that are no bopomofo (PDF, CPU: capitals never reach the syllable) go out as typed, not dropped.
            if !committedChineseSegments.isEmpty, !rawInputBuffer.isEmpty {
                // Tone-key digits (第 + 3) form no syllable: the number joins the sentence rather than ending it.
                if cursorIndex == committedChineseSegments.count,
                   rawInputBuffer.range(of: "^[0-9]+([.,:/-][0-9]+)*$", options: .regularExpression) != nil {
                    insertSegmentAtCursor(text: rawInputBuffer, reading: "", markManual: true)
                    spaceEndedNumberIndex = cursorIndex - 1
                    rawInputBuffer = ""
                    currentSyllable = ""
                    return buildCompositionAction()
                }
                return commitBufferAsEnglish(rawInputBuffer)
            }
            if !committedChineseSegments.isEmpty {
                restoreNumbersBeforeUnits()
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

        // A capital (no bopomofo key) settles a digit run the way the next syllable would: 183 + URL is 把 + URL,
        // 25 + MB stays 25. Otherwise the capital joins the digit buffer and space keeps only the syllable.
        if !isReplayingAsChinese, !isCtrlPressed, char.isASCII, char.isUppercase, !rawInputBuffer.isEmpty,
           cursorIndex == committedChineseSegments.count,
           rawInputBuffer.contains(where: \.isNumber), isPureNumberOrDatePattern(rawInputBuffer) {
            // Even at the start: 183URL is 把 URL; the cost is that a capitalised 184CM there reads 爸CM.
            if digitRunEndsInTonalSyllable() {
                _ = replayAsChinese(keys: rawInputBuffer)
            }
            if !rawInputBuffer.isEmpty {  // also guarantees the recursion below sees an empty buffer
                insertSegmentAtCursor(text: rawInputBuffer, reading: "", markManual: true)
                rawInputBuffer = ""
                currentSyllable = ""
            }
            return handleInput(char: char, isShiftPressed: isShiftPressed)
        }

        // 5. 一般英文字母或標點輸入
        // A number-looking run (digits are also bopomofo keys) is settled by the next letter:
        //  - a medial/final (2842j, 53u): no number continues that way, so it was Chinese (大多, 只有);
        //  - an initial: still Chinese when the digits end in a complete tonal syllable (284 大 + 家) or are
        //    no complete number (2. 都 + 是); otherwise a number followed by Chinese (1930 + 年).
        if !isReplayingAsChinese, !isShiftPressed, !isCtrlPressed, !rawInputBuffer.isEmpty,
           cursorIndex == committedChineseSegments.count,
           rawInputBuffer.contains(where: \.isNumber), isPureNumberOrDatePattern(rawInputBuffer),
           let key = BopomofoParser.bopomofoSymbol(for: char), key.type != .tone {
            let isCompleteNumber = rawInputBuffer.range(of: "^[0-9]+([./:-][0-9]+)*$", options: .regularExpression) != nil
            // Digits with no tone key or separator (2, 18) spell no tonal syllable, so an initial after a
            // complete one keeps it a number too (買 2 個) rather than replacing its ㄉ.
            if key.type == .initial && isCompleteNumber && !digitRunEndsInTonalSyllable() {
                insertSegmentAtCursor(text: rawInputBuffer, reading: "", markManual: true)
                rawInputBuffer = ""
                currentSyllable = ""
            } else if key.type != .initial, let lastDigit = rawInputBuffer.last,
                      BopomofoParser.bopomofoSymbol(for: lastDigit)?.type == .initial,
                      case let head = String(rawInputBuffer.dropLast()), head.contains(where: { "./:-".contains($0) }),
                      !(head.last.map(BopomofoParser.isToneKey) ?? false),  // 5/3 is 整 (整點 typed 5/32u03)
                      head.range(of: "^[0-9]+([./:-][0-9]+)*$", options: .regularExpression) != nil {
                // A separated number whose last digit is an initial key read as Chinese (1:1 + 的 typed 1:12k7).
                insertSegmentAtCursor(text: head, reading: "", markManual: true)
                startRun()
                return replayAsChinese(keys: String(lastDigit) + String(char))
            } else if key.type != .initial, rawInputBuffer.contains(where: { "./:-".contains($0) }),
                      rawInputBuffer.range(of: "^[0-9]+([./:-][0-9]+)*$", options: .regularExpression) != nil,
                      !zip(rawInputBuffer, rawInputBuffer.dropFirst()).contains(where: { previous, current in
                          BopomofoParser.isToneKey(current) && BopomofoParser.bopomofoSymbol(for: previous) != nil
                      }) {
                // A complete separated number spelling no tonal syllable (1:1, 12:30 — not 5/3 = 整) stays a
                // number; the medial/final starts the Chinese after it (1:1 + 以 typed 1:1u3).
                insertSegmentAtCursor(text: rawInputBuffer, reading: "", markManual: true)
                rawInputBuffer = ""
                currentSyllable = ""
                startRun()
            } else if rawInputBuffer.contains(where: { BopomofoParser.isToneKey($0) || "./:-".contains($0) }) {
                // Leading tone-key digits start no syllable (下午 3 + 點 typed 32u03): they stay a number.
                let leading = rawInputBuffer.prefix { $0.isNumber && BopomofoParser.isToneKey($0) }
                if !leading.isEmpty && leading.count < rawInputBuffer.count {
                    let rest = String(rawInputBuffer.dropFirst(leading.count))
                    insertSegmentAtCursor(text: String(leading), reading: "", markManual: true)
                    startRun()
                    return replayAsChinese(keys: rest + String(char))
                }
                return replayAsChinese(keys: rawInputBuffer + String(char))
            }
        }

        if rawInputBuffer.isEmpty { startRun() }
        rawInputBuffer.append(char)

        if !isShiftPressed && !isCtrlPressed && !isShiftRun, let bopomofoKey = BopomofoParser.bopomofoSymbol(for: char) {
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
                    // excel + ㄅ (1): a digit initial ends no English word, so a whole word before it is still English.
                    let wholeWordBeforeDigit = char.isNumber && rawInputBuffer.count >= 4 &&
                        rawInputBuffer.dropLast().allSatisfy(\.isLetter) &&
                        englishTrie.searchExact(word: rawInputBuffer.dropLast().lowercased()) &&
                        !habitLearner.excludedWords.contains(rawInputBuffer.dropLast().lowercased())
                    let isEnglishPrefix = !isReplayingDeferredSplit && (wholeWordBeforeDigit ||
                        !englishTrie.predict(prefix: rawInputBuffer, maxCount: 1).isEmpty)
                    if autoRecoverTyposAndOmissions && hasInitialAlready && hasMedialOrFinal &&
                       !rawInputBuffer.hasPrefix("~~") && isEnglishPrefix {
                        firstToneSplitDeferred = true
                    }
                    // The run stopped being English after an earlier split was held back: split it all now.
                    if firstToneSplitDeferred && !isReplayingDeferredSplit && !isEnglishPrefix {
                        return replayDeferredSplit(keys: rawInputBuffer)
                    }
                    if autoRecoverTyposAndOmissions && hasInitialAlready && hasMedialOrFinal &&
                       !rawInputBuffer.hasPrefix("~~") && !isEnglishPrefix {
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
                                splitOffKeys += rawInputBuffer.dropLast()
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

    /// The digit run reads as whole tonal syllables, each a real character (284 → 大, 184187 → 爸爸, 5/4 → 政);
    /// 2026, 1930 and 3.5 do not.
    /// `firstToneAtEnd`: space is about to end the last syllable with the first tone.
    private func digitRunEndsInTonalSyllable(firstToneAtEnd: Bool = false) -> Bool {
        digitRunReadings(firstToneAtEnd: firstToneAtEnd) != nil
    }

    private func digitRunReadings(firstToneAtEnd: Bool) -> [String]? {
        guard let last = rawInputBuffer.last, firstToneAtEnd || BopomofoParser.isToneKey(last) else { return nil }
        var readings: [String] = []
        var syllable = ""
        let endSyllable = { (tone: String) -> Bool in
            let base = self.autoFixInvertedBopomofo ? InvertedBopomofoSorter.normalizeSyllable(syllable) : syllable
            readings.append(base + tone)
            syllable = ""
            return self.bopomofoParser.lookup(syllables: base + tone).contains { !Self.isBopomofoText($0) }
        }
        for key in rawInputBuffer {
            guard let symbol = BopomofoParser.bopomofoSymbol(for: key) else { return nil }
            guard symbol.type == .tone else { syllable.append(symbol.symbol); continue }
            guard !syllable.isEmpty, endSyllable(String(symbol.symbol)) else { return nil }
        }
        guard syllable.isEmpty || endSyllable("") else { return nil }
        return readings
    }

    /// Space ends the digit run as 2+ syllables that make a word: by themselves (2840 = 大安), or the first ones
    /// with the characters before them (網 + 5045 = 網站支). A number without such a word (1945) stays a number.
    private static let digitRunWordScore = -5.3
    private func digitRunSpellsWord() -> Bool {
        // Keys in syllable order only (8240 is no 大安), and common words only, or most numbers would spell one.
        guard let run = digitRunReadings(firstToneAtEnd: true), run.count >= 2,
              run.joined().filter({ !"ˊˇˋ˙".contains($0) })
                == String(rawInputBuffer.compactMap { BopomofoParser.bopomofoSymbol(for: $0) }.filter { $0.type != .tone }.map(\.symbol))
        else { return false }
        let isCommonWord = { (readings: [String]) in
            self.bopomofoParser.scoredLookup(readings: readings).contains { $0.score > Self.digitRunWordScore }
        }
        if isCommonWord(run) { return true }
        guard committedReadings.count == committedChineseSegments.count, cursorIndex == committedReadings.count else { return false }
        let before = Array(committedReadings.reversed().prefix { !$0.isEmpty }.prefix(2).reversed())
        return before.indices.contains { start in
            run.indices.contains { isCommonWord(Array(before[start...]) + run[...$0]) }
        }
    }

    /// Re-types a number-looking run with the numeric branch off, continuing the same run.
    private func replayAsChinese(keys: String) -> EngineAction {
        rawInputBuffer = ""
        currentSyllable = ""
        isReplayingAsChinese = true
        isReplayingRun = true
        defer {
            isReplayingAsChinese = false
            isReplayingRun = false
        }
        var last = EngineAction(type: .updateComposition)
        for key in keys { last = handleInput(char: key) }
        return last
    }

    static func isBopomofoText(_ text: String) -> Bool {
        return !text.isEmpty && text.allSatisfy { ("ㄅ"..."ㄩ").contains($0) || "ˊˇˋ˙".contains($0) }
    }

    /// The current run as English when it is all letters and was typed at the end of the composition:
    /// drops the Chinese characters the run produced on the way and returns its keys.
    private func startRun() {
        // A digit run re-typed as Chinese ends its syllables with tone keys, so keys after them start a new run
        // (else 帶 in 294iphone would be undone with iphone).
        guard !isReplayingRun || isReplayingAsChinese else { return }
        firstToneSplitDeferred = false
        splitOffKeys = ""
        runSegmentStart = committedChineseSegments.count
    }

    /// Keys of the current run that no syllable used, because a new initial replaced the syllable typed so
    /// far. One is an ordinary fix of a mistyped initial (d + cl = 好); more means the run was not bopomofo.
    private func discardedRunKeyCount() -> Int {
        let splitReadings = committedReadings.dropFirst(min(runSegmentStart, committedReadings.count))
        let used = splitReadings.reduce(currentSyllable.count) { $0 + $1.filter { !"ˊˇˋ˙".contains($0) }.count }
        return (splitOffKeys + rawInputBuffer).count - used
    }

    /// `lettersOnly` false: the caller already split off a bopomofo tail, whose keys may be digits (git + ㄐㄧㄚ = ru8).
    /// A whole English word then , . or ; (also the bopomofo keys ㄝ ㄡ ㄤ) that is no Chinese syllable (ru. = 九 is):
    /// the key is the word's punctuation (git, / iPhone.). Returns the word, with the keys restored as typed.
    private func englishWordBeforePunctuation() -> String? {
        let keys = splitOffKeys + rawInputBuffer
        guard let mark = keys.last, ",.;".contains(mark), case let word = String(keys.dropLast()).lowercased(),
              word.count >= 2, word.allSatisfy({ $0.isASCII && $0.isLetter }),
              englishTrie.searchExact(word: word), !habitLearner.excludedWords.contains(word) else { return nil }
        let symbols = String(keys.lowercased().compactMap { BopomofoParser.bopomofoSymbol(for: $0)?.symbol })
        guard !bopomofoParser.lookup(syllables: InvertedBopomofoSorter.normalizeSyllable(symbols))
                .contains(where: { !Self.isBopomofoText($0) }) else { return nil }
        if !splitOffKeys.isEmpty { guard englishRunToCommit(lettersOnly: false) != nil else { return nil } }
        return String(keys.dropLast())
    }

    private func englishRunToCommit(lettersOnly: Bool = true) -> String? {
        let keys = splitOffKeys + rawInputBuffer
        guard keys.count >= 2, !lettersOnly || keys.allSatisfy({ $0.isASCII && $0.isLetter }),
              cursorIndex == committedChineseSegments.count,
              runSegmentStart <= committedChineseSegments.count else { return nil }
        let start = runSegmentStart
        committedChineseSegments.removeSubrange(start...)
        if committedReadings.count > start { committedReadings.removeSubrange(start...) }
        manuallySelectedIndices = manuallySelectedIndices.filter { $0 < start }
        ambiguousSlots.removeAll { $0.segmentIndex >= start }
        cursorIndex = start
        // The split-off characters may have re-picked earlier ones during composition; recompose without them.
        if start > 0 { _ = applyPhraseCollocation(endingAt: start) }
        rawInputBuffer = EnglishCasing.apply(keys)
        currentSyllable = ""
        return rawInputBuffer
    }

    /// Keys of the current syllable split before its second initial, when the syllable has no initial of
    /// its own before that point, the whole is not a syllable, and both halves are.
    private func splitAtSecondInitial(toneSymbol: String) -> (first: String, second: String)? {
        let symbols = Array(currentSyllable)
        let keys = Array(rawInputBuffer)
        // Only when every buffered key is one of these symbols (a number-branch tone key such as the 4 in
        // 04y would shift the mapping and drop keys on replay).
        guard keys.count == symbols.count,
              zip(keys, symbols).allSatisfy({ BopomofoParser.bopomofoSymbol(for: $0.0)?.symbol == $0.1 }),
              let cut = symbols.indices.dropFirst().first(where: { InvertedBopomofoSorter.symbolRank(symbols[$0]) == 0 }),
              !symbols[..<cut].contains(where: { InvertedBopomofoSorter.symbolRank($0) == 0 }) else { return nil }
        let normalize = { (s: String) in self.autoFixInvertedBopomofo ? InvertedBopomofoSorter.normalizeSyllable(s) : s }
        let firstReading = normalize(String(symbols[..<cut]))
        let secondReading = normalize(String(symbols[cut...])) + toneSymbol
        guard bopomofoParser.lookup(syllables: firstReading).contains(where: { !Self.isBopomofoText($0) }),
              bopomofoParser.lookup(syllables: secondReading).contains(where: { !Self.isBopomofoText($0) }) else { return nil }
        return (String(keys[..<cut]), String(keys[cut...]))
    }

    /// True when `keys` (6+ ASCII letters) splits into two or more dictionary words of 3+ letters each.
    private func isEnglishCompound(_ keys: String) -> Bool {
        let letters = Array(keys.lowercased())
        guard letters.count >= 6, letters.allSatisfy({ $0.isASCII && $0.isLetter }) else { return false }
        // parts[i]: fewest words that spell letters[..<i] (nil when impossible).
        var parts = [Int?](repeating: nil, count: letters.count + 1)
        parts[0] = 0
        for end in 3...letters.count {
            for start in 0...(end - 3) {
                guard let before = parts[start] else { continue }
                let word = String(letters[start..<end])
                guard englishTrie.searchExact(word: word), !habitLearner.excludedWords.contains(word) else { continue }
                parts[end] = min(parts[end] ?? Int.max, before + 1)
            }
        }
        return (parts[letters.count] ?? 0) >= 2
    }

    /// The longest English-dictionary prefix (3+ letters) of the run whose remaining keys form exactly one
    /// Chinese syllable with the tone just typed; nil when the run has an earlier tone key or no such split.
    private func splitAfterEnglishPrefix(toneSymbol: String) -> (prefix: String, rest: String)? {
        let keys = splitOffKeys + rawInputBuffer
        guard keys.count >= 4, !keys.contains(where: BopomofoParser.isToneKey) else { return nil }
        var found: (cut: Int, prefix: String, rest: String, score: Double, freq: Double)?
        var longest = 0
        for cut in stride(from: keys.count - 1, through: 3, by: -1) {
            let prefix = String(keys.prefix(cut))
            let lower = prefix.lowercased()
            guard prefix.allSatisfy(\.isLetter), englishTrie.searchExact(word: lower),
                  !habitLearner.excludedWords.contains(lower) else { continue }
            let rest = String(keys.dropFirst(cut))
            let symbols = rest.compactMap { BopomofoParser.bopomofoSymbol(for: $0) }
            guard symbols.count == rest.count, !symbols.contains(where: { $0.type == .tone }) else { continue }
            let joined = String(symbols.map(\.symbol))
            let reading = (autoFixInvertedBopomofo ? InvertedBopomofoSorter.normalizeSyllable(joined) : joined) + toneSymbol
            guard bopomofoParser.lookup(syllables: reading).contains(where: { !Self.isBopomofoText($0) }) else { continue }
            // line+r(ㄐ)u8 is liner + ㄧㄚ or line + ㄐㄧㄚ: a word one or two keys shorter (-r -d -s -y) that
            // leaves its initial to the syllable wins when the syllable is more common, the word frequency nudging.
            let score = bopomofoParser.scoredLookup(readings: [reading]).map(\.score).max() ?? -9
            let freq = Double(max(1, englishTrie.frequency(of: lower)))
            guard let best = found else { found = (cut, prefix, rest, score, freq); longest = cut; continue }
            guard longest - cut <= 2 else { break }
            guard symbols.first?.type == .initial else { continue }
            // English in Chinese is mostly the base form (兩個 email), so an inflected longer word needs more support.
            let inflection = ["s", "es", "d", "ed", "r", "er", "y"].contains(String(best.prefix.dropFirst(cut)).lowercased()) ? 0.4 : 0
            if score - best.score + min(0.5, max(-0.5, log10(freq / best.freq))) + inflection > 0 {
                found = (cut, prefix, rest, score, freq)
            }
        }
        return found.map { ($0.prefix, $0.rest) }
    }

    /// The run began with a capital, which only Shift types: English, so its keys are not read as bopomofo.
    private var isShiftRun: Bool {
        guard !isReplayingAsChinese, let first = rawInputBuffer.first else { return false }
        return first.isASCII && first.isUppercase
    }

    /// Where a Shift-started run ends in Chinese at `key` (space or a tone key); nil keeps it English.
    /// Mixed word: the run is capitals then keys forming exactly one syllable with `key`, listed in MixedWords.
    /// Tail: on a tone key only, its last 2–3 lowercase keys in initial→medial→final order form a syllable.
    private func shiftRunSplit(endingWith key: Character) -> (english: String, rest: String, mixedWord: String?)? {
        let keys = rawInputBuffer
        let tone = key == " " ? "" : String(BopomofoParser.bopomofoSymbol(for: key)?.symbol ?? " ")
        let reading = { (part: Substring) -> String? in
            let symbols = part.compactMap { $0.isLowercase || $0.isNumber || "-,./;".contains($0) ? BopomofoParser.bopomofoSymbol(for: $0) : nil }
            guard symbols.count == part.count, !symbols.contains(where: { $0.type == .tone }) else { return nil }
            let joined = String(symbols.map(\.symbol))
            let base = self.autoFixInvertedBopomofo ? InvertedBopomofoSorter.normalizeSyllable(joined) : joined
            return self.bopomofoParser.lookup(syllables: base + tone).contains(where: { !Self.isBopomofoText($0) }) ? base + tone : nil
        }
        let capitals = keys.prefix { $0.isASCII && $0.isUppercase }
        let tail = keys.dropFirst(capitals.count)
        if !tail.isEmpty, capitals.count <= 16, let syllable = reading(tail),
           let word = MixedWords.word(capitals: String(capitals), reading: syllable) {
            return (String(capitals), String(tail), word)
        }
        guard key != " " else { return nil }
        let cuts = [3, 2].filter { length in
            guard keys.count > length else { return false }
            let end = keys.suffix(length)
            let ranks = end.compactMap { BopomofoParser.bopomofoSymbol(for: $0).flatMap { InvertedBopomofoSorter.symbolRank($0.symbol) } }
            return ranks.count == length && zip(ranks, ranks.dropFirst()).allSatisfy { $0 < $1 } && reading(end) != nil
        }
        // Prefer the cut leaving a dictionary word (Kevin + ji3, not Kevi + nji3), else the longest syllable.
        guard let cut = cuts.first(where: { englishTrie.searchExact(word: keys.dropLast($0).lowercased()) }) ?? cuts.first else { return nil }
        return (String(keys.dropLast(cut)), String(keys.suffix(cut)), nil)
    }

    /// Re-types `keys` (the current run) with the omitted-first-tone split no longer held back by English prefixes.
    private func replayDeferredSplit(keys: String) -> EngineAction {
        rawInputBuffer = ""
        currentSyllable = ""
        firstToneSplitDeferred = false
        isReplayingDeferredSplit = true
        isReplayingRun = true
        defer {
            isReplayingDeferredSplit = false
            isReplayingRun = false
        }
        var last = EngineAction(type: .updateComposition)
        for key in keys { last = handleInput(char: key) }
        return last
    }

    private func updateCurrentState() -> EngineAction {
        let predictions = englishTrie.predict(prefix: rawInputBuffer, maxCount: 5)
            .filter { !habitLearner.excludedWords.contains($0.word) }
        let topPrediction = predictions.first?.word

        let committed = committedChineseSegments.joined()
        let isBopomofoTrack = !currentSyllable.isEmpty && currentSyllable.count == rawInputBuffer.count
        let activeTrack = isBopomofoTrack ? currentSyllable : rawInputBuffer
        let display = committed + activeTrack

        return EngineAction(
            type: .updateComposition,
            displayText: display,
            englishPrediction: topPrediction,
            chineseCandidates: activeCandidates
        )
    }

    private func isNumericPatternKey(_ char: Character) -> Bool {
        return char.isNumber || char == "/" || char == "-" || char == "." || char == ":"  // 12:30, 1:1
    }

    private func isPureNumberOrDatePattern(_ str: String) -> Bool {
        let pattern = "^[0-9]+([/\\.:-][0-9]*)?$"
        return str.range(of: pattern, options: .regularExpression) != nil
    }
}
