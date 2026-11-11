import Foundation

public enum InvertedBopomofoSorter {
    private static let initials: Set<Character> = [
        "ㄅ", "ㄆ", "ㄇ", "ㄈ", "ㄉ", "ㄊ", "ㄋ", "ㄌ",
        "ㄍ", "ㄎ", "ㄏ", "ㄐ", "ㄑ", "ㄒ",
        "ㄓ", "ㄔ", "ㄕ", "ㄖ", "ㄗ", "ㄘ", "ㄙ"
    ]

    private static let medials: Set<Character> = [
        "ㄧ", "ㄨ", "ㄩ"
    ]

    private static let finals: Set<Character> = [
        "ㄚ", "ㄛ", "ㄜ", "ㄝ", "ㄞ", "ㄟ", "ㄠ", "ㄡ",
        "ㄢ", "ㄣ", "ㄤ", "ㄥ", "ㄦ"
    ]

    private static let tones: Set<Character> = [
        "ˉ", "ˊ", "ˇ", "ˋ", "˙"
    ]

    public static func symbolRank(_ symbol: Character) -> Int? {
        if initials.contains(symbol) { return 0 }
        if medials.contains(symbol) { return 1 }
        if finals.contains(symbol) { return 2 }
        if tones.contains(symbol) { return 3 }
        return nil
    }

    public static func normalizeSyllable(_ rawSymbols: String) -> String {
        var initialBucket: [Character] = []
        var medialBucket: [Character] = []
        var finalBucket: [Character] = []
        var toneBucket: [Character] = []
        var otherBucket: [Character] = []

        for ch in rawSymbols {
            switch symbolRank(ch) {
            case 0:
                initialBucket.append(ch)
            case 1:
                medialBucket.append(ch)
            case 2:
                finalBucket.append(ch)
            case 3:
                toneBucket.append(ch)
            default:
                otherBucket.append(ch)
            }
        }

        return String(initialBucket + medialBucket + finalBucket + toneBucket + otherBucket)
    }

    public static func normalizeDaQianKeystrokes(_ keys: String) -> String {
        var result = ""
        var currentPhonemes = ""

        for key in keys.lowercased() {
            guard let info = BopomofoParser.bopomofoSymbol(for: key) else {
                continue
            }
            if info.type == .tone {
                let normalizedPhonemes = normalizeSyllable(currentPhonemes)
                let toneSuffix = (key == " ") ? "" : String(info.symbol)
                result += normalizedPhonemes + toneSuffix
                currentPhonemes = ""
            } else {
                currentPhonemes.append(info.symbol)
            }
        }

        if !currentPhonemes.isEmpty {
            result += normalizeSyllable(currentPhonemes)
        }

        return result
    }
}
