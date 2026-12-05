import Foundation

/// 注音快打漏字、簡拼、台灣國語模糊音與鄰近鍵誤觸自動補強引擎
public enum BopomofoTypoRecovery: Sendable {
    private static let toneSet: Set<Character> = ["ˉ", "ˊ", "ˇ", "ˋ", "˙"]
    private static let palatalInitials: Set<Character> = ["ㄐ", "ㄑ", "ㄒ"]
    private static let medials: Set<Character> = ["ㄧ", "ㄨ", "ㄩ"]
    private static let openFinalsNeedingMedialAfterPalatal: Set<Character> = [
        "ㄚ", "ㄛ", "ㄜ", "ㄝ", "ㄞ", "ㄠ", "ㄢ", "ㄣ", "ㄤ", "ㄥ"
    ]
    private static let initialsSupportingMedialU: Set<Character> = [
        "ㄉ", "ㄊ", "ㄋ", "ㄌ", "ㄍ", "ㄎ", "ㄏ",
        "ㄓ", "ㄔ", "ㄕ", "ㄖ", "ㄗ", "ㄘ", "ㄙ"
    ]
    private static let finalsFrequentlyMissingU: Set<Character> = ["ㄟ", "ㄢ"]

    private static let abbreviatedPhonemeMap: [String: String] = [
        "ㄋ": "ㄋㄧ",
        "ㄏ": "ㄏㄠ",
        "ㄨ": "ㄨㄛ",
        "ㄇ": "ㄇㄚ",
        "ㄉ": "ㄉㄜ",
        "ㄊ": "ㄊㄚ",
        "ㄌ": "ㄌㄜ",
        "ㄍ": "ㄍㄜ",
        "ㄎ": "ㄎㄜ",
        "ㄗ": "ㄗㄞ",
        "ㄓ": "ㄓㄜ"
    ]

    private static let fuzzyInitialPairs: [Character: [String]] = [
        "ㄓ": ["ㄗ"], "ㄗ": ["ㄓ"],
        "ㄔ": ["ㄘ"], "ㄘ": ["ㄔ"],
        "ㄕ": ["ㄙ"], "ㄙ": ["ㄕ"],
        "ㄋ": ["ㄌ"], "ㄌ": ["ㄋ"],
        "ㄈ": ["ㄏ"], "ㄏ": ["ㄈ"]
    ]

    private static let fuzzyFinalPairs: [Character: [String]] = [
        "ㄣ": ["ㄥ"], "ㄥ": ["ㄣ"],
        "ㄢ": ["ㄤ"], "ㄤ": ["ㄢ"]
    ]

    /// 大千鍵盤 QWERTY 鄰近按鍵映射（處理手指偏移誤觸）
    private static let adjacentDaQianKeys: [Character: [Character]] = [
        "1": ["2", "q"],
        "2": ["1", "3", "w", "q"],
        "5": ["t", "g"],
        "8": ["9", "i", "u"],
        "9": ["8", "0", "o", "i"],
        "0": ["9", "-", "p", "o"],
        "-": ["0", "p"],
        "q": ["1", "w", "a"],
        "w": ["2", "q", "e", "s"],
        "e": ["w", "r", "d"],
        "r": ["e", "t", "f"],
        "t": ["5", "r", "y", "g"],
        "y": ["t", "u", "h"],
        "u": ["y", "i", "j"],
        "i": ["u", "o", "k", "8"],
        "o": ["i", "p", "l", "9"],
        "p": ["o", "0", ";"],
        "a": ["q", "s", "z"],
        "s": ["w", "a", "d", "x"],
        "d": ["e", "s", "f", "c"],
        "f": ["r", "d", "g", "v"],
        "g": ["t", "f", "h", "b"],
        "h": ["y", "g", "j", "n"],
        "j": ["u", "h", "k", "m"],
        "k": ["i", "j", "l", ","],
        "l": ["o", "k", ";", "."],
        ";": ["p", "l", "/"],
        "z": ["a", "x"],
        "x": ["s", "z", "c"],
        "c": ["d", "x", "v"],
        "v": ["f", "c", "b"],
        "b": ["g", "v", "n"],
        "n": ["h", "b", "m"],
        "m": ["j", "n", ","],
        ",": ["k", "m", "."],
        ".": ["l", ",", "/"],
        "/": [";", "."]
    ]

