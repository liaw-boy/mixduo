import Foundation

public enum PunctuationAndSymbolTable: Sendable {
    /// Curated list of 27 high-frequency Taiwan full-width punctuation & symbols for multi-page candidate selection (1~9, Space to flip pages).
    public static let symbolPaletteCandidates: [String] = [
        "，", "。", "、", "；", "：", "？", "！", "「」", "『』",
        "（）", "……", "—", "～", "・", "《》", "〈〉", "【】", "±",
        "×", "÷", "→", "←", "↑", "↓", "★", "☆", "✓"
    ]

    /// Resolves Chinese full-width punctuation from input key and modifier states.
    /// - Parameters:
    ///   - char: The input character.
    ///   - isShiftPressed: Whether Shift modifier key is pressed.
    ///   - isCtrlPressed: Whether Control modifier key is pressed.
    ///   - hasPrecedingChineseContext: Whether the preceding text buffer has Chinese context.
    /// - Returns: A tuple of full-width punctuation text and whether sentence auto-commit should trigger, or nil if not a punctuation.
    public static func resolveChinesePunctuation(
        char: Character,
        isShiftPressed: Bool = false,
        isCtrlPressed: Bool = false,
        hasPrecedingChineseContext: Bool = false
    ) -> (text: String, shouldAutoCommitSentence: Bool)? {
        // Control + Semicolon -> Full-width Semicolon 「；」
        if char == ";" && isCtrlPressed && !isShiftPressed {
            return ("；", false)
        }

        // Shift + Semicolon (or ':') -> Full-width Colon 「：」
        if (char == ";" && isShiftPressed) || char == ":" {
            return ("：", false)
        }

        // Shift + Comma (or '<' or Ctrl + Comma) -> Full-width Comma 「，」
        if (char == "," && isShiftPressed) || char == "<" || (char == "," && isCtrlPressed) {
            return ("，", false)
        }

        // Shift + Period (or '>' or Ctrl + Period) -> Full-width Period 「。」 (Sentence ending)
        if (char == "." && isShiftPressed) || char == ">" || (char == "." && isCtrlPressed) {
            return ("。", true)
        }

        // Shift + Slash (or '?' or Ctrl + Slash) -> Full-width Question Mark 「？」 (Sentence ending)
        if (char == "/" && isShiftPressed) || char == "?" || (char == "/" && isCtrlPressed) {
            return ("？", true)
        }

        // Shift + 1 (or '!' or Ctrl + 1) -> Full-width Exclamation Mark 「！」 (Sentence ending)
        if (char == "1" && isShiftPressed) || char == "!" || (char == "1" && isCtrlPressed) {
            return ("！", true)
        }

        // Single quote or backslash -> Full-width Dunhao 「、」
        if char == "'" || char == "\\" {
            return ("、", false)
        }

        // Corner brackets / Quotation marks
        if (char == "[" && isShiftPressed) || char == "{" {
            return ("『", false)
        }
        if (char == "]" && isShiftPressed) || char == "}" {
            return ("』", false)
        }
        if char == "[" {
            return ("「", false)
        }
        if char == "]" {
            return ("」", false)
        }

        // Full-width parentheses (active only when preceded by Chinese context)
        if (char == "(" || (char == "9" && isShiftPressed)) && hasPrecedingChineseContext {
            return ("（", false)
        }
        if (char == ")" || (char == "0" && isShiftPressed)) && hasPrecedingChineseContext {
            return ("）", false)
        }

        return nil
    }

    /// Other symbols on the same key, for ↓ on a typed symbol (「 → 『 [ 【 …); the symbol itself comes first.
    public static func variants(of symbol: String) -> [String]? {
        guard let group = variantGroups.first(where: { $0.contains(symbol) }) else { return nil }
        return [symbol] + group.filter { $0 != symbol }
    }

    private static let variantGroups: [[String]] = [
        ["「", "『", "[", "【", "〔", "［", "{", "｛"], ["」", "』", "]", "】", "〕", "］", "}", "｝"],
        ["，", ","], ["、", "，", "'", "\\"], ["：", ":"], ["；", ";"], ["？", "?"], ["！", "!"],
        ["（", "(", "〈", "《"], ["）", ")", "〉", "》"],
    ]

    /// Maps home-row selection keys (asdfghjkl) to 0-based candidate indices (0...8).
    public static func homeRowCandidateIndex(for char: Character) -> Int? {
        switch char {
        case "a", "A": return 0
        case "s", "S": return 1
        case "d", "D": return 2
        case "f", "F": return 3
        case "g", "G": return 4
        case "h", "H": return 5
        case "j", "J": return 6
        case "k", "K": return 7
        case "l", "L": return 8
        default: return nil
        }
    }

    /// Resolves candidate index from either numeric keys (1-9) or optionally home-row keys (a-l).
    public static func candidateIndex(for char: Character, enableHomeRow: Bool = false) -> Int? {
        if let digit = char.wholeNumberValue, digit >= 1 && digit <= 9 {
            return digit - 1
        }
        if enableHomeRow {
            return homeRowCandidateIndex(for: char)
        }
        return nil
    }
}
