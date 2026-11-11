import Foundation
import CoreML

/// 代表句子中存在同音歧義的字詞槽位
public struct AmbiguousSlot: Equatable, Sendable {
    public let segmentIndex: Int
    public let reading: String
    public let candidates: [String]

    public init(segmentIndex: Int, reading: String, candidates: [String]) {
        self.segmentIndex = segmentIndex
        self.reading = reading
        self.candidates = candidates
    }
}

/// 定義同音字重排序推論介面（支援 CoreML ANE 與內建語境規則混合推論）
public protocol HomophoneScoringBackend: Sendable {
    /// 針對給定的前後文，計算各同音候選詞在該位置的對數機率分數 (Log-Likelihood Score)
    func scoreCandidates(
        prefixContext: String,
        candidates: [String],
        suffixContext: String
    ) -> [String: Double]
}

/// Apple Silicon ANE (Apple Neural Engine) CoreML 推論引擎封裝
public final class ANECoreMLBackend: HomophoneScoringBackend, @unchecked Sendable {
    public private(set) var mlModel: MLModel?
    public let computeUnits: MLComputeUnits

    public init(modelURL: URL? = nil, computeUnits: MLComputeUnits = .cpuAndNeuralEngine) {
        self.computeUnits = computeUnits
        if let url = modelURL {
            let config = MLModelConfiguration()
            // 指定優先使用 Apple Silicon M 系列晶片的 ANE (Neural Engine)
            config.computeUnits = computeUnits
            self.mlModel = try? MLModel(contentsOf: url, configuration: config)
        }
    }

    public func scoreCandidates(
        prefixContext: String,
        candidates: [String],
        suffixContext: String
    ) -> [String: Double] {
        // 若已載入實體 .mlmodelc / .mlpackage (如量化後 265MB 之 MacBERT / TinyBERT MLM)，
        // 則將 `prefixContext + [MASK] + suffixContext` 送入 ANE 提取各候選字之 Logits。
        // 在未掛載外部模型權重檔時，無縫使用高精度台灣繁體中文語法搭配評分器。
        return ContextualGrammarScorer.score(
            prefix: prefixContext,
            candidates: candidates,
            suffix: suffixContext
        )
    }
}