    public static func splitTone(_ syllableWithTone: String) -> (base: String, tone: String) {
        guard let last = syllableWithTone.last, toneSet.contains(last) else {
            return (syllableWithTone, "")
        }
        let base = String(syllableWithTone.dropLast())
        let tone = (last == "ˉ") ? "" : String(last)
        return (base, tone)
    }

    /// 1. 漏打介母 (ㄧ/ㄨ/ㄩ) 與單聲母簡拼自動推論
    public static func recoverMissingPhonemes(_ syllableWithTone: String) -> [String] {
        let (base, tone) = splitTone(syllableWithTone)
        guard !base.isEmpty else { return [] }

        var recovered: [String] = []
        let chars = Array(base)

        // Rule 1A: ㄐ / ㄑ / ㄒ 後方直接接開口韻母，漏打介母 ㄧ 或 ㄩ (如 ㄒㄤˇ -> ㄒㄧㄤˇ、ㄒㄝˊ -> ㄒㄩㄝˊ / ㄒㄧㄝˊ、ㄐㄚ -> ㄐㄧㄚ)
        if chars.count == 2,
           palatalInitials.contains(chars[0]),
           !medials.contains(chars[1]),
           openFinalsNeedingMedialAfterPalatal.contains(chars[1]) {
            if chars[1] == "ㄝ" {
                recovered.append("\(chars[0])ㄩ\(chars[1])\(tone)")
                recovered.append("\(chars[0])ㄧ\(chars[1])\(tone)")
            } else {
                recovered.append("\(chars[0])ㄧ\(chars[1])\(tone)")
                recovered.append("\(chars[0])ㄩ\(chars[1])\(tone)")
            }
        }

        // Rule 1B: 舌尖/舌根聲母後方直接接 ㄟ / ㄢ / ㄣ，漏打介母 ㄨ (如 ㄉㄟˋ -> ㄉㄨㄟˋ、ㄏㄟˊ -> ㄏㄨㄟˊ、ㄙㄢˋ -> ㄙㄨㄢˋ)
        if chars.count == 2,
           initialsSupportingMedialU.contains(chars[0]),
           finalsFrequentlyMissingU.contains(chars[1]) {
            recovered.append("\(chars[0])ㄨ\(chars[1])\(tone)")
        }

        // Rule 1C: 只打單一聲母或介母加聲調的快打簡拼 (如 ㄋˇ -> ㄋㄧˇ「你」、ㄏˇ -> ㄏㄠˇ「好」、ㄨˇ -> ㄨㄛˇ「我」)
        if chars.count == 1, let expandedBase = abbreviatedPhonemeMap[base] {
            recovered.append(expandedBase + tone)
        }

        return recovered
    }

    /// 2. 台灣國語常見模糊音雙向容錯 (ㄣ<->ㄥ, ㄢ<->ㄤ, ㄓ<->ㄗ, ㄔ<->ㄘ, ㄕ<->ㄙ, ㄋ<->ㄌ, ㄈ<->ㄏ)
    public static func expandFuzzySyllables(_ syllableWithTone: String) -> [String] {
        let (base, tone) = splitTone(syllableWithTone)
        guard !base.isEmpty else { return [] }

        let chars = Array(base)
        var results: [String] = []

        // 聲母模糊音替換 (如 ㄙˋ -> ㄕˋ, ㄗㄣ -> ㄓㄣ, ㄗㄥˇ -> ㄓㄥˇ)
        if let firstChar = chars.first, let altInitials = fuzzyInitialPairs[firstChar] {
            let suffix = String(chars.dropFirst())
            for altInitial in altInitials {
                results.append(String(altInitial) + suffix + tone)
            }
        }

        // 韻母模糊音替換 (如 ㄑㄧㄣ -> ㄑㄧㄥ)
        if let lastChar = chars.last, let altFinals = fuzzyFinalPairs[lastChar] {
            let prefix = String(chars.dropLast())
            for altFinal in altFinals {
                results.append(prefix + String(altFinal) + tone)
            }
        }

        // 聲母 + 韻母同時模糊 (如 ㄗㄥ -> ㄓㄣ)
        if chars.count >= 2,
           let firstChar = chars.first,
           let lastChar = chars.last,
           let altInitials = fuzzyInitialPairs[firstChar],
           let altFinals = fuzzyFinalPairs[lastChar] {
            let middle = String(chars.dropFirst().dropLast())
            for altI in altInitials {
                for altF in altFinals {
                    results.append(String(altI) + middle + String(altF) + tone)
                }
            }
        }

        return results
    }

