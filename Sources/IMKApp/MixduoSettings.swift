import Foundation
import MixduoEngine

/// User preferences shared by the settings window and the input method process (via UserDefaults).
public struct MixduoSettings: Codable, Equatable {
    public var shiftTogglePolicy: ShiftTogglePolicy = .singleTapEitherShift
    /// Extra keys that switch 中/英, besides the Shift gesture in `shiftTogglePolicy`.
    public var toggleOnCapsLock = false
    public var toggleOnControlSpace = false
    public var autoSpaceAfterEnglish = true
    public var smartNumericDisambiguation = true
    public var autoFixInvertedBopomofo = true
    public var autoRecoverTypos = true
    public var singleIAsEnglish = false
    public var autoPairBrackets = false
    public var spaceOpensCandidates = false
    public var homeRowSelectionKeys = false
    public var enableDeveloperTerms = false
    public var aiCorrection = true
    public var rememberHabitualSentences = true
    public var floatingCompositionInBrowsers = true
    public var autoCheckUpdates = true
    public var candidateTextSize: CandidateTextSize = .standard
    public var candidateLayout: CandidateLayout = .horizontal
    /// Go back to the mode last chosen in each app (`AppInputMode`).
    public var rememberModePerApp = false
    /// Bundle identifiers of apps that start in pure English.
    public var englishApps: [String] = []
    public var simplifiedOutput = false
    public var halfWidthPunctuation = false
    public var symbolShortcuts = true

    public init() {}

    // Tolerant decoding: a field that is missing, or holds a value this version does not know, keeps its default
    // instead of resetting everything.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ field: inout T) {
            if let value = try? c.decodeIfPresent(T.self, forKey: key) { field = value }
        }
        read(.shiftTogglePolicy, &shiftTogglePolicy)
        read(.toggleOnCapsLock, &toggleOnCapsLock)
        read(.toggleOnControlSpace, &toggleOnControlSpace)
        read(.autoSpaceAfterEnglish, &autoSpaceAfterEnglish)
        read(.smartNumericDisambiguation, &smartNumericDisambiguation)
        read(.autoFixInvertedBopomofo, &autoFixInvertedBopomofo)
        read(.autoRecoverTypos, &autoRecoverTypos)
        read(.singleIAsEnglish, &singleIAsEnglish)
        read(.autoPairBrackets, &autoPairBrackets)
        read(.spaceOpensCandidates, &spaceOpensCandidates)
        read(.homeRowSelectionKeys, &homeRowSelectionKeys)
        read(.enableDeveloperTerms, &enableDeveloperTerms)
        read(.aiCorrection, &aiCorrection)
        read(.rememberHabitualSentences, &rememberHabitualSentences)
        read(.floatingCompositionInBrowsers, &floatingCompositionInBrowsers)
        read(.autoCheckUpdates, &autoCheckUpdates)
        read(.candidateTextSize, &candidateTextSize)
        read(.candidateLayout, &candidateLayout)
        read(.rememberModePerApp, &rememberModePerApp)
        read(.englishApps, &englishApps)
        read(.simplifiedOutput, &simplifiedOutput)
        read(.halfWidthPunctuation, &halfWidthPunctuation)
        read(.symbolShortcuts, &symbolShortcuts)
        englishApps = AppInputMode.cleaned(englishApps)
    }

    /// Update feed from Info.plist (`MixduoUpdateFeedURL`), kept out of code so forks can point elsewhere.
    public static var updateFeedURL: String {
        Bundle.main.object(forInfoDictionaryKey: "MixduoUpdateFeedURL") as? String ?? ""
    }
    public static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
    static let lastUpdateCheckKey = "MixduoLastUpdateCheck"

    /// Runs a check if auto-check is on and a day has passed; records the attempt time.
    public static func autoCheckIfDue(defaults: UserDefaults = .standard) async -> UpdateCheckResult? {
        guard load(from: defaults).autoCheckUpdates,
              UpdateChecker.isAutoCheckDue(last: defaults.object(forKey: lastUpdateCheckKey) as? Date) else { return nil }
        defaults.set(Date(), forKey: lastUpdateCheckKey)
        return await UpdateChecker.check(feedURLText: updateFeedURL, currentVersion: currentVersion)
    }

    static let defaultsKey = "MixduoSettings"
    static let browserBundleIDs: Set<String> = [
        "com.google.Chrome", "company.thebrowser.Browser", "com.brave.Browser", "com.microsoft.edgemac",
    ]

    /// Missing or corrupt data falls back to defaults rather than failing.
    public static func load(from defaults: UserDefaults = .standard) -> MixduoSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let s = try? JSONDecoder().decode(MixduoSettings.self, from: data) else { return MixduoSettings() }
        return s
    }

    public func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
        if !rememberModePerApp { defaults.removeObject(forKey: AppInputMode.defaultsKey) }  // switched off: keep no list of apps
    }

    /// Changes one setting outside the settings window, starting from what is saved now.
    static func update(in defaults: UserDefaults = .standard, _ change: (inout MixduoSettings) -> Void) -> MixduoSettings {
        var settings = load(from: defaults)
        change(&settings)
        settings.save(to: defaults)
        return settings
    }

    public func apply(to engine: DualTrackEngine, shiftDetector: ShiftTapDetector, floatingController: FloatingCandidateController) {
        engine.autoSpaceAfterEnglish = autoSpaceAfterEnglish
        engine.smartNumericDisambiguation = smartNumericDisambiguation
        engine.autoFixInvertedBopomofo = autoFixInvertedBopomofo
        engine.autoRecoverTyposAndOmissions = autoRecoverTypos
        engine.singleIAsEnglish = singleIAsEnglish
        engine.autoPairBrackets = autoPairBrackets
        engine.spaceOpensCandidates = spaceOpensCandidates
        engine.useHomeRowSelectionKeys = homeRowSelectionKeys
        engine.halfWidthPunctuation = halfWidthPunctuation
        engine.symbolShortcuts = symbolShortcuts
        engine.enableDeveloperTerms = enableDeveloperTerms
        engine.aiReranker.isEnabled = aiCorrection
        if aiCorrection { engine.lifecycleManager.enable() } else { engine.lifecycleManager.disable() }
        engine.habitLearner.rememberHabitualSentences = rememberHabitualSentences
        shiftDetector.policy = shiftTogglePolicy
        floatingController.simplifiedOutput = simplifiedOutput
        floatingController.style.textSize = candidateTextSize
        floatingController.style.layout = candidateLayout
        floatingController.style.homeRowKeys = homeRowSelectionKeys
        floatingController.floatingCompositionBundleIdentifiers = floatingCompositionInBrowsers ? Self.browserBundleIDs : []
    }
}

extension UserDefaults {
    /// Observable under `MixduoSettings.defaultsKey`; also reports changes saved by another process.
    @objc(MixduoSettings) dynamic var mixduoSettingsData: Data? { data(forKey: MixduoSettings.defaultsKey) }
}
