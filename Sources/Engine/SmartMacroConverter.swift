import Foundation

public enum SmartMacroConverter {
    private static let unitMap: [String: [String]] = [
        "公里": ["㎞"],
        "平方公尺": ["㎡"],
        "立方公尺": ["㎥"],
        "攝氏": ["℃"],
        "公克": ["㎏"],
        "公斤": ["㎏"],
        "毫米": ["㎜"],
        "公分": ["㎝"]
    ]

    private static let weekdayNames: [Int: String] = [
        1: "星期日",
        2: "星期一",
        3: "星期二",
        4: "星期三",
        5: "星期四",
        6: "星期五",
        7: "星期六"
    ]

    private static let lowercaseDigits = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
    private static let lowercaseUnits = ["", "十", "百", "千"]

    private static let uppercaseDigits = ["零", "壹", "貳", "參", "肆", "伍", "陸", "柒", "捌", "玖"]
    private static let uppercaseUnits = ["", "拾", "佰", "仟"]

    private static let romanValues: [(Int, String)] = [
        (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"),
        (100, "C"), (90, "XC"), (50, "L"), (40, "XL"),
        (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I")
    ]

    private static let developerTerms: [String] = [
        "k8s", "kubectl", "github", "gitlab", "nginx", "graphql", "docker", "kubernetes",
        "postgres", "redis", "mongodb", "typescript", "javascript", "python", "rust", "golang",
        "nextjs", "react", "vue", "tailwind", "fastapi", "prisma", "supabase", "vercel",
        "cloudflare", "webpack", "vite", "eslint", "prettier", "xcode", "swiftui", "coreml",
        "pytorch", "tensor", "shader", "webhook", "oauth", "jwt", "grpc", "protobuf"
    ]

    private static let bracketPairs: [Character: Character] = [
        "「": "」",
        "『": "』",
        "（": "）",
        "《": "》",
        "〈": "〉",
        "【": "】"
    ]

    public static func expandMacroCandidates(forText text: String, now: Date = Date()) -> [String] {
        if text == "今天" || text == "今日" {
            let calendar = Calendar(identifier: .gregorian)
            let components = calendar.dateComponents([.year, .month, .day, .weekday], from: now)
            guard let year = components.year,
                  let month = components.month,
                  let day = components.day,
                  let weekday = components.weekday else {
                return []
            }

            let isoDate = String(format: "%04d-%02d-%02d", year, month, day)
            let slashDate = String(format: "%04d/%02d/%02d", year, month, day)
            let rocYear = year - 1911
            let rocDate = "民國\(rocYear)年\(month)月\(day)日"
            let weekdayText = weekdayNames[weekday] ?? "星期一"
            return [isoDate, slashDate, rocDate, weekdayText]
        }

        if let symbols = unitMap[text] {
            return symbols
        }

        return []
    }

    public static func convertNumberString(_ digits: String) -> [String] {
        guard !digits.isEmpty,
              digits.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(digits),
              (1...999999).contains(value) else {
            return []
        }

        var results: [String] = [
            convertToChineseNumber(value, digits: lowercaseDigits, units: lowercaseUnits, isFinancial: false),
            convertToChineseNumber(value, digits: uppercaseDigits, units: uppercaseUnits, isFinancial: true)
        ]

        if (1...3999).contains(value) {
            results.append(convertToRoman(value))
        }

        return results
    }

    private static func convertToChineseNumber(
        _ value: Int,
        digits: [String],
        units: [String],
        isFinancial: Bool
    ) -> String {
        let highSection = value / 10000
        let lowSection = value % 10000

        var result = ""
        if highSection > 0 {
            result += formatSection(highSection, digits: digits, units: units, isFinancial: isFinancial) + "萬"
            if lowSection > 0 {
                if lowSection < 1000 {
                    result += digits[0]
                }
                result += formatSection(lowSection, digits: digits, units: units, isFinancial: true)
            }
        } else {
            result += formatSection(lowSection, digits: digits, units: units, isFinancial: isFinancial)
        }
        return result
    }

    private static func formatSection(
        _ section: Int,
        digits: [String],
        units: [String],
        isFinancial: Bool
    ) -> String {
        if !isFinancial && (10...19).contains(section) {
            let ones = section % 10
            return units[1] + (ones > 0 ? digits[ones] : "")
        }

        var output = ""
        var needZero = false
        let divisors = [1000, 100, 10, 1]

        for (index, divisor) in divisors.enumerated() {
            let digit = (section / divisor) % 10
            let unitIndex = 3 - index
            if digit > 0 {
                if needZero {
                    output += digits[0]
                    needZero = false
                }
                output += digits[digit] + units[unitIndex]
            } else if !output.isEmpty {
                needZero = true
            }
        }

        return output
    }

    private static func convertToRoman(_ value: Int) -> String {
        var remaining = value
        var output = ""
        for (arabic, roman) in romanValues {
            while remaining >= arabic {
                output += roman
                remaining -= arabic
            }
        }
        return output
    }

    public static func loadDeveloperTerms(into trie: EnglishTrie) {
        for term in developerTerms {
            trie.insert(word: term, frequency: 25000)
        }
    }

    public static func pairedClosingBracket(for opening: Character) -> Character? {
        bracketPairs[opening]
    }
}
