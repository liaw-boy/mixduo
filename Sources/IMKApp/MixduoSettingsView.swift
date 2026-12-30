import AppKit
import SwiftUI
import MixduoEngine

// MARK: - Brand design tokens

enum Brand {
    static let indigo = Color(red: 0.36, green: 0.36, blue: 0.95)
    static let green = Color(red: 0.16, green: 0.6, blue: 0.42)
    static let sidebar = Color(nsColor: .underPageBackgroundColor)
    static let canvas = Color(nsColor: .windowBackgroundColor)
    static let card = Color(nsColor: .controlBackgroundColor)
    static let hairline = Color.primary.opacity(0.08)
    static let radius: CGFloat = 14
}

/// Branded settings window: custom sidebar, page header and cards.
public struct MixduoSettingsView: View {
    @ObservedObject var vm: StudioViewModel

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(vm: vm)
                .frame(width: 200)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    PageHeader(tab: vm.selectedTab)
                    switch vm.selectedTab {
                    case .general: GeneralPage(vm: vm)
                    case .vocabulary: VocabularyPage(vm: vm)
                    case .learning: LearningPage(vm: vm)
                    case .tryIt: TryItPage(vm: vm)
                    case .about: AboutPage(vm: vm)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 44)
                .padding(.bottom, 32)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Brand.canvas)
        }
        .tint(Brand.indigo)
        .ignoresSafeArea()
        .onAppear {
            vm.checkInstallationStatus()
            // TIS can report stale enabled-state right after launch; confirm once it has settled.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { vm.checkInstallationStatus() }
        }
        // Refresh when the user comes back, e.g. after adding Mixduo in System Settings.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            vm.checkInstallationStatus()
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                BrandMark(size: 36)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Mixduo").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("中英混打注音").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 48)
            .padding(.bottom, 22)

            ForEach(StudioNavigationTab.allCases) { tab in
                NavItem(tab: tab, isSelected: vm.selectedTab == tab) { vm.selectedTab = tab }
            }

            Spacer()

            HStack(spacing: 8) {
                Circle()
                    .fill(vm.inputMethodStatus == .ready ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text(vm.inputMethodStatus == .ready ? "輸入法已就緒" : "尚未完成設定")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .padding(14)
        }
        .padding(.horizontal, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Brand.sidebar)
    }
}

private struct BrandMark: View {
    let size: CGFloat
    var body: some View {
        // Same artwork as the app icon (Scripts/generate_icon.swift) so the brand reads consistently.
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size * 1.25, height: size * 1.25)
            .padding(-size * 0.125)
    }
}

private struct NavItem: View {
    let tab: StudioNavigationTab
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.symbolName)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 18)
                Text(tab.rawValue).font(.system(size: 13, weight: isSelected ? .semibold : .regular))
                Spacer()
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? AnyShapeStyle(Brand.indigo) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.06 : 0)))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Page building blocks

private struct PageHeader: View {
    let tab: StudioNavigationTab

    private var subtitle: String {
        switch tab {
        case .general: return "安裝狀態與打字行為"
        case .vocabulary: return "加入你自己的詞彙、英文單字與快捷文字"
        case .learning: return "Mixduo 從你的打字習慣學到的內容"
        case .tryIt: return "不用切換輸入法，直接在這裡試打"
        case .about: return "版本、更新與隱私"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tab.rawValue).font(.system(size: 26, weight: .bold, design: .rounded))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .padding(.bottom, 4)
    }
}

/// Rounded card with an optional title; rows inside are separated by hairlines via `CardRow`.
private struct Card<Content: View>: View {
    var title: String? = nil
    var trailing: AnyView? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || trailing != nil {
                HStack {
                    if let title {
                        Text(title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                    Spacer()
                    trailing
                }
                .padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).fill(Brand.card))
                .overlay(RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).strokeBorder(Brand.hairline))
        }
    }
}

private struct CardRow<Content: View>: View {
    var showDivider = true
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content.padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
            if showDivider { Rectangle().fill(Brand.hairline).frame(height: 1) }
        }
    }
}

private struct ToggleRow: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool
    var last = false

    var body: some View {
        CardRow(showDivider: !last) {
            Toggle(isOn: $isOn) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }
}

/// Text field with its hint inside the box.
private struct InlineField: View {
    let placeholder: String
    @Binding var text: String

