import AppKit
import SwiftUI
import CoreML
import Carbon
import Combine
import UniformTypeIdentifiers
import MixduoEngine

public enum StudioNavigationTab: String, CaseIterable, Identifiable, Hashable {
    case general = "一般"
    case vocabulary = "詞彙"
    case learning = "學習"
    case tryIt = "試打"
    case about = "關於"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .vocabulary: return "character.book.closed"
        case .learning: return "brain"
        case .tryIt: return "keyboard"
        case .about: return "info.circle"
        }
    }
}

public enum InputMethodStatus: Equatable {
    case notInstalled, installedNotEnabled, ready
}

@MainActor
public final class StudioViewModel: ObservableObject {
    public let engine: DualTrackEngine
    /// The learned data the 學習 page shows and edits; 試打 types into `engine`, which may learn into a copy.
    private let habits: LocalHabitLearner
    private let habitsURL: URL
    public let floatingController: FloatingCandidateController
    public let shiftDetector: ShiftTapDetector
    private let defaults: UserDefaults
    private var settingsWatch: AnyCancellable?
    private var isReloadingSettings = false

    // `--tab=<case>` opens a specific page (e.g. `--tab=vocabulary`), handy for deep links and screenshots.
    @Published public var selectedTab: StudioNavigationTab = StudioNavigationTab.allCases.first {
        CommandLine.arguments.contains("--tab=\($0)")
    } ?? .general
    @Published public var hudState: FloatingCandidateState
    @Published public var committedCanvasText: String = ""
    @Published public var rawKeystrokeLog: String = ""
    @Published public var statusBannerMessage: String = "點一下輸入框開始打字。"

    /// Persisted and shared with the input method, which re-reads it on activation.
    @Published public var settings: MixduoSettings {
        didSet {
            if !isReloadingSettings { settings.save(to: defaults) }
            settings.apply(to: engine, shiftDetector: shiftDetector, floatingController: floatingController)
            hudState.style = floatingController.style
            refreshTelemetry()
        }
    }

    /// Why the last chosen app could not be added.
    @Published var englishAppMessage = ""

    func addEnglishApp(_ bundleID: String?) {
        let id = bundleID.flatMap(AppInputMode.validBundleID)
        englishAppMessage = id == nil ? "這個 App 沒有可用的代號，無法加入。" : ""
        guard let id else { return }
        AppInputMode.forget(bundleID: id, defaults: defaults)  // the newest choice wins over an older remembered mode
        settings.englishApps = AppInputMode.cleaned(settings.englishApps + [id])
    }

