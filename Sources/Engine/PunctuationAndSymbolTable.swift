import Foundation

public enum PunctuationAndSymbolTable: Sendable {
    /// Curated list of 27 high-frequency Taiwan full-width punctuation & symbols for multi-page candidate selection (1~9, Space to flip pages).
    public static let symbolPaletteCandidates: [String] = [
        "，", "。", "、", "；", "：", "？", "！", "「」", "『』",
        "（）", "……", "—", "～", "・", "《》", "〈〉", "【】", "±",
        "×", "÷", "→", "←", "↑", "↓", "★", "☆", "✓"
    ]

    /// The symbol menu: ` opens the first category, ` again goes to the next.
    public static let symbolCategories: [(name: String, symbols: [String])] = [
        ("常用", symbolPaletteCandidates),
        ("標點", ["，", "。", "、", "；", "：", "？", "！", "……", "—", "－", "～", "・", "‧", "＿", "／", "＼", "｜", "＆", "＃", "＊", "＠", "※", "§", "〃", "′", "″", "‰"]),
        ("括號", ["「」", "『』", "（）", "《》", "〈〉", "【】", "〔〕", "［］", "｛｝", "「", "」", "『", "』", "（", "）", "《", "》", "“”", "‘’"]),
        ("數學與單位", ["＋", "－", "×", "÷", "＝", "≠", "≈", "±", "√", "＜", "＞", "≤", "≥", "∞", "π", "∑", "∴", "∵",
                 "℃", "℉", "°", "％", "㎡", "㎏", "㎝", "㎜", "㎞", "＄", "€", "£", "¥", "½", "¼", "²", "³"]),
        ("箭頭與圖形", ["→", "←", "↑", "↓", "↔", "⇒", "⇐", "⇔", "↗", "★", "☆", "●", "○", "◎", "■", "□", "◆", "◇",
                 "▲", "△", "▼", "▽", "✓", "✗", "♪", "♥", "♡"]),
        ("注音", ["ㄅ", "ㄆ", "ㄇ", "ㄈ", "ㄉ", "ㄊ", "ㄋ", "ㄌ", "ㄍ", "ㄎ", "ㄏ", "ㄐ", "ㄑ", "ㄒ", "ㄓ", "ㄔ", "ㄕ", "ㄖ",
              "ㄗ", "ㄘ", "ㄙ", "ㄧ", "ㄨ", "ㄩ", "ㄚ", "ㄛ", "ㄜ", "ㄝ", "ㄞ", "ㄟ", "ㄠ", "ㄡ", "ㄢ", "ㄣ", "ㄤ", "ㄥ",
              "ㄦ", "ˊ", "ˇ", "ˋ", "˙"]),
        ("表情", ["😀", "😂", "😊", "😍", "🥰", "😭", "😅", "🤔", "😎", "👍", "👎", "👏", "🙏", "💪", "👌", "✌️", "👋", "🤝",
              "❤️", "💔", "🎉", "🎂", "🔥", "✨", "💯", "✅", "❌"]),
    ]

    /// Keys that make a symbol, as the text replacement of macOS does. A trailing space is part of the keys where
    /// they could still become something else (<-6 is ，而, --help is an option).
    static let typedSymbols: [String: String] = [
        "->": "→", "=>": "⇒", "<->": "↔", "<- ": "←", "<=": "≤", ">=": "≥", "!=": "≠", "+-": "±", "~=": "≈",
        "...": "……", "-- ": "—", "(c)": "©", "(r)": "®", "(tm)": "™",
    ]

    /// The key behind punctuation that is already in the sentence when the rest of a symbol is typed.
    static let punctuationKeys: [String: String] = [
        "，": "<", ",": "<", "。": ">", ".": ">", "！": "!", "!": "!", "（": "(", "(": "(",
    ]

    /// Half-width forms for the punctuation setting. Marks without one (、「」) stay full-width.
    public static func halfWidth(_ punctuation: String) -> String {
        ["，": ",", "。": ".", "；": ";", "：": ":", "？": "?", "！": "!", "（": "(", "）": ")"][punctuation] ?? punctuation
    }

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
        guard let group = variantGroups.first(where: { $0[0] == symbol }) ?? variantGroups.first(where: { $0.contains(symbol) }) else { return nil }
        return [symbol] + group.filter { $0 != symbol }
    }

    private static let variantGroups: [[String]] = [
        ["「", "『", "[", "【", "〔", "［", "{", "｛"], ["」", "』", "]", "】", "〕", "］", "}", "｝"],
        ["，", ","], ["、", "，", "'", "\\"], ["：", ":"], ["；", ";"], ["？", "?"], ["！", "!"],
        ["（", "(", "〈", "《"], ["）", ")", "〉", "》"],
        ["→", "->", "⇒", "↔"], ["←", "<-", "⇐"], ["⇒", "=>"], ["↔", "<->", "⇔", "，→"],
        ["≤", "<=", "≥", "≠"], ["≥", ">="], ["≠", "!="], ["±", "+-"], ["≈", "~="],
        ["……", "...", "…"], ["—", "--", "——"], ["©", "(c)"], ["®", "(r)"], ["™", "(tm)"],
        ["1/2", "½"], ["1/3", "⅓"], ["2/3", "⅔"], ["1/4", "¼"], ["3/4", "¾"],
    ]

    /// Home-row selection keys in candidate order; the candidate window shows these same keys as labels.
    public static let homeRowKeys: [Character] = Array("asdfghjkl")

    /// Maps home-row selection keys (asdfghjkl) to 0-based candidate indices (0...8).
    public static func homeRowCandidateIndex(for char: Character) -> Int? {
        homeRowKeys.firstIndex { String($0) == char.lowercased() }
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
