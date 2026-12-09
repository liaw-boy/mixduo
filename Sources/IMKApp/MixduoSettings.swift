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

    public init() {}

    // Tolerant decoding: a field missing from older saved data keeps its default instead of resetting everything.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MixduoSettings()
        shiftTogglePolicy = try c.decodeIfPresent(ShiftTogglePolicy.self, forKey: .shiftTogglePolicy) ?? d.shiftTogglePolicy
        toggleOnCapsLock = try c.decodeIfPresent(Bool.self, forKey: .toggleOnCapsLock) ?? d.toggleOnCapsLock
        toggleOnControlSpace = try c.decodeIfPresent(Bool.self, forKey: .toggleOnControlSpace) ?? d.toggleOnControlSpace
        autoSpaceAfterEnglish = try c.decodeIfPresent(Bool.self, forKey: .autoSpaceAfterEnglish) ?? d.autoSpaceAfterEnglish
        smartNumericDisambiguation = try c.decodeIfPresent(Bool.self, forKey: .smartNumericDisambiguation) ?? d.smartNumericDisambiguation
        autoFixInvertedBopomofo = try c.decodeIfPresent(Bool.self, forKey: .autoFixInvertedBopomofo) ?? d.autoFixInvertedBopomofo
        autoRecoverTypos = try c.decodeIfPresent(Bool.self, forKey: .autoRecoverTypos) ?? d.autoRecoverTypos
        singleIAsEnglish = try c.decodeIfPresent(Bool.self, forKey: .singleIAsEnglish) ?? d.singleIAsEnglish
        autoPairBrackets = try c.decodeIfPresent(Bool.self, forKey: .autoPairBrackets) ?? d.autoPairBrackets
        spaceOpensCandidates = try c.decodeIfPresent(Bool.self, forKey: .spaceOpensCandidates) ?? d.spaceOpensCandidates
        homeRowSelectionKeys = try c.decodeIfPresent(Bool.self, forKey: .homeRowSelectionKeys) ?? d.homeRowSelectionKeys
        enableDeveloperTerms = try c.decodeIfPresent(Bool.self, forKey: .enableDeveloperTerms) ?? d.enableDeveloperTerms
        aiCorrection = try c.decodeIfPresent(Bool.self, forKey: .aiCorrection) ?? d.aiCorrection
        rememberHabitualSentences = try c.decodeIfPresent(Bool.self, forKey: .rememberHabitualSentences) ?? d.rememberHabitualSentences
        floatingCompositionInBrowsers = try c.decodeIfPresent(Bool.self, forKey: .floatingCompositionInBrowsers) ?? d.floatingCompositionInBrowsers
        autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? d.autoCheckUpdates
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
        engine.enableDeveloperTerms = enableDeveloperTerms
        engine.aiReranker.isEnabled = aiCorrection
        if aiCorrection { engine.lifecycleManager.enable() } else { engine.lifecycleManager.disable() }
        engine.habitLearner.rememberHabitualSentences = rememberHabitualSentences
        shiftDetector.policy = shiftTogglePolicy
        floatingController.floatingCompositionBundleIdentifiers = floatingCompositionInBrowsers ? Self.browserBundleIDs : []
    }
}