    init(_ placeholder: String, text: Binding<String>) {
        self.placeholder = placeholder
        _text = text
    }

    var body: some View {
        TextField(placeholder, text: $text, prompt: Text(placeholder))
            .textFieldStyle(.plain)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Brand.hairline))
    }
}

private struct PrimaryButton: View {
    let title: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(Brand.indigo))
                .opacity(disabled ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

private struct EmptyRow: View {
    let text: String
    var body: some View {
        CardRow(showDivider: false) {
            Text(text).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ShowAllRow: View {
    let total: Int
    let action: () -> Void
    var body: some View {
        CardRow(showDivider: false) {
            Button("顯示全部 \(total) 筆", action: action)
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Brand.indigo)
        }
    }
}

private struct DeleteButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
        }
        .buttonStyle(.plain)
        .help("刪除")
    }
}

private func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespaces).isEmpty }

// MARK: - 一般

private struct GeneralPage: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            StatusHero(vm: vm)

            Card(title: "中英切換") {
                CardRow(showDivider: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("平常不用切換，中英文會依按鍵自動判斷。想連續打英文時再切到純英文模式：")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        HStack(spacing: 10) {
                            ChoiceTile(title: "單擊任一 Shift", detail: "華碩輸入法習慣",
                                       isSelected: vm.settings.shiftTogglePolicy == .singleTapEitherShift) {
                                vm.settings.shiftTogglePolicy = .singleTapEitherShift
                            }
                            ChoiceTile(title: "雙擊右 Shift", detail: "較不易誤觸",
                                       isSelected: vm.settings.shiftTogglePolicy == .doubleTapRightShift) {
                                vm.settings.shiftTogglePolicy = .doubleTapRightShift
                            }
                            ChoiceTile(title: "不用 Shift", detail: "改用下方的按鍵",
                                       isSelected: vm.settings.shiftTogglePolicy == .off) {
                                vm.settings.shiftTogglePolicy = .off
                            }
                        }
                    }
                }
                ToggleRow(title: "Caps Lock 切換中英", detail: "開啟後 Caps Lock 不再用來鎖定大寫", isOn: $vm.settings.toggleOnCapsLock)
                ToggleRow(title: "Control + 空白鍵 切換中英", detail: "與 macOS 預設的輸入法切換快捷鍵相同時，需先在系統設定停用", isOn: $vm.settings.toggleOnControlSpace)
                ToggleRow(title: "記住每個 App 的中英模式", detail: "切回某個 App 時，恢復你上次在那裡選的模式。只記 App 代號與模式，關閉後清除", isOn: $vm.settings.rememberModePerApp)
                EnglishAppsRow(vm: vm)
            }

            CandidateWindowCard(settings: $vm.settings)

            Card(title: "打字") {
                ToggleRow(title: "英文單字後自動加空白", detail: "按 Tab 補完英文後補一個空白", isOn: $vm.settings.autoSpaceAfterEnglish)
                ToggleRow(title: "數字與日期直接輸出", detail: "5/4、1930 不會被當成注音", isOn: $vm.settings.smartNumericDisambiguation)
                ToggleRow(title: "修正打反的注音", detail: "例如 ij3 自動變成「我」", isOn: $vm.settings.autoFixInvertedBopomofo)
                ToggleRow(title: "修正鄰鍵錯字與漏打", detail: "按錯旁邊的鍵或漏打介音時仍能找到正確的字", isOn: $vm.settings.autoRecoverTypos)
                ToggleRow(title: "單獨的 i 視為英文", detail: "打 i 加空白時輸出英文 I", isOn: $vm.settings.singleIAsEnglish)
                ToggleRow(title: "自動補齊成對括號", detail: "打「（」時自動補上「）」", isOn: $vm.settings.autoPairBrackets)
                ToggleRow(title: "空白鍵選字", detail: "注音打完後按空白開啟候選字，同 macOS 注音；關閉時空白鍵送出整段", isOn: $vm.settings.spaceOpensCandidates)
                ToggleRow(title: "asdfghjkl 選字", detail: "候選字窗改標 asdfghjkl，按這些鍵選字；1～9 仍然可用", isOn: $vm.settings.homeRowSelectionKeys)
                ToggleRow(title: "打鍵組合成符號", detail: "例如 -> 變成 →、... 變成 ……；按 ↓ 可以換回原本的按鍵", isOn: $vm.settings.symbolShortcuts)
                ToggleRow(title: "半形標點", detail: "逗號、句號、問號、驚嘆號、冒號、分號與括號改用半形；頓號與引號不變", isOn: $vm.settings.halfWidthPunctuation)
                ToggleRow(title: "輸出簡體中文", detail: "送出時才轉成簡體；候選字、詞彙與學習仍是繁體。也可以從輸入法選單切換", isOn: $vm.settings.simplifiedOutput)
                ToggleRow(title: "工程師詞庫", detail: "加入 k8s、kubectl、nginx 等技術詞彙", isOn: $vm.settings.enableDeveloperTerms, last: true)
            }

            Card(title: "智慧功能") {
                ToggleRow(title: "同音字修正", detail: "依前後文修正「在／再」、「的／得」等同音字，只在本機運算。關閉後仍會依常見詞組組句", isOn: $vm.settings.aiCorrection)
                ToggleRow(title: "記住常用句", detail: "同一句送出 3 次後，打開頭兩個字就能按 Tab 接完", isOn: $vm.settings.rememberHabitualSentences, last: true)
            }

            Card(title: "相容性") {
                ToggleRow(title: "瀏覽器使用浮動組字窗", detail: "Chrome、Arc、Brave、Edge 中組字時改用浮動視窗，避免文字閃爍", isOn: $vm.settings.floatingCompositionInBrowsers, last: true)
            }
        }
        .onAppear { vm.checkInstallationStatus() }
    }
}