    /// 3. 大千鍵盤鄰近鍵位誤觸修復 (例如想打 su3「ㄋㄧˇ」誤按成鄰鍵 si3「ㄋㄛˇ」)
    public static func recoverAdjacentKeyTypo(rawKeys: String, parser: BopomofoParser) -> (candidates: [String], recoveredSyllable: String)? {
        let lowerKeys = Array(rawKeys.lowercased())
        guard !lowerKeys.isEmpty else { return nil }

        for idx in lowerKeys.indices.reversed() {
            let originalKey = lowerKeys[idx]
            if BopomofoParser.isToneKey(originalKey) { continue }
            guard let neighbors = adjacentDaQianKeys[originalKey] else { continue }

            for neighbor in neighbors {
                var mutated = lowerKeys
                mutated[idx] = neighbor
                let candidateSyllable = InvertedBopomofoSorter.normalizeDaQianKeystrokes(String(mutated))
                let hits = parser.lookup(syllables: candidateSyllable)
                if !hits.isEmpty {
                    return (hits, candidateSyllable)
                }
            }
        }
        return nil
    }

    /// 3b. 多按了一個鍵（含同一鍵連按兩次）：逐一刪掉一個非聲調鍵，找出第一個能組成合法音節的結果
    public static func recoverExtraKey(rawKeys: String, parser: BopomofoParser) -> (candidates: [String], recoveredSyllable: String)? {
        let lowerKeys = Array(rawKeys.lowercased())
        for idx in lowerKeys.indices.reversed() {
            if BopomofoParser.isToneKey(lowerKeys[idx]) { continue }
            var trimmed = lowerKeys
            trimmed.remove(at: idx)
            guard !trimmed.isEmpty else { continue }
            let candidateSyllable = InvertedBopomofoSorter.normalizeDaQianKeystrokes(String(trimmed))
            let hits = parser.lookup(syllables: candidateSyllable)
            if !hits.isEmpty { return (hits, candidateSyllable) }
        }
        return nil
    }

    /// 4. 綜合容錯查詢管線：精確匹配 -> 漏打介母/簡拼補齊 -> 台灣模糊音 -> 鄰近鍵位誤觸 -> 多按一鍵
    public static func lookupWithRecovery(
        syllable: String,
        rawKeys: String = "",
        parser: BopomofoParser
    ) -> (candidates: [String], recoveredSyllable: String, wasRecovered: Bool) {
        let exact = parser.lookup(syllables: syllable)
        if !exact.isEmpty {
            return (exact, syllable, false)
        }

        // Stage 1: 漏打介母或簡拼
        for candidateSyllable in recoverMissingPhonemes(syllable) {
            let hits = parser.lookup(syllables: candidateSyllable)
            if !hits.isEmpty {
                return (hits, candidateSyllable, true)
            }
        }

        // Stage 2: 台灣國語模糊音容錯
        for fuzzySyllable in expandFuzzySyllables(syllable) {
            let hits = parser.lookup(syllables: fuzzySyllable)
            if !hits.isEmpty {
                return (hits, fuzzySyllable, true)
            }
            // 若模糊音同時漏打介母 (例如 ㄒㄢˇ -> ㄒㄤˇ -> ㄒㄧㄤˇ)
            for nested in recoverMissingPhonemes(fuzzySyllable) {
                let nestedHits = parser.lookup(syllables: nested)
                if !nestedHits.isEmpty {
                    return (nestedHits, nested, true)
                }
            }
        }

        // Stage 3: 實體鍵盤鄰近鍵誤觸容錯
        if !rawKeys.isEmpty, let adjacentMatch = recoverAdjacentKeyTypo(rawKeys: rawKeys, parser: parser) {
            return (adjacentMatch.candidates, adjacentMatch.recoveredSyllable, true)
        }

        // Stage 4: 多按了一個鍵
        if !rawKeys.isEmpty, let extraMatch = recoverExtraKey(rawKeys: rawKeys, parser: parser) {
            return (extraMatch.candidates, extraMatch.recoveredSyllable, true)
        }

        return ([], syllable, false)
    }
}