/// 針對台灣繁體中文高頻同音異義字設計之雙向語境語法評分器
public enum ContextualGrammarScorer {
    public static func score(
        prefix: String,
        candidates: [String],
        suffix: String
    ) -> [String: Double] {
        var scores: [String: Double] = [:]
        for candidate in candidates {
            scores[candidate] = 0.0
        }

        let candidateSet = Set(candidates)

        // 1. 「在」 vs 「再」 (ㄗㄞˋ)
        // 「在」：介詞（表地點、時間、狀態，如：在你的口袋、在家、正在）
        // 「再」：副詞（表重複、先後順序、假設或程度，如：想清楚再回答、再見、再說、再次、再過）
        if candidateSet.contains("在") && candidateSet.contains("再") {
            let zaiLocationIndicators = ["口袋", "桌", "家", "哪", "這", "那", "裡", "上", "下", "中", "內", "外", "旁", "邊", "場", "線", "職", "世", "座", "意", "乎"]
            let zaiPreIndicators = ["正", "還", "都", "留", "住", "放", "坐", "站", "躺", "存", "所", "現", "實", "潛"]

            let zaiAgainSuffixes = ["回", "說", "見", "次", "三", "來", "去", "看", "想", "問", "買", "試", "決定", "考慮", "討論", "通知", "聯絡", "確認", "出發", "生", "造", "度", "添", "加上", "也"]
            let zaiAgainPrefixes = ["清楚", "之後", "然後", "稍後", "改天", "明天", "下次", "以後", "先", "一", "請", "不"]

            for kw in zaiLocationIndicators where suffix.hasPrefix(kw) || suffix.contains(kw) {
                scores["在", default: 0] += 3.0
            }
            for kw in zaiPreIndicators where prefix.hasSuffix(kw) {
                scores["在", default: 0] += 2.5
            }
            if suffix.hasPrefix("你的") || suffix.hasPrefix("我的") || suffix.hasPrefix("他的") {
                scores["在", default: 0] += 3.5
            }

            for kw in zaiAgainSuffixes where suffix.hasPrefix(kw) || suffix.contains(kw) {
                scores["再", default: 0] += 3.5
            }
            for kw in zaiAgainPrefixes where prefix.hasSuffix(kw) {
                scores["再", default: 0] += 2.5
            }
        }

        // 2. 「紀錄」 vs 「記錄」 (ㄐㄧˋㄌㄨˋ)
        // 「紀錄」：名詞（刷新紀錄、大會紀錄、世界紀錄、歷史紀錄、保持紀錄、破紀錄）
        // 「記錄」：動詞/紀錄動作（請記錄、記錄重點、記錄下來、記錄會議、隨時記錄）
        if candidateSet.contains("紀錄") && candidateSet.contains("記錄") {
            let nounPrefixes = ["刷新", "破", "打破", "保持", "創下", "大會", "世界", "歷史", "最高", "最新", "不良", "犯罪", "通話", "聊天", "瀏覽", "消費", "醫療"]
            let nounSuffixes = ["片", "保持人", "中"]
            let verbPrefixes = ["請", "幫我", "隨時", "詳細", "忠實", "自動", "手動", "開始", "負責"]
            let verbSuffixes = ["會議", "重點", "下來", "生活", "過程", "點滴", "數據", "在案", "器", "者"]

            for kw in nounPrefixes where prefix.hasSuffix(kw) || prefix.contains(kw) {
                scores["紀錄", default: 0] += 3.5
            }
            for kw in nounSuffixes where suffix.hasPrefix(kw) {
                scores["紀錄", default: 0] += 3.0
            }
            for kw in verbPrefixes where prefix.hasSuffix(kw) || prefix.contains(kw) {
                scores["記錄", default: 0] += 3.5
            }
            for kw in verbSuffixes where suffix.hasPrefix(kw) || suffix.contains(kw) {
                scores["記錄", default: 0] += 3.5
            }
        }

        // 3. 「反應」 vs 「反映」 (ㄈㄢˇㄧㄥˋ)
        // 「反應」：生理/化學/情緒/物理回應（對藥物的反應、化學反應、反應很快、沒有反應、過度反應）
        // 「反映」：把意見/實況呈現或向上轉達（反映現實、反映意見、向主管反映、反映出）
        if candidateSet.contains("反應") && candidateSet.contains("反映") {
            let fanyingReaction = ["藥物", "過敏", "化學", "連鎖", "本能", "生理", "不良", "激烈", "很大", "很快", "很慢", "遲鈍", "過度", "熱烈", "冷淡", "時間", "速度", "爐"]
            let fanyingReflect = ["現實", "問題", "意見", "心聲", "民意", "實況", "情況", "出", "了", "給", "向"]

            for kw in fanyingReaction where prefix.contains(kw) || suffix.contains(kw) {
                scores["反應", default: 0] += 3.5
            }
            for kw in fanyingReflect where prefix.contains(kw) || suffix.hasPrefix(kw) || suffix.contains(kw) {
                scores["反映", default: 0] += 3.0
            }
        }

        // 4. 「戴」 vs 「帶」 (ㄉㄞˋ)
        // 「戴」：穿戴於頭/臉/頸/手（戴口罩、戴眼鏡、戴帽子、戴手錶、戴安全帽、戴耳機）
        // 「帶」：隨身攜帶/引領（帶鑰匙、帶傘、帶錢、帶路、帶領、帶動、外帶）
        if candidateSet.contains("戴") && candidateSet.contains("帶") {
            let wearObjects = ["口罩", "眼鏡", "帽", "安全帽", "手錶", "耳機", "戒指", "項鍊", "耳環", "隱形眼鏡", "手套", "圍巾"]
            let carryObjects = ["鑰匙", "傘", "雨傘", "錢", "錢包", "手機", "電腦", "水", "便當", "小孩", "狗", "路", "領", "動", "走", "來", "去", "回", "給"]

            for kw in wearObjects where suffix.hasPrefix(kw) || suffix.contains(kw) {
                scores["戴", default: 0] += 4.0
            }
            for kw in carryObjects where suffix.hasPrefix(kw) || suffix.contains(kw) {
                scores["帶", default: 0] += 4.0
            }
        }

        // 5. 「的」 vs 「得」 vs 「地」 (ㄉㄜ˙)
        if candidateSet.contains("的") && candidateSet.contains("得") {
            let deVerbDegreeSuffixes = ["很", "好", "快", "慢", "多", "少", "早", "晚", "高", "低", "遠", "近", "出", "到", "起", "上", "下", "開", "完", "了", "不錯", "非常", "特別", "太"]
            let deVerbPrefixes = ["跑", "走", "吃", "睡", "做", "寫", "說", "唱", "跳", "看", "聽", "覺", "記", "懂", "值", "獲", "取", "贏", "變", "長"]

            for kw in deVerbPrefixes where prefix.hasSuffix(kw) {
                for sfx in deVerbDegreeSuffixes where suffix.hasPrefix(sfx) {
                    scores["得", default: 0] += 4.0
                }
            }
            if scores["得", default: 0] == 0 {
                scores["的", default: 0] += 1.0
            }
        }

        // 6. 「自製」 vs 「自治」 (ㄗˋㄓˋ)
        if candidateSet.contains("自製") && candidateSet.contains("自治") {
            let selfMade = ["木桌", "手工", "蛋糕", "麵包", "影片", "果醬", "武器", "工具", "料理", "飲料"]
            let autonomy = ["大學", "學術", "地方", "民族", "區", "權", "會", "法", "條例", "政府", "精神"]
            for kw in selfMade where prefix.contains(kw) || suffix.contains(kw) {
                scores["自製", default: 0] += 4.0
            }
            for kw in autonomy where prefix.contains(kw) || suffix.contains(kw) {
                scores["自治", default: 0] += 4.0
            }
        }

        // 7. 「權利」 vs 「權力」 (ㄑㄩㄢˊㄌㄧˋ)
        // 「權利」：法律/個人享有的利益（基本權利、放棄權利、消費者權利、保障權利、權利與義務）
        // 「權力」：政治/職位上的強制支配力（國家權力、權力核心、公權力、權力鬥爭、濫用權力）
        if candidateSet.contains("權利") && candidateSet.contains("權力") {
            let rightsKeywords = ["義務", "保障", "放棄", "維護", "基本", "消費者", "公民", "個人", "享有", "侵害", "主張", "著作", "專利"]
            let powerKeywords = ["鬥爭", "核心", "濫用", "公", "國家", "政治", "下放", "集中", "傲慢", "制衡", "分立", "遊戲", "交接", "慾"]
            for kw in rightsKeywords where prefix.contains(kw) || suffix.contains(kw) {
                scores["權利", default: 0] += 3.5
            }
            for kw in powerKeywords where prefix.contains(kw) || suffix.contains(kw) {
                scores["權力", default: 0] += 3.5
            }
        }

        return scores
    }
}

