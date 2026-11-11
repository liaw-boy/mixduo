import Foundation

public enum BopomofoSymbolType {
    case initial    // 聲母: ㄅ-ㄙ
    case medial     // 介母: ㄧㄨㄩ
    case `final`    // 韻母: ㄚ-ㄦ
    case tone       // 聲調: ˉ ˊ ˇ ˋ ˙
}

public struct BopomofoKeyInfo {
    public let symbol: Character
    public let type: BopomofoSymbolType
}

public final class BopomofoParser: @unchecked Sendable {
    // DaQian (大千) Key to Bopomofo mapping
    public static let daqianMap: [Character: BopomofoKeyInfo] = [
        // Initials (聲母)
        "1": BopomofoKeyInfo(symbol: "ㄅ", type: .initial),
        "q": BopomofoKeyInfo(symbol: "ㄆ", type: .initial),
        "a": BopomofoKeyInfo(symbol: "ㄇ", type: .initial),
        "z": BopomofoKeyInfo(symbol: "ㄈ", type: .initial),
        "2": BopomofoKeyInfo(symbol: "ㄉ", type: .initial),
        "w": BopomofoKeyInfo(symbol: "ㄊ", type: .initial),
        "s": BopomofoKeyInfo(symbol: "ㄋ", type: .initial),
        "x": BopomofoKeyInfo(symbol: "ㄌ", type: .initial),
        "e": BopomofoKeyInfo(symbol: "ㄍ", type: .initial),
        "d": BopomofoKeyInfo(symbol: "ㄎ", type: .initial),
        "c": BopomofoKeyInfo(symbol: "ㄏ", type: .initial),
        "r": BopomofoKeyInfo(symbol: "ㄐ", type: .initial),
        "f": BopomofoKeyInfo(symbol: "ㄑ", type: .initial),
        "v": BopomofoKeyInfo(symbol: "ㄒ", type: .initial),
        "5": BopomofoKeyInfo(symbol: "ㄓ", type: .initial),
        "t": BopomofoKeyInfo(symbol: "ㄔ", type: .initial),
        "g": BopomofoKeyInfo(symbol: "ㄕ", type: .initial),
        "b": BopomofoKeyInfo(symbol: "ㄖ", type: .initial),
        "y": BopomofoKeyInfo(symbol: "ㄗ", type: .initial),
        "h": BopomofoKeyInfo(symbol: "ㄘ", type: .initial),
        "n": BopomofoKeyInfo(symbol: "ㄙ", type: .initial),

        // Medials (介母)
        "u": BopomofoKeyInfo(symbol: "ㄧ", type: .medial),
        "j": BopomofoKeyInfo(symbol: "ㄨ", type: .medial),
        "m": BopomofoKeyInfo(symbol: "ㄩ", type: .medial),

        // Finals (韻母)
        "8": BopomofoKeyInfo(symbol: "ㄚ", type: .final),
        "i": BopomofoKeyInfo(symbol: "ㄛ", type: .final),
        "k": BopomofoKeyInfo(symbol: "ㄜ", type: .final),
        ",": BopomofoKeyInfo(symbol: "ㄝ", type: .final),
        "9": BopomofoKeyInfo(symbol: "ㄞ", type: .final),
        "o": BopomofoKeyInfo(symbol: "ㄟ", type: .final),
        "l": BopomofoKeyInfo(symbol: "ㄠ", type: .final),
        ".": BopomofoKeyInfo(symbol: "ㄡ", type: .final),
        "0": BopomofoKeyInfo(symbol: "ㄢ", type: .final),
        "p": BopomofoKeyInfo(symbol: "ㄣ", type: .final),
        ";": BopomofoKeyInfo(symbol: "ㄤ", type: .final),
        "/": BopomofoKeyInfo(symbol: "ㄥ", type: .final),
        "-": BopomofoKeyInfo(symbol: "ㄦ", type: .final),

        // Tones (聲調)
        "6": BopomofoKeyInfo(symbol: "ˊ", type: .tone), // 二聲
        "3": BopomofoKeyInfo(symbol: "ˇ", type: .tone), // 三聲
        "4": BopomofoKeyInfo(symbol: "ˋ", type: .tone), // 四聲
        "7": BopomofoKeyInfo(symbol: "˙", type: .tone), // 輕聲
        " ": BopomofoKeyInfo(symbol: "ˉ", type: .tone)  // 一聲 (空白)
    ]

    public static func isToneKey(_ char: Character) -> Bool {
        return char == " " || char == "3" || char == "4" || char == "6" || char == "7"
    }

    public static func bopomofoSymbol(for char: Character) -> BopomofoKeyInfo? {
        return daqianMap[char]
    }

    // 內建台灣教育部常用國字標準字體表 (5,401 常用繁體字，涵蓋 1,228 個注音音節與高頻詞優先排序)
    private let lexicon: [String: [String]] = BuiltinTaiwanLexicon.syllableToCharacters
    private let phraseLexicon: [String: [String]] = BuiltinTaiwanLexicon.phrasesByReading

    /// Large frequency-ranked lexicon (McBopomofo data); the small built-in tables only fill gaps.
    private let store: LexiconStore?

    public init(store: LexiconStore? = LexiconStore.shared) {
        self.store = store
    }

    public func lookup(syllables: String) -> [String] {
        let builtin = lexicon[syllables] ?? []
        guard let store else { return builtin }
        return Self.merge(store.lookup(syllables).map(\.word), builtin)
    }

    public func lookupPhrases(readings: [String]) -> [String] {
        guard readings.count >= 2 else { return [] }
        let spacedKey = readings.joined(separator: " ")
        var builtin = phraseLexicon[spacedKey] ?? []
        if builtin.isEmpty {
            let joinedKey = readings.joined()
            builtin = phraseLexicon[joinedKey] ?? lexicon[joinedKey] ?? []
        }
        guard let store else { return builtin }
        return Self.merge(store.lookup(spacedKey).map(\.word), builtin)
    }

    /// Scored entries for composition. Words only present in the small built-in tables get a low score.
    public func scoredLookup(readings: [String]) -> [LexiconStore.Entry] {
        let key = readings.joined(separator: " ")
        let scored = store?.lookup(key) ?? []
        let builtin = readings.count == 1 ? (lexicon[key] ?? []) : lookupPhrasesBuiltinOnly(readings)
        var seen = Set(scored.map(\.word))
        let extras = builtin.filter { seen.insert($0).inserted }
            .map { LexiconStore.Entry(word: $0, score: SentenceComposer.builtinOnlyScore) }
        return scored + extras
    }

    private func lookupPhrasesBuiltinOnly(_ readings: [String]) -> [String] {
        if let matches = phraseLexicon[readings.joined(separator: " ")], !matches.isEmpty { return matches }
        return phraseLexicon[readings.joined()] ?? []
    }

    private static func merge(_ primary: [String], _ extra: [String]) -> [String] {
        guard !extra.isEmpty else { return primary }
        var seen = Set(primary)
        return primary + extra.filter { seen.insert($0).inserted }
    }
}
