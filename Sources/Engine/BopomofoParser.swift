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

    public init() {}

    public func lookup(syllables: String) -> [String] {
        return lexicon[syllables] ?? []
    }

    public func lookupPhrases(readings: [String]) -> [String] {
        guard readings.count >= 2 else { return [] }
        let spacedKey = readings.joined(separator: " ")
        if let matches = phraseLexicon[spacedKey], !matches.isEmpty {
            return matches
        }
        let joinedKey = readings.joined()
        return phraseLexicon[joinedKey] ?? lexicon[joinedKey] ?? []
    }
}