    func chooseEnglishApp() {
        guard let window = MixduoStudioWindowController.shared.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "選擇一開始就用純英文的 App。"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.addEnglishApp(Bundle(url: url)?.bundleIdentifier)
        }
    }

    @Published public var updateStatusText: String = ""
    @Published public var availableUpdateURL: URL?
    public let appVersion: String = {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return b.map { "\(v) (\($0))" } ?? v
    }()

    public func checkForUpdates() {
        updateStatusText = "檢查中…"
        availableUpdateURL = nil
        UserDefaults.standard.set(Date(), forKey: MixduoSettings.lastUpdateCheckKey)
        Task { @MainActor in
            show(await UpdateChecker.check(feedURLText: MixduoSettings.updateFeedURL, currentVersion: MixduoSettings.currentVersion))
        }
    }

    public func autoCheckForUpdatesIfDue() {
        Task { @MainActor in
            if let result = await MixduoSettings.autoCheckIfDue() { show(result) }
        }
    }

    private func show(_ result: UpdateCheckResult) {
        switch result {
        case .upToDate: updateStatusText = "已是最新版本"
        case .available(let info):
            updateStatusText = "有新版本 \(info.version)"
            availableUpdateURL = info.downloadURL
        case .failed(let msg): updateStatusText = msg
        }
    }
    @Published public var totalEvaluations: Int = 0
    @Published public var cacheHits: Int = 0
    @Published public var aneInvocations: Int = 0
    @Published public var cacheCount: Int = 0

    // Real learned data from LocalHabitLearner (same file the input method writes).
    @Published public var habitualSentences: [LocalHabitLearner.HabitualSentenceRecord] = []
    @Published public var excludedWords: [String] = []
    /// Learned picks (reading, picked word, times) and English words (word, times), most used first.
    @Published public var learnedPicks: [(reading: String, word: String, count: Int)] = []
    @Published public var learnedEnglish: [(word: String, count: Int)] = []
    /// A failed save, shown on the 學習 page.
    @Published public var learningMessage: String = ""

    // Custom Phrase Manager state
    @Published public var customChineseList: [(reading: String, phrase: String)] = []
    @Published public var customEnglishList: [(word: String, frequency: Int)] = []
    @Published public var customSnippetsList: [(trigger: String, expansion: String)] = []
    /// Result of the last import, export or failed save, shown on the 詞彙 page.
    @Published public var vocabularyMessage: String = ""

    // Installation status
    @Published public var inputMethodStatus: InputMethodStatus = .notInstalled
    public var isInstalledInUserLibrary: Bool { inputMethodStatus != .notInstalled }
    @Published public var installFeedbackMessage: String = ""

    public init(
        engine: DualTrackEngine = DualTrackEngine(),
        habits: LocalHabitLearner? = nil,
        habitsURL: URL = LocalHabitLearner.defaultStorageURL(),
        floatingController: FloatingCandidateController = FloatingCandidateController(),
        shiftDetector: ShiftTapDetector = ShiftTapDetector(policy: .singleTapEitherShift),
        defaults: UserDefaults = .standard
    ) {
        self.engine = engine
        self.habits = habits ?? engine.habitLearner
        self.habitsURL = habitsURL
        self.floatingController = floatingController
        self.shiftDetector = shiftDetector
        self.hudState = floatingController.state
        self.defaults = defaults
        self.settings = MixduoSettings.load(from: defaults)
        settings.apply(to: engine, shiftDetector: shiftDetector, floatingController: floatingController)

        engine.customPhraseManager.registerEnglishWords(into: engine.englishTrie)
        refreshCustomLists()
        refreshHabits()
        refreshTelemetry()
        checkInstallationStatus()
        autoCheckForUpdatesIfDue()
        // The input menu, perhaps in another process, changes settings too: saving our older copy would undo that.
        settingsWatch = defaults.publisher(for: \.mixduoSettingsData).receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadSettings() }
        }
    }

    private func reloadSettings() {
        let saved = MixduoSettings.load(from: defaults)
        guard saved != settings else { return }
        isReloadingSettings = true  // writing it back could undo a newer change by the other process
        settings = saved
        isReloadingSettings = false
    }

    // MARK: - Learned Habits

    public func refreshHabits() {
        let learner = habits
        habitualSentences = learner.habitualSentences.values
            .filter { learner.isPromoted($0) }
            .sorted { $0.lastUsedTimestamp > $1.lastUsedTimestamp }
        excludedWords = learner.excludedWords.sorted()
        learnedPicks = learner.chinesePreferenceCounts
            .flatMap { reading, picks in picks.map { (reading: reading, word: $0.key, count: $0.value) } }
            .sorted { ($0.count, $1.word) > ($1.count, $0.word) }
        learnedEnglish = learner.englishUsageCounts.merging(learner.englishOverChinese, uniquingKeysWith: +)
            .map { (word: $0.key, count: $0.value) }
            .sorted { ($0.count, $1.word) > ($1.count, $0.word) }
    }

    /// Shows what the input method, which may be another process, learned since.
    public func reloadHabits() {
        if habits.reloadIfChanged(from: habitsURL) { syncSandbox() }
        refreshHabits()
    }

    /// 試打用的複本跟上（排除詞、清除、新學到的），試打期間學到的不保留。
    private func syncSandbox() {
        guard engine.habitLearner !== habits else { return }
        engine.habitLearner.copyContents(from: habits)
        engine.habitLearner.rememberHabitualSentences = settings.rememberHabitualSentences  // settings win over the copied flag
        engine.habitLearner.applyEnglishUsage(to: engine.englishTrie)
    }

    private func editHabits(clearing: Bool = false, _ change: () -> Void) {
        habits.reloadIfChanged(from: habitsURL)
        if clearing { habitsURL.removeDamagedCopy() }
        change()
        do {
            try habits.save(to: habitsURL)
            learningMessage = ""
        } catch {
            learningMessage = "儲存失敗，這次的修改可能不會保留：\(error.localizedDescription)"
        }
        syncSandbox()
        refreshHabits()
    }

    public func removeHabitualSentence(_ sentence: String) {
        editHabits { habits.removeHabitualSentence(sentence) }
    }

    public func clearAllHabitualSentences() {
        editHabits(clearing: true) { habits.clearAllHabitualSentences() }
    }

    public func clearSelectionMemory() {
        editHabits(clearing: true) { habits.clearSelectionMemory() }
    }

    public func forgetPick(reading: String, word: String) {
        editHabits { habits.forgetPick(reading: reading, candidate: word) }
    }

    public func forgetEnglishWord(_ word: String) {
        editHabits {
            habits.forgetEnglishWord(word)
            if engine.habitLearner === habits { habits.applyEnglishUsage(to: engine.englishTrie) }
        }
    }

    public func clearEnglishUsage() {
        editHabits(clearing: true) {
            habits.clearEnglishUsage()
            if engine.habitLearner === habits { habits.applyEnglishUsage(to: engine.englishTrie) }
        }
    }

    public func addExcludedWord(_ word: String) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        editHabits { habits.addExcludedWord(trimmed) }
    }

    public func removeExcludedWord(_ word: String) {
        editHabits { habits.removeExcludedWord(word) }
    }

    public func refreshTelemetry() {
        totalEvaluations = engine.lifecycleManager.totalEvaluations
        cacheHits = engine.lifecycleManager.cacheHits
        aneInvocations = engine.lifecycleManager.aneInvocations
        cacheCount = engine.lifecycleManager.cache.count
    }

    public func refreshCustomLists() {
        var zhItems: [(reading: String, phrase: String)] = []
        for (reading, phrases) in engine.customPhraseManager.chinesePhrases.sorted(by: { $0.key < $1.key }) {
            for phrase in phrases {
                zhItems.append((reading: reading, phrase: phrase))
            }
        }
        customChineseList = zhItems

        customEnglishList = engine.customPhraseManager.englishWords
            .map { (word: $0.key, frequency: $0.value) }
            .sorted { $0.frequency > $1.frequency }

        customSnippetsList = engine.customPhraseManager.snippets
            .map { (trigger: $0.key, expansion: $0.value) }
            .sorted { $0.trigger < $1.trigger }
    }

    // MARK: - Sandbox Key Handling

    public func processCharacter(_ char: Character, isShiftPressed: Bool = false, isCtrlPressed: Bool = false) {
        rawKeystrokeLog.append(char == " " ? "␣" : String(char))
        let action = engine.handleInput(char: char, isShiftPressed: isShiftPressed, isCtrlPressed: isCtrlPressed)
        applyEngineAction(action)
        refreshTelemetry()
    }

    /// An Option symbol (≠); false when the sentence does not take it.
    func processSymbol(_ text: String) -> Bool {
        guard let action = engine.insertSymbol(text) else { return false }
        applyEngineAction(action)
        return true
    }

    public func processLeftArrow(isShiftPressed: Bool = false) {
        if let action = engine.handleLeftArrow(isShiftPressed: isShiftPressed) {
            applyEngineAction(action)
            updateCursorOrSelectionBanner()
        }
    }

    public func processRightArrow(isShiftPressed: Bool = false) {
        if let action = engine.handleRightArrow(isShiftPressed: isShiftPressed) {
            applyEngineAction(action)
            updateCursorOrSelectionBanner()
        }
    }

    public func processDownArrow() {
        if let action = engine.handleDownArrow() {
            applyEngineAction(action)
            updateCursorOrSelectionBanner()
        }
    }

    public func processUpArrow() {
        if let action = engine.handleUpArrow() {
            applyEngineAction(action)
            updateCursorOrSelectionBanner()
        }
    }

    public func processEscape() {
        if let action = engine.handleEscape() {
            applyEngineAction(action)
            if engine.committedChineseSegments.isEmpty && engine.rawInputBuffer.isEmpty {
                statusBannerMessage = "已清空組字區。"
            } else {
                statusBannerMessage = "已關閉選字窗 / 清除未完成注音，保留組字區文字：「\(engine.committedChineseSegments.joined())」"
            }
        } else {
            clearSandbox()
        }
    }

    private func updateCursorOrSelectionBanner() {
        if let range = engine.selectionRange, range.upperBound <= engine.committedChineseSegments.count {
            let marked = engine.committedChineseSegments[range].joined()
            statusBannerMessage = "圈詞加詞模式：已框選「\(marked)」，按 Shift+Enter 加入個人詞庫（Enter 直接送出）"
        } else if engine.mode == .candidateSelecting, !engine.activeCandidates.isEmpty {
            let idx = engine.selectedCandidateIndex
            let pageIdx = engine.candidatePageIndex + 1
            let totalPages = max(1, engine.totalCandidatePages)
            let pageRel = engine.currentPageSelectedIndex + 1
            let chosen = engine.activeCandidates[idx]
            statusBannerMessage = "選字模式（第 \(pageIdx)/\(totalPages) 頁）：目前選取 [\(pageRel). \(chosen)]（按 1~9 選字、Space 換下一頁、Esc 返回組字）"
        } else if !engine.committedChineseSegments.isEmpty {
            let targetIdx = engine.cursorIndex > 0 ? min(engine.cursorIndex - 1, engine.committedChineseSegments.count - 1) : 0
            let targetChar = engine.committedChineseSegments[targetIdx]
            statusBannerMessage = "組字游標已移至「\(targetChar)」（位置 \(engine.cursorIndex)/\(engine.committedChineseSegments.count)）：按 ↓ 開啟該字選字窗，或按 Shift+←/→ 圈詞加詞。"
        }
    }

    public func processTab() {
        rawKeystrokeLog.append("⇥")
        if let action = engine.handleTab() {
            applyEngineAction(action)
        }
        refreshTelemetry()
    }

    public func processEnter(isShiftPressed: Bool = false, isCtrlPressed: Bool = false) {
        rawKeystrokeLog.append(isCtrlPressed ? "⌃⏎" : isShiftPressed ? "⇧⏎" : "⏎")
        if isCtrlPressed {
            if !isShiftPressed, let action = engine.handleBopomofoCommit() { applyEngineAction(action) }
        } else if isShiftPressed, engine.selectionRange != nil {
            engine.customPhraseManager.reloadIfChanged()
            if let action = engine.addSelectionAsPhrase(), let added = engine.lastAddedCustomPhrase {
                applyEngineAction(action)
                persistVocabulary()
                statusBannerMessage = "現場圈詞成功！已將「\(added)」加入個人詞庫，下次連打自動優先配詞。"
            }
        } else if let action = isShiftPressed ? engine.handleRawCommit() : engine.handleEnter() {
            applyEngineAction(action)
        }
        refreshTelemetry()
    }

    public func processBackspace() {
        if !rawKeystrokeLog.isEmpty {
            rawKeystrokeLog.removeLast()
        }
        if !engine.rawInputBuffer.isEmpty || !engine.committedChineseSegments.isEmpty {
            let action = engine.handleBackspace()
            applyEngineAction(action)
        } else if !committedCanvasText.isEmpty {
            committedCanvasText.removeLast()
        }
        refreshTelemetry()
    }

    public func clearSandbox() {
        engine.reset()
        _ = floatingController.applyCompositionUpdate(composingText: "")
        hudState = floatingController.state
        committedCanvasText = ""
        rawKeystrokeLog = ""
        statusBannerMessage = "已清空沙盒緩衝區（支援全台 5,401 常用繁體字與大千注音盲打）。"
    }

    public func selectCandidate(at index: Int) {
        guard engine.activeCandidates.indices.contains(index) else { return }
        let chosen = engine.activeCandidates[index]  // picking may replace the list
        guard let action = engine.selectCandidateByIndex(index, exitSelectingMode: true) else { return }
        _ = floatingController.applyCompositionUpdate(
            composingText: action.displayText,
            englishPrediction: action.englishPrediction,
            chineseCandidates: action.chineseCandidates,
            selectedCandidateIndex: engine.selectedCandidateIndex,
            aiReranked: hudState.aiRerankedBadgeVisible,
            symbolCategory: engine.symbolCategoryName
        )
        hudState = floatingController.state
        statusBannerMessage = "已手動選字：「\(chosen)」"
    }

    public func moveCandidateSelection(delta: Int) {
        guard let action = engine.moveCandidateSelection(delta: delta) else { return }
        _ = floatingController.applyCompositionUpdate(
            composingText: action.displayText,
            englishPrediction: action.englishPrediction,
            chineseCandidates: action.chineseCandidates,
            selectedCandidateIndex: engine.selectedCandidateIndex,
            aiReranked: hudState.aiRerankedBadgeVisible,
            symbolCategory: engine.symbolCategoryName
        )
        hudState = floatingController.state
        let idx = engine.selectedCandidateIndex
        let chosen = action.chineseCandidates[idx]
        statusBannerMessage = "選字模式：目前選取 [\(idx + 1). \(chosen)]（可繼續按方向鍵切換，或直接按數字鍵 1~9 選字）"
    }

    private func applyEngineAction(_ action: EngineAction) {
        switch action.type {
        case .passThrough:
            break
        case .commitText(let text):
            let text = floatingController.applyCommit(text: text).insertText ?? text
            committedCanvasText += text
            hudState = floatingController.state
            if action.aiReranked {
                statusBannerMessage = "已依前後文修正同音字並上屏：「\(text)」"
            } else {
                statusBannerMessage = "已上屏文字：「\(text)」"
            }
        case .updateComposition, .showCandidates:
            _ = floatingController.applyCompositionUpdate(
                composingText: action.displayText,
                englishPrediction: action.englishPrediction,
                chineseCandidates: action.chineseCandidates,
                selectedCandidateIndex: engine.selectedCandidateIndex,
                aiReranked: action.aiReranked,
                symbolCategory: engine.symbolCategoryName
            )
            hudState = floatingController.state
            if action.aiReranked {
                statusBannerMessage = "已依前後文選字。"
            }
        }
    }

    // MARK: - One-Click Scenario Simulations

    public func runScenarioAISelectZai() {
        clearSandbox()
        let sequence = "vu;3fu/ tj3y94cjo6286ji3"
        for ch in sequence {
            processCharacter(ch)
        }
        statusBannerMessage = "情境演示：`vu;3fu/ tj3y94cjo6286ji3` → 「想清楚再回答我」（依前後文，把「ㄗㄞˋ」選成「再」而不是「在」）"
    }

    public func runScenarioAISelectDai() {
        clearSandbox()
        let sequence = "tj ap6294ul4g3"
        for ch in sequence {
            processCharacter(ch)
        }
        statusBannerMessage = !settings.aiCorrection ? "「同音字修正」已關閉，「ㄉㄞˋ」不會依「鑰匙」改選。" : "情境演示：`tj ap6294ul4g3` → 「出門帶鑰匙」（依「鑰匙」，把「ㄉㄞˋ」選成「帶」）"
    }

    public func runScenarioEnglishTabCompletion() {
        clearSandbox()
        for ch in "deve" {
            processCharacter(ch)
        }
        processTab()
        statusBannerMessage = "情境演示：輸入 `deve` 即時預測 `development`，按下 `Tab` 一鍵補完並自動補空白！"
    }

    public func runScenarioSmartNumericDate() {
        clearSandbox()
        for ch in "5/4" {
            processCharacter(ch)
        }
        processEnter()
        committedCanvasText += " "
        for ch in "1930" {
            processCharacter(ch)
        }
        processEnter()
        statusBannerMessage = "情境演示：輸入 `5/4` 與 `1930` 自動識別為日期與數值，不會誤變成注音「ㄓㄥˋ」或「ㄅㄞˇ」！"
    }

    /// Types `keys` into a cleared sandbox, so example rows can replay real keystrokes.
    public func runScenarioKeys(_ keys: String, note: String) {
        clearSandbox()
        for ch in keys { processCharacter(ch) }
        statusBannerMessage = note
    }

    public func runScenarioInvertedBopomofo() {
        clearSandbox()
        for ch in "ij3" {
            processCharacter(ch)
        }
        statusBannerMessage = "情境演示：雙手打反輸入 `ij3`（先按韻母 ㄛ 再按介母 ㄨ），自動正規化重排為 `ㄨㄛˇ` → 「我」！"
    }

    // MARK: - Custom Phrase & Snippet Mutations

    public func addChinesePhrase(reading: String, phrase: String) {
        let trimmedReading = reading.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPhrase = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedReading.isEmpty, !trimmedPhrase.isEmpty else { return }
        engine.customPhraseManager.reloadIfChanged()
        engine.customPhraseManager.addCustomChinesePhrase(reading: trimmedReading, phrase: trimmedPhrase)
        persistVocabulary()
    }

    public func deleteChinesePhrase(reading: String, phrase: String) {
        engine.customPhraseManager.reloadIfChanged()
        var currentPhrases = engine.customPhraseManager.chinesePhrases
        if var list = currentPhrases[reading] {
            list.removeAll { $0 == phrase }
            if list.isEmpty {
                currentPhrases.removeValue(forKey: reading)
            } else {
                currentPhrases[reading] = list
            }
        }
        reloadCustomPhraseStore(
            chinesePhrases: currentPhrases,
            englishWords: engine.customPhraseManager.englishWords,
            snippets: engine.customPhraseManager.snippets
        )
    }

    public func addEnglishWord(word: String, frequency: Int) {
        let trimmed = word.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        engine.customPhraseManager.reloadIfChanged()
        engine.customPhraseManager.addCustomEnglishWord(trimmed, frequency: max(1, frequency), into: engine.englishTrie)
        persistVocabulary()
    }

    public func deleteEnglishWord(word: String) {
        engine.customPhraseManager.reloadIfChanged()
        var currentEnglish = engine.customPhraseManager.englishWords
        currentEnglish.removeValue(forKey: word)
        reloadCustomPhraseStore(
            chinesePhrases: engine.customPhraseManager.chinesePhrases,
            englishWords: currentEnglish,
            snippets: engine.customPhraseManager.snippets
        )
    }

    public func addSnippet(trigger: String, expansion: String) {
        let trimmedTrigger = trigger.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedExpansion = expansion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTrigger.isEmpty, !trimmedExpansion.isEmpty else { return }
        engine.customPhraseManager.reloadIfChanged()
        engine.customPhraseManager.addSnippet(trigger: trimmedTrigger, expansion: trimmedExpansion)
        persistVocabulary()
    }

    public func deleteSnippet(trigger: String) {
        engine.customPhraseManager.reloadIfChanged()
        var currentSnippets = engine.customPhraseManager.snippets
        currentSnippets.removeValue(forKey: trigger)
        reloadCustomPhraseStore(
            chinesePhrases: engine.customPhraseManager.chinesePhrases,
            englishWords: engine.customPhraseManager.englishWords,
            snippets: currentSnippets
        )
    }

    private func reloadCustomPhraseStore(
        chinesePhrases: [String: [String]],
        englishWords: [String: Int],
        snippets: [String: String]
    ) {
        struct MirrorStore: Codable {
            var chinesePhrases: [String: [String]]
            var englishWords: [String: Int]
            var snippets: [String: String]
        }
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mixduo_custom_\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        do {
            let data = try JSONEncoder().encode(
                MirrorStore(chinesePhrases: chinesePhrases, englishWords: englishWords, snippets: snippets)
            )
            try data.write(to: tempURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tempURL.path)
            try engine.customPhraseManager.load(from: tempURL)
            try engine.customPhraseManager.save(to: CustomPhraseManager.defaultFileURL)
            refreshCustomLists()
        } catch {
            vocabularyMessage = "更新詞庫時發生錯誤：\(error.localizedDescription)"
        }
    }

    private func persistVocabulary() {
        do {
            try engine.customPhraseManager.save(to: CustomPhraseManager.defaultFileURL)
        } catch {
            vocabularyMessage = "儲存詞庫失敗：\(error.localizedDescription)"
        }
        refreshCustomLists()
    }

    /// Phrases added while typing are saved by the input method, which may be another process.
    public func reloadVocabulary() {
        if engine.customPhraseManager.reloadIfChanged() {
            engine.customPhraseManager.registerEnglishWords(into: engine.englishTrie)
        }
        refreshCustomLists()
    }

    // The panels are sheets, not `runModal`, which would block typing when this runs in the input method.
    public func exportVocabulary() {
        guard let window = MixduoStudioWindowController.shared.window else { return }
        reloadVocabulary()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Mixduo 詞庫.json"
        panel.allowedContentTypes = [.json]
        panel.message = "檔案包含你的快捷文字，可能有地址等個人內容，請小心保管。"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            do {
                try self.engine.customPhraseManager.export(to: url)
                self.vocabularyMessage = "已匯出到「\(url.lastPathComponent)」。"
            } catch {
                self.vocabularyMessage = "匯出失敗：\(error.localizedDescription)"
            }
        }
    }

    public func importVocabulary() {
        guard let window = MixduoStudioWindowController.shared.window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "選擇從 Mixduo 匯出的詞庫。會加到現有詞庫，不會刪除或改掉你原有的內容。"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let url = panel.url else { return }
            self.reloadVocabulary()
            do {
                let result = try self.engine.customPhraseManager.importMerging(from: url)
                self.vocabularyMessage = "新增 \(result.added) 筆，\(result.alreadyPresent) 筆已經有了"
                    + (result.invalid > 0 ? "，\(result.invalid) 筆格式不符已略過。" : "。")
                self.engine.customPhraseManager.registerEnglishWords(into: self.engine.englishTrie)
                self.persistVocabulary()
            } catch CustomPhraseManager.ImportError.tooLarge {
                self.vocabularyMessage = "匯入失敗：檔案太大。"
            } catch CustomPhraseManager.ImportError.tooManyEntries {
                self.vocabularyMessage = "匯入失敗：合併後會超過 1 萬筆。"
            } catch CustomPhraseManager.ImportError.notAVocabularyFile {
                self.vocabularyMessage = "匯入失敗：這不是 Mixduo 匯出的詞庫檔。"
            } catch {
                self.vocabularyMessage = "匯入失敗：\(error.localizedDescription)"
            }
        }
    }

    // MARK: - Installation Check & Action

    public var userInputMethodsAppURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Input Methods", isDirectory: true)
            .appendingPathComponent("Mixduo.app", isDirectory: true)
    }

    nonisolated static let inputModeID = "com.mixduo.inputmethod.Mixduo.zhuyin"
    nonisolated static let inputMethodID = "com.mixduo.inputmethod.Mixduo"

    public func checkInstallationStatus() {
        guard FileManager.default.fileExists(atPath: userInputMethodsAppURL.path) else {
            inputMethodStatus = .notInstalled
            return
        }
        // The per-source "IsEnabled" property can claim true while the source is missing from the user's
        // input menu (e.g. the consent prompt was declined), so check membership in the enabled list instead.
        inputMethodStatus = Self.findInputSource(enabledOnly: true) != nil ? .ready : .installedNotEnabled
    }

    /// Filtering TISCreateInputSourceList by ID is unreliable (returns nothing at times), so scan and match manually.
    static func findInputSource(id: String = inputModeID, enabledOnly: Bool = false) -> TISInputSource? {
        let all = (TISCreateInputSourceList(nil, !enabledOnly)?.takeRetainedValue() as? [TISInputSource]) ?? []
        return all.first { source in
            guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return false }
            return (Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String) == id
        }
    }

    public func openKeyboardSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Registers the copied bundle with Text Input Sources so it appears in the input menu without logging out.
    private func registerAndEnableInputSource(at url: URL) -> String {
        guard TISRegisterInputSource(url as CFURL) == noErr else { return "\n無法自動登錄，請登出後再登入。" }
        // The parent input method must be enabled before its input mode can be.
        if let parent = Self.findInputSource(id: Self.inputMethodID) { TISEnableInputSource(parent) }
        guard let source = Self.findInputSource(), TISEnableInputSource(source) == noErr,
              Self.findInputSource(enabledOnly: true) != nil else {
            return "\n已登錄，請至「系統設定 > 鍵盤 > 輸入方式」手動加入「Mixduo」。"
        }
        checkInstallationStatus()
        return "\n已加入選單列輸入法，切換到「Mixduo」即可使用。"
    }

    public func installToUserInputMethods() {
        let fm = FileManager.default
        let targetURL = userInputMethodsAppURL
        let parentDir = targetURL.deletingLastPathComponent()

        do {
            try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

            // Only ever install from this running bundle, never from a path found elsewhere on disk.
            let bundleURL = Bundle.main.bundleURL
            if bundleURL.pathExtension == "app" && bundleURL.standardizedFileURL != targetURL.standardizedFileURL {
                // Copy beside the target first, then swap, so a failed copy never leaves the user without Mixduo.
                let staging = parentDir.appendingPathComponent(".Mixduo-\(UUID().uuidString).app", isDirectory: true)
                do {
                    try fm.copyItem(at: bundleURL, to: staging)
                    if fm.fileExists(atPath: targetURL.path) {
                        _ = try fm.replaceItemAt(targetURL, withItemAt: staging)
                    } else {
                        try fm.moveItem(at: staging, to: targetURL)
                    }
                } catch {
                    try? fm.removeItem(at: staging)  // never leave a half-copied .app beside the real one
                    throw error
                }
                checkInstallationStatus()
                installFeedbackMessage = "已安裝。"
                installFeedbackMessage += registerAndEnableInputSource(at: targetURL)
                return
            }

            checkInstallationStatus()
            if isInstalledInUserLibrary {
                installFeedbackMessage = "已經安裝過了。"
            } else {
                installFeedbackMessage = "找不到安裝來源，請從 Mixduo.app 開啟本視窗再安裝。"
            }
        } catch {
            installFeedbackMessage = "安裝發生錯誤：\(error.localizedDescription)"
        }
    }
}