private struct CandidateWindowCard: View {
    @Binding var settings: MixduoSettings

    var body: some View {
        Card(title: "候選字窗") {
            CardRow {
                VStack(alignment: .leading, spacing: 10) {
                    Text("文字大小").font(.system(size: 13, weight: .medium))
                    HStack(spacing: 10) {
                        sizeTile(.small, "小", "佔用較少畫面")
                        sizeTile(.standard, "標準", "預設")
                        sizeTile(.large, "大", "看得更清楚")
                    }
                }
            }
            CardRow(showDivider: false) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("排列方向").font(.system(size: 13, weight: .medium))
                    HStack(spacing: 10) {
                        layoutTile(.horizontal, "橫排", "候選字排成一列")
                        layoutTile(.vertical, "直排", "一行一個，適合長詞")
                    }
                }
            }
        }
    }

    private func sizeTile(_ size: CandidateTextSize, _ title: String, _ detail: String) -> some View {
        ChoiceTile(title: title, detail: detail, isSelected: settings.candidateTextSize == size) { settings.candidateTextSize = size }
    }

    private func layoutTile(_ layout: CandidateLayout, _ title: String, _ detail: String) -> some View {
        ChoiceTile(title: title, detail: detail, isSelected: settings.candidateLayout == layout) { settings.candidateLayout = layout }
    }
}

private struct EnglishAppsRow: View {
    @ObservedObject var vm: StudioViewModel

    private var suggestions: [(name: String, bundleID: String)] {
        AppInputMode.suggestions.filter { !vm.settings.englishApps.contains($0.bundleID) }
    }

    var body: some View {
        CardRow(showDivider: false) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("一開始就用純英文的 App").font(.system(size: 13, weight: .medium))
                        Text("在這些 App 打字時先用純英文，仍可隨時切換").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        ForEach(suggestions, id: \.bundleID) { app in
                            Button(app.name) { vm.addEnglishApp(app.bundleID) }
                        }
                        if !suggestions.isEmpty { Divider() }
                        Button("選擇 App…") { vm.chooseEnglishApp() }
                    } label: {
                        // Without a colour the title stays white after the system goes from dark to light.
                        Text("加入").foregroundColor(.primary)
                    }
                    .fixedSize()
                }
                ForEach(vm.settings.englishApps, id: \.self) { id in
                    HStack {
                        Text(Self.name(of: id)).font(.system(size: 13))
                        Text(id).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        DeleteButton { vm.settings.englishApps.removeAll { $0 == id } }
                    }
                }
                if !vm.englishAppMessage.isEmpty {
                    Text(vm.englishAppMessage).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private static func name(of id: String) -> String {
        if let known = AppInputMode.suggestions.first(where: { $0.bundleID == id }) { return known.name }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent ?? "未安裝的 App"
    }
}

