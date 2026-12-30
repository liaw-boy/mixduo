import Foundation

/// Which mode an app starts in. Only bundle identifiers and the mode are stored, never anything typed.
enum AppInputMode {
    /// Apart from `MixduoSettings`: the input method writes this while typing, and the settings window saves its settings whole.
    static let defaultsKey = "MixduoAppModes"

    /// true: pure English, false: mixed, nil: leave the mode alone. `wasListed`: the app was already on the
    /// English list when this client was last active, so the list must not override what the user switched to since.
    static func startsInEnglish(bundleID: String?, settings: MixduoSettings, wasListed: Bool, defaults: UserDefaults = .standard) -> Bool? {
        guard let bundleID else { return nil }
        if settings.rememberModePerApp, let remembered = defaults.dictionary(forKey: defaultsKey)?[bundleID] as? Bool { return remembered }
        return !wasListed && settings.englishApps.contains(bundleID) ? true : nil
    }

    /// Call only when the user switches: a mode set by `startsInEnglish` is not a choice to remember.
    /// Reads the saved setting, not a controller's older copy: switching it off must leave no list of apps behind.
    static func remember(english: Bool, bundleID: String?, defaults: UserDefaults = .standard) {
        guard MixduoSettings.load(from: defaults).rememberModePerApp, let bundleID = bundleID.flatMap(validBundleID) else { return }
        var modes = defaults.dictionary(forKey: defaultsKey) ?? [:]
        modes[bundleID] = english
        defaults.set(modes, forKey: defaultsKey)
    }

    static func forget(bundleID: String, defaults: UserDefaults = .standard) {
        guard var modes = defaults.dictionary(forKey: defaultsKey), modes.removeValue(forKey: bundleID) != nil else { return }
        defaults.set(modes, forKey: defaultsKey)
    }

    static func validBundleID(_ text: String) -> String? {
        let id = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = id.unicodeScalars.allSatisfy { $0.isASCII && ($0.properties.isAlphabetic || ("0"..."9").contains($0) || "-_.".unicodeScalars.contains($0)) }
        return allowed && id.contains(".") && id.count <= 155 ? id : nil
    }

    static func cleaned(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.compactMap(validBundleID).filter { seen.insert($0).inserted }
    }

    /// Apps where English is the usual choice, offered (not added) in the settings.
    static let suggestions: [(name: String, bundleID: String)] = [
        ("終端機", "com.apple.Terminal"), ("iTerm2", "com.googlecode.iterm2"),
        ("VS Code", "com.microsoft.VSCode"), ("Xcode", "com.apple.dt.Xcode"),
    ]
}