// MARK: - AppKit Key Capture View for Sandbox

struct SandboxKeyCaptureTextView: NSViewRepresentable {
    @ObservedObject var viewModel: StudioViewModel

    func makeNSView(context: Context) -> SandboxInteractiveNSView {
        let view = SandboxInteractiveNSView()
        view.viewModel = viewModel
        return view
    }

    func updateNSView(_ nsView: SandboxInteractiveNSView, context: Context) {
        nsView.viewModel = viewModel
        nsView.needsDisplay = true
    }
}

@MainActor
final class SandboxInteractiveNSView: NSView {
    weak var viewModel: StudioViewModel?

    /// 實體大千鍵盤硬體 KeyCode 映射表：即使使用者當前的 macOS 系統輸入法停留在內建注音或開啟 Caps Lock，在沙盒內也能直接盲打所有大千注音與英文
    private static let hardwareDaQianKeyMap: [UInt16: Character] = [
        18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9", 29: "0", 27: "-",
        12: "q", 13: "w", 14: "e", 15: "r", 17: "t", 16: "y", 32: "u", 34: "i", 31: "o", 35: "p",
        0: "a", 1: "s", 2: "d", 3: "f", 5: "g", 4: "h", 38: "j", 40: "k", 37: "l", 41: ";",
        6: "z", 7: "x", 8: "c", 9: "v", 11: "b", 45: "n", 46: "m", 43: ",", 47: ".", 44: "/",
        49: " ", 50: "`", 33: "[", 30: "]", 39: "'", 42: "\\"
    ]