private struct StatusHero: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.85))
                }
                Spacer()
                Button(action: action) {
                    Text(buttonTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Brand.indigo)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
            }
            if !vm.installFeedbackMessage.isEmpty {
                Text(vm.installFeedbackMessage).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(vm.inputMethodStatus == .ready ? Brand.green : Brand.indigo)
        )
    }

    private var icon: String {
        switch vm.inputMethodStatus {
        case .notInstalled: return "arrow.down.circle.fill"
        case .installedNotEnabled: return "plus.circle.fill"
        case .ready: return "checkmark.seal.fill"
        }
    }

    private var title: String {
        switch vm.inputMethodStatus {
        case .notInstalled: return "安裝 Mixduo"
        case .installedNotEnabled: return "再一步：加入輸入方式"
        case .ready: return "Mixduo 可以使用了"
        }
    }

    private var detail: String {
        switch vm.inputMethodStatus {
        case .notInstalled: return "安裝後即可在任何 App 中中英混打"
        case .installedNotEnabled: return "到「系統設定 > 鍵盤 > 輸入方式」按「+」加入 Mixduo"
        case .ready: return "在選單列的輸入法選單切換到 Mixduo 即可開始打字"
        }
    }

    private var buttonTitle: String {
        switch vm.inputMethodStatus {
        case .notInstalled: return "安裝"
        case .installedNotEnabled: return "開啟鍵盤設定"
        case .ready: return "重新檢查"
        }
    }

    private func action() {
        switch vm.inputMethodStatus {
        case .notInstalled: vm.installToUserInputMethods()
        case .installedNotEnabled: vm.openKeyboardSettings()
        case .ready: vm.checkInstallationStatus()
        }
    }
}