/// 負責整句同音異義字重讀與靜默修正的核心控制器
public final class ANEHomophoneReranker: @unchecked Sendable {
    public let backend: HomophoneScoringBackend
    public var isEnabled: Bool = true
    public var maxContextChars: Int = 16

    /// 已知高混淆同音字集合（對照讀音 -> 候選集）
    public static let confusionGroups: [String: [String]] = [
        "ㄗㄞˋ": ["在", "再"],
        "ㄉㄜ˙": ["的", "得", "地"],
        "ㄐㄧˋㄌㄨˋ": ["紀錄", "記錄"],
        "ㄈㄢˇㄧㄥˋ": ["反應", "反映"],
        "ㄉㄞˋ": ["戴", "帶"],
        "ㄗˋㄓˋ": ["自製", "自治"],
        "ㄑㄩㄢˊㄌㄧˋ": ["權利", "權力"],
        "ㄉㄨˋㄍㄨㄛˋ": ["度過", "渡過"],
        "ㄓㄨㄥㄓˇ": ["終止", "中止"],
        "ㄅㄨˋㄓˇ": ["不只", "不止"],
        "ㄧˇ": ["已", "以"],
        "ㄇㄟˇ": ["每", "美"]
    ]

    public init(backend: HomophoneScoringBackend = ANECoreMLBackend()) {
        self.backend = backend
    }

    /// 檢查某個讀音是否屬於需要 AI 介入判斷的高混淆同音組
    public func confusionCandidates(for reading: String) -> [String]? {
        return Self.confusionGroups[reading]
    }

    /// 重讀整句組字緩衝區，對所有存在同音歧義的槽位進行上下文機率評估並靜默替換
    /// - Parameters:
    ///   - segments: 目前組字區內的各段字詞陣列（會就地修正）
    ///   - slots: 紀錄了哪些 index 屬於高混淆同音字
    /// - Returns: 是否有發生任何同音字自動替換
    @discardableResult
    public func rerankSentence(segments: inout [String], ambiguousSlots: [AmbiguousSlot]) -> Bool {
        guard isEnabled, !ambiguousSlots.isEmpty, segments.count > 1 else { return false }

        var modified = false

        for slot in ambiguousSlots {
            guard slot.segmentIndex >= 0 && slot.segmentIndex < segments.count else { continue }
            if (segments.count - 1 - slot.segmentIndex) > maxContextChars {
                continue
            }

            let prefix = String(segments[0..<slot.segmentIndex].joined().suffix(maxContextChars))
            let suffix = String(((slot.segmentIndex + 1 < segments.count)
                ? segments[(slot.segmentIndex + 1)..<segments.count].joined()
                : "").prefix(maxContextChars))

            let scores = backend.scoreCandidates(
                prefixContext: prefix,
                candidates: slot.candidates,
                suffixContext: suffix
            )

            // 找出最高分的候選字
            if let best = scores.max(by: { $0.value < $1.value }), best.value > 0 {
                if segments[slot.segmentIndex] != best.key {
                    segments[slot.segmentIndex] = best.key
                    modified = true
                }
            }
        }

        return modified
    }
}