    private static let optionNumberRankMap: [UInt16: Int] = [
        18: 0, 19: 1, 20: 2, 21: 3, 23: 4, 22: 5, 26: 6, 28: 7, 25: 8
    ]

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self = self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        guard let vm = viewModel else {
            super.keyDown(with: event)
            return
        }

        let isOption = event.modifierFlags.contains(.option)
        let isShift = event.modifierFlags.contains(.shift)
        let isCtrl = event.modifierFlags.contains(.control)

        // Option + 1..9 直接選取當前頁第 1..9 個同音候選字
        if isOption, let pageRelIdx = Self.optionNumberRankMap[event.keyCode] {
            let globalIdx = vm.engine.candidatePageIndex * DualTrackEngine.candidatePageSize + pageRelIdx
            if vm.engine.activeCandidates.indices.contains(globalIdx) {
                vm.selectCandidate(at: globalIdx)
            } else if let symbol = event.characters {
                _ = vm.processSymbol(symbol)
            }
            needsDisplay = true
            return
        }
        if isOption, let symbol = event.characters, vm.processSymbol(symbol) {
            needsDisplay = true
            return
        }

        switch event.keyCode {
        case 48: // Tab
            vm.processTab()
        case 36, 76: // Return / Enter（Shift+Enter：圈選時加詞）
            vm.processEnter(isShiftPressed: isShift, isCtrlPressed: isCtrl && !isOption)
        case 51: // Backspace
            vm.processBackspace()
        case 53: // Escape (三段式階層 Esc)
            vm.processEscape()
        case 123: // Left Arrow (游標左移 / Shift+Left 圈詞 / 選字模式下上一個候選字)
            vm.processLeftArrow(isShiftPressed: isShift)
        case 124: // Right Arrow (游標右移 / Shift+Right 圈詞 / 選字模式下下一個候選字)
            vm.processRightArrow(isShiftPressed: isShift)
        case 125: // Down Arrow (開啟選字模式 / 下一個候選字)
            vm.processDownArrow()
        case 126: // Up Arrow (選字模式下上一個候選字)
            vm.processUpArrow()
        default:
            if event.keyCode == 50 && isShift {
                vm.processCharacter("~", isShiftPressed: true, isCtrlPressed: isCtrl)
            } else if isShift, !isCtrl, let ch = event.characters?.first, ch.isASCII, ch.isPunctuation || ch.isSymbol {
                vm.processCharacter(ch, isShiftPressed: true)  // > and not the . of the key map, as the input method gets it
            } else if let mapped = Self.hardwareDaQianKeyMap[event.keyCode] {
                vm.processCharacter(mapped, isShiftPressed: isShift, isCtrlPressed: isCtrl)
            } else if let ch = event.characters?.first {
                vm.processCharacter(ch, isShiftPressed: isShift, isCtrlPressed: isCtrl)
            }
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let vm = viewModel else { return }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4

        let committedAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .medium),
            .foregroundColor: NSColor.labelColor,
            .paragraphStyle: paragraph
        ]
        let composingAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .semibold),
            .foregroundColor: NSColor.systemIndigo,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .paragraphStyle: paragraph
        ]
        let placeholderAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14, weight: .regular),
            .foregroundColor: NSColor.placeholderTextColor,
            .paragraphStyle: paragraph
        ]

        let combined = NSMutableAttributedString()
        if vm.committedCanvasText.isEmpty && vm.hudState.composingText.isEmpty {
            combined.append(
                NSAttributedString(
                    string: "點這裡開始打字…",
                    attributes: placeholderAttrs
                )
            )
        } else {
            if !vm.committedCanvasText.isEmpty {
                combined.append(NSAttributedString(string: vm.committedCanvasText, attributes: committedAttrs))
            }
            if !vm.hudState.composingText.isEmpty {
                combined.append(NSAttributedString(string: vm.hudState.composingText, attributes: composingAttrs))
            }
        }

        let insetRect = bounds.insetBy(dx: 12, dy: 10)
        combined.draw(in: insetRect)
    }
}