private struct ChoiceTile: View {
    let title: String
    let detail: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(isSelected ? Brand.indigo : Color.secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Brand.indigo.opacity(0.12) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Brand.indigo.opacity(0.6) : Brand.hairline, lineWidth: isSelected ? 1.5 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 詞彙

private struct VocabularyPage: View {
    @ObservedObject var vm: StudioViewModel

    private enum Kind: String, CaseIterable, Identifiable {
        case chinese = "中文詞", english = "英文單字", snippet = "快捷文字"
        var id: String { rawValue }
    }

    @State private var kind: Kind = .chinese
    @State private var reading = ""
    @State private var phrase = ""
    @State private var word = ""
    @State private var trigger = "~~"
    @State private var expansion = ""
    @State private var showAll: Set<Kind> = []
    private static let preview = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 6) {
                ForEach(Kind.allCases) { k in
                    Button { kind = k } label: {
                        Text(k.rawValue)
                            .font(.system(size: 12.5, weight: kind == k ? .semibold : .regular))
                            .foregroundStyle(kind == k ? Color.white : Color.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(kind == k ? AnyShapeStyle(Brand.indigo) : AnyShapeStyle(Color.primary.opacity(0.06))))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Group {
                    Button("匯入…") { vm.importVocabulary() }
                    Button("匯出…") { vm.exportVocabulary() }
                }
                .buttonStyle(.plain).font(.system(size: 12.5)).foregroundStyle(Brand.indigo).padding(.leading, 8)
            }

            Text(hint).font(.system(size: 12)).foregroundStyle(.secondary)
            if !vm.vocabularyMessage.isEmpty { Text(vm.vocabularyMessage).font(.system(size: 12, weight: .medium)) }

            switch kind {
            case .chinese: chinese
            case .english: english
            case .snippet: snippets
            }
        }
        .onAppear { vm.vocabularyMessage = ""; vm.reloadVocabulary() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in vm.reloadVocabulary() }
    }

    private func shownCount(of total: Int) -> Int { showAll.contains(kind) ? total : min(total, Self.preview) }

    @ViewBuilder private func showAllRow(total: Int) -> some View {
        if shownCount(of: total) < total { ShowAllRow(total: total) { showAll.insert(kind) } }
    }

    private var hint: String {
        switch kind {
        case .chinese: return "打字時用 Shift + ← / → 圈選文字再按 Shift + Enter，也能直接加詞。"
        case .english: return "加入的單字會出現在英文預測中，按 Tab 補完。"
        case .snippet: return "打出觸發詞（例如 ~~mail）就會展開成完整內容。"
        }
    }

    @ViewBuilder private var chinese: some View {
        Card(title: "新增") {
            CardRow(showDivider: false) {
                HStack(spacing: 8) {
                    InlineField("注音，例如 ㄏㄨㄣˋㄉㄚˇ", text: $reading)
                    InlineField("詞彙，例如 混打", text: $phrase)
                    PrimaryButton(title: "加入", disabled: isBlank(reading) || isBlank(phrase)) {
                        vm.addChinesePhrase(reading: reading, phrase: phrase)
                        reading = ""; phrase = ""
                    }
                }
            }
        }
        Card(title: "我的中文詞 · \(vm.customChineseList.count)") {
            if vm.customChineseList.isEmpty { EmptyRow(text: "還沒有自訂詞彙") }
            ForEach(Array(vm.customChineseList.prefix(shownCount(of: vm.customChineseList.count)).enumerated()), id: \.offset) { i, item in
                CardRow(showDivider: i < vm.customChineseList.count - 1) {
                    HStack {
                        Text(item.phrase).font(.system(size: 13, weight: .medium))
                        Text(item.reading).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        DeleteButton { vm.deleteChinesePhrase(reading: item.reading, phrase: item.phrase) }
                    }
                }
            }
            showAllRow(total: vm.customChineseList.count)
        }
    }

    @ViewBuilder private var english: some View {
        Card(title: "新增") {
            CardRow(showDivider: false) {
                HStack(spacing: 8) {
                    InlineField("英文單字，例如 Kubernetes", text: $word)
                    PrimaryButton(title: "加入", disabled: isBlank(word)) {
                        vm.addEnglishWord(word: word, frequency: 60000)
                        word = ""
                    }
                }
            }
        }
        Card(title: "我的英文單字 · \(vm.customEnglishList.count)") {
            if vm.customEnglishList.isEmpty { EmptyRow(text: "還沒有自訂單字") }
            ForEach(Array(vm.customEnglishList.prefix(shownCount(of: vm.customEnglishList.count)).enumerated()), id: \.offset) { i, item in
                CardRow(showDivider: i < vm.customEnglishList.count - 1) {
                    HStack {
                        Text(item.word).font(.system(size: 13, weight: .medium))
                        Spacer()
                        DeleteButton { vm.deleteEnglishWord(word: item.word) }
                    }
                }
            }
            showAllRow(total: vm.customEnglishList.count)
        }
    }

    @ViewBuilder private var snippets: some View {
        Card(title: "新增") {
            CardRow(showDivider: false) {
                HStack(spacing: 8) {
                    InlineField("觸發詞", text: $trigger).frame(width: 130)
                    InlineField("展開內容", text: $expansion)
                    PrimaryButton(title: "加入", disabled: isBlank(trigger.replacingOccurrences(of: "~", with: "")) || isBlank(expansion)) {
                        vm.addSnippet(trigger: trigger, expansion: expansion)
                        trigger = "~~"; expansion = ""
                    }
                }
            }
        }
        Card(title: "我的快捷文字 · \(vm.customSnippetsList.count)") {
            if vm.customSnippetsList.isEmpty { EmptyRow(text: "還沒有快捷文字") }
            ForEach(Array(vm.customSnippetsList.prefix(shownCount(of: vm.customSnippetsList.count)).enumerated()), id: \.offset) { i, item in
                CardRow(showDivider: i < vm.customSnippetsList.count - 1) {
                    HStack(spacing: 12) {
                        Text(item.trigger)
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(Capsule().fill(Brand.indigo.opacity(0.14)))
                        Text(item.expansion).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        DeleteButton { vm.deleteSnippet(trigger: item.trigger) }
                    }
                }
            }
            showAllRow(total: vm.customSnippetsList.count)
        }
    }
}

// MARK: - 學習

private struct LearningPage: View {
    @ObservedObject var vm: StudioViewModel
    @State private var newExcluded = ""
    @State private var confirmClear = false
    @State private var showAllPicks = false
    @State private var showAllEnglish = false
    private static let preview = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            if !vm.learningMessage.isEmpty { Text(vm.learningMessage).font(.system(size: 12, weight: .medium)) }
            Card(title: "常用句", trailing: vm.habitualSentences.isEmpty ? nil : AnyView(
                Button("全部清除") { confirmClear = true }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.red)
            )) {
                if vm.habitualSentences.isEmpty {
                    EmptyRow(text: "還沒有學到常用句。同一句（6 字以上）送出 3 次就會記住，90 天沒用會自動忘記。")
                }
                ForEach(Array(vm.habitualSentences.enumerated()), id: \.offset) { i, record in
                    CardRow(showDivider: i < vm.habitualSentences.count - 1) {
                        HStack {
                            Text(record.sentence).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Text("\(record.count) 次").font(.system(size: 11)).foregroundStyle(.secondary)
                            DeleteButton { vm.removeHabitualSentence(record.sentence) }
                        }
                    }
                }
            }

