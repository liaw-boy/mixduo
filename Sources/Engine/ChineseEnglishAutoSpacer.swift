import Foundation

public enum ChineseEnglishAutoSpacer {
    public static func format(_ text: String) -> String {
        let chars = Array(text)
        guard chars.count > 1 else { return text }

        // Mixed words (CP值, K書) are one word: no space inside them.
        var glued = Set<Int>()
        for word in MixedWords.writings where text.contains(word) {
            var from = text.startIndex
            while let range = text.range(of: word, range: from..<text.endIndex) {
                let start = text.distance(from: text.startIndex, to: range.lowerBound)
                glued.formUnion((start + 1)..<(start + word.count))
                from = range.upperBound
            }
        }

        var output: [Character] = []
        output.reserveCapacity(chars.count + 8)

        for i in 0..<chars.count {
            let current = chars[i]
            if let previous = output.last, !glued.contains(i) {
                if shouldInsertSpace(between: previous, and: current) {
                    output.append(" ")
                }
            }
            output.append(current)
        }

        return String(output)
    }

    private static func shouldInsertSpace(between left: Character, and right: Character) -> Bool {
        if isCJKIdeograph(left) && isASCIIAlphanumeric(right) {
            return true
        }
        if isASCIIAlphanumeric(left) && isCJKIdeograph(right) {
            return true
        }
        return false
    }

    private static func isCJKIdeograph(_ char: Character) -> Bool {
        guard let scalar = char.unicodeScalars.first, char.unicodeScalars.count == 1 else {
            return false
        }
        return (0x4E00...0x9FFF).contains(scalar.value)
    }

    private static func isASCIIAlphanumeric(_ char: Character) -> Bool {
        guard let scalar = char.unicodeScalars.first, char.unicodeScalars.count == 1 else {
            return false
        }
        let v = scalar.value
        return (0x30...0x39).contains(v) || (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
    }
}