// MARK: - Native NSWindowController Wrapper

@MainActor
public final class MixduoStudioWindowController: NSWindowController, NSWindowDelegate {
    public static let shared = MixduoStudioWindowController()

    public let viewModel: StudioViewModel

    public init() {
        // 試打用學習資料的複本，打字不會寫進使用者真正的學習資料；學習頁管理的是 .shared。
        let sandbox = LocalHabitLearner()
        sandbox.copyContents(from: .shared)
        let engine = DualTrackEngine(customPhraseManager: .shared, habitLearner: sandbox)
        viewModel = StudioViewModel(engine: engine, habits: .shared)
        let contentView = MixduoSettingsView(vm: viewModel)
        let hostingController = NSHostingController(rootView: contentView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Mixduo"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.contentViewController = hostingController
        window.setContentSize(NSSize(width: 820, height: 600))
        window.minSize = NSSize(width: 720, height: 520)
        window.center()
        window.isReleasedWhenClosed = false

        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func showStudioWindow(tab: StudioNavigationTab? = nil) {
        if let tab { viewModel.selectedTab = tab }
        NSApp.setActivationPolicy(.regular)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The installed input method runs all day: without this it would keep a Dock icon after its settings are closed.
    public func windowWillClose(_ notification: Notification) {
        if Bundle.main.bundlePath.contains("/Input Methods/") { NSApp.setActivationPolicy(.accessory) }
    }
}