            Card(title: "選字記憶", trailing: vm.learnedPicks.isEmpty ? nil : AnyView(
                Button("全部清除") { vm.clearSelectionMemory() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.red)
            )) {
                if vm.learnedPicks.isEmpty {
                    EmptyRow(text: "還沒有選字記憶。用 ↓ 改過的字會記住，下次同樣的注音優先出現。")
                }
                let picks = showAllPicks ? vm.learnedPicks : Array(vm.learnedPicks.prefix(Self.preview))
                ForEach(Array(picks.enumerated()), id: \.offset) { i, pick in
                    CardRow(showDivider: i < picks.count - 1 || picks.count < vm.learnedPicks.count) {
                        HStack {
                            Text(pick.word).font(.system(size: 13)).lineLimit(1)
                            Text(pick.reading).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Text("\(pick.count) 次").font(.system(size: 11)).foregroundStyle(.secondary)
                            DeleteButton { vm.forgetPick(reading: pick.reading, word: pick.word) }
                        }
                    }
                }
                if picks.count < vm.learnedPicks.count {
                    ShowAllRow(total: vm.learnedPicks.count) { showAllPicks = true }
                }
            }

            Card(title: "英文用字", trailing: vm.learnedEnglish.isEmpty ? nil : AnyView(
                Button("全部清除") { vm.clearEnglishUsage() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.red)
            )) {
                if vm.learnedEnglish.isEmpty {
                    EmptyRow(text: "還沒有英文用字記錄。常打的英文字會排得更前面，用 ↓ 選過的英文下次直接出英文。")
                }
                let words = showAllEnglish ? vm.learnedEnglish : Array(vm.learnedEnglish.prefix(Self.preview))
                ForEach(Array(words.enumerated()), id: \.offset) { i, entry in
                    CardRow(showDivider: i < words.count - 1 || words.count < vm.learnedEnglish.count) {
                        HStack {
                            Text(entry.word).font(.system(size: 13)).lineLimit(1)
                            Spacer()
                            Text("\(entry.count) 次").font(.system(size: 11)).foregroundStyle(.secondary)
                            DeleteButton { vm.forgetEnglishWord(entry.word) }
                        }
                    }
                }
                if words.count < vm.learnedEnglish.count {
                    ShowAllRow(total: vm.learnedEnglish.count) { showAllEnglish = true }
                }
            }

            Card(title: "排除詞") {
                CardRow(showDivider: !vm.excludedWords.isEmpty) {
                    HStack(spacing: 8) {
                        InlineField("不想出現在候選字的詞", text: $newExcluded)
                        PrimaryButton(title: "加入", disabled: isBlank(newExcluded)) {
                            vm.addExcludedWord(newExcluded)
                            newExcluded = ""
                        }
                    }
                }
                ForEach(Array(vm.excludedWords.enumerated()), id: \.offset) { i, word in
                    CardRow(showDivider: i < vm.excludedWords.count - 1) {
                        HStack {
                            Text(word).font(.system(size: 13))
                            Spacer()
                            DeleteButton { vm.removeExcludedWord(word) }
                        }
                    }
                }
            }

            Label("學習資料只存在這台 Mac，不會上傳。", systemImage: "lock.fill")
                .font(.system(size: 12)).foregroundStyle(.secondary)
        }
        .onAppear { vm.reloadHabits() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in vm.reloadHabits() }
        .confirmationDialog("要清除所有常用句嗎？", isPresented: $confirmClear) {
            Button("全部清除", role: .destructive) { vm.clearAllHabitualSentences() }
        } message: {
            Text("這個動作無法復原。")
        }
    }
}

// MARK: - 試打

private struct TryItPage: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 10) {
                SandboxKeyCaptureTextView(viewModel: vm)
                    .frame(minHeight: 150)
                    .background(RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).fill(Brand.card))
                    .overlay(RoundedRectangle(cornerRadius: Brand.radius, style: .continuous).strokeBorder(Brand.indigo.opacity(0.35), lineWidth: 1.5))
                if vm.hudState.isVisible && !(vm.hudState.composingText.isEmpty && vm.hudState.chineseCandidates.isEmpty) {
                    FloatingCandidateHUDView(state: vm.hudState) { index, _ in vm.selectCandidate(at: index) }
                }
                HStack {
                    Text(vm.statusBannerMessage).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(2)
                    Spacer()
                    Button("清除") { vm.clearSandbox() }.buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Brand.indigo)
                }
            }

            Card(title: "試試看") {
                ExampleRow(keys: "deve ⇥", result: "development") { vm.runScenarioEnglishTabCompletion() }
                ExampleRow(keys: "ij3", result: "我（打反也能修正）") { vm.runScenarioInvertedBopomofo() }
                ExampleRow(keys: "iphone ␣", result: "iPhone 風格英文單字，空白直接送出") { vm.runScenarioKeys("iphone ", note: "英文單字按空白直接送出。") }
                ExampleRow(keys: "3.5", result: "含分隔符號的數字原樣輸出") { vm.runScenarioKeys("3.5", note: "數字保留為數字。") }
                ExampleRow(keys: "284ru8 ␣", result: "大家（數字開頭接聲母，判為中文）") { vm.runScenarioKeys("284ru8 ", note: "數字鍵開頭但構成完整注音，判為中文。") }
                ExampleRow(keys: "uwu0 ␣", result: "一天（無聲母音節漏按空白）") { vm.runScenarioKeys("uwu0 ", note: "漏按一聲也能斷字。") }
                ExampleRow(keys: "5/4  1930", result: "數字直接輸出") { vm.runScenarioSmartNumericDate() }
                ExampleRow(keys: "tj ap6294ul4g3", result: "出門帶鑰匙（依前後文選字）", last: true) { vm.runScenarioAISelectDai() }
            }
        }
    }
}

private struct ExampleRow: View {
    let keys: String
    let result: String
    var last = false
    let action: () -> Void

    var body: some View {
        CardRow(showDivider: !last) {
            HStack(spacing: 10) {
                Text(keys)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.07)))
                Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(.secondary)
                Text(result).font(.system(size: 13))
                Spacer()
                Button(action: action) {
                    Label("示範", systemImage: "play.fill").font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Brand.indigo)
            }
        }
    }
}

// MARK: - 關於

private struct AboutPage: View {
    @ObservedObject var vm: StudioViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                BrandMark(size: 64)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Mixduo").font(.system(size: 22, weight: .bold, design: .rounded))
                    Text("中英混打注音輸入法").font(.system(size: 13)).foregroundStyle(.secondary)
                    Text("版本 \(vm.appVersion)").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }

            Card(title: "更新") {
                CardRow {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(vm.updateStatusText.isEmpty ? "目前版本 \(vm.appVersion)" : vm.updateStatusText)
                                .font(.system(size: 13, weight: .medium))
                            Text("從 GitHub 檢查是否有新版本").font(.system(size: 11.5)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let url = vm.availableUpdateURL {
                            PrimaryButton(title: "下載新版本") { NSWorkspace.shared.open(url) }
                        } else {
                            PrimaryButton(title: "檢查更新") { vm.checkForUpdates() }
                        }
                    }
                }
                ToggleRow(title: "自動檢查更新", detail: "每天最多一次，只向 GitHub 查詢版本號，不傳送任何輸入內容", isOn: $vm.settings.autoCheckUpdates, last: true)
            }

            Card(title: "隱私") {
                CardRow {
                    Label("打字內容、詞彙與學習資料都只存在這台 Mac。", systemImage: "lock.fill").font(.system(size: 13))
                }
                CardRow {
                    Label("Mixduo 不收集、不上傳任何資料；唯一的連線是檢查更新。", systemImage: "hand.raised.fill").font(.system(size: 13))
                }
                CardRow(showDivider: false) {
                    Button("在 Finder 中顯示資料夾") {
                        NSWorkspace.shared.activateFileViewerSelecting([CustomPhraseManager.defaultFileURL.deletingLastPathComponent()])
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Brand.indigo)
                    .font(.system(size: 13))
                }
            }
        }
    }
}
