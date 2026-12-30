import Foundation
import MixduoEngine

public enum CompositionMode: Equatable, Sendable {
    case inlineMarkedText    // Standard macOS client.setMarkedText(...)
    case floatingComposition // ZingIME 2.4+ "浮動組字窗" mode for Chromium/Web contenteditable
}

public struct ClientRenderCommand: Equatable, Sendable {
    public let setMarkedText: String?
    public let insertText: String?
    public let showFloatingWindow: Bool

    public init(
        setMarkedText: String? = nil,
        insertText: String? = nil,
        showFloatingWindow: Bool = false
    ) {
        self.setMarkedText = setMarkedText
        self.insertText = insertText
        self.showFloatingWindow = showFloatingWindow
    }
}

public struct FloatingCandidateState: Equatable, Sendable {
    public var isVisible: Bool
    public var compositionMode: CompositionMode
    public var composingText: String
    public var englishPrediction: String?
    public var chineseCandidates: [String]
    public var selectedCandidateIndex: Int
    public var aiRerankedBadgeVisible: Bool
    public var style = CandidateStyle()
    /// Set while the list is the symbol menu.
    public var symbolCategory: String?

    public init(
        isVisible: Bool = false,
        compositionMode: CompositionMode = .inlineMarkedText,
        composingText: String = "",
        englishPrediction: String? = nil,
        chineseCandidates: [String] = [],
        selectedCandidateIndex: Int = 0,
        aiRerankedBadgeVisible: Bool = false
    ) {
        self.isVisible = isVisible
        self.compositionMode = compositionMode
        self.composingText = composingText
        self.englishPrediction = englishPrediction
        self.chineseCandidates = chineseCandidates
        self.selectedCandidateIndex = selectedCandidateIndex
        self.aiRerankedBadgeVisible = aiRerankedBadgeVisible
    }
}

public final class FloatingCandidateController: @unchecked Sendable {
    public private(set) var state: FloatingCandidateState
    public var style: CandidateStyle {
        get { state.style }
        set { state.style = newValue }
    }

    /// Bundle identifiers where web `contenteditable` (e.g. Facebook in Chrome/Arc/Brave/Edge)
    /// prematurely commits inline `setMarkedText` upon pressing `Tab`.
    public var floatingCompositionBundleIdentifiers: Set<String> = [
        "com.google.Chrome",
        "com.google.Chrome.canary",
        "company.thebrowser.Browser",
        "com.microsoft.edgemac",
        "com.brave.Browser",
        "org.chromium.Chromium"
    ]

    public var forceFloatingComposition: Bool = false
    /// Everything sent to the app passes `applyCommit`, after the engine has learned from the traditional text.
    public var simplifiedOutput: Bool = false

    public init(state: FloatingCandidateState = FloatingCandidateState()) {
        self.state = state
    }

    public func useFloatingComposition(forBundleIdentifier bundleIdentifier: String?) -> Bool {
        if forceFloatingComposition {
            return true
        }
        guard let bundleId = bundleIdentifier else {
            return false
        }
        return floatingCompositionBundleIdentifiers.contains(bundleId)
    }

    public func configureClient(bundleIdentifier: String?) {
        let mode: CompositionMode = useFloatingComposition(forBundleIdentifier: bundleIdentifier)
            ? .floatingComposition
            : .inlineMarkedText
        state.compositionMode = mode
    }

    /// Updates the floating UI state and generates the exact IMKTextInput command for the active composition mode.
    /// In `.floatingComposition` mode, `setMarkedText` is never sent during composition so web `contenteditable`
    /// editors cannot prematurely commit on `Tab`; text is only sent via `insertText` upon final commit.
    public func applyCompositionUpdate(
        composingText: String,
        englishPrediction: String? = nil,
        chineseCandidates: [String] = [],
        selectedCandidateIndex: Int = 0,
        aiReranked: Bool = false,
        symbolCategory: String? = nil,
        bundleIdentifier: String? = nil
    ) -> ClientRenderCommand {
        if let bundleIdentifier = bundleIdentifier {
            configureClient(bundleIdentifier: bundleIdentifier)
        }

        state.composingText = composingText
        state.englishPrediction = englishPrediction
        state.chineseCandidates = chineseCandidates
        state.selectedCandidateIndex = selectedCandidateIndex
        state.aiRerankedBadgeVisible = aiReranked
        state.symbolCategory = symbolCategory

        let hasContent = !composingText.isEmpty || englishPrediction != nil || !chineseCandidates.isEmpty
        state.isVisible = hasContent

        switch state.compositionMode {
        case .inlineMarkedText:
            return ClientRenderCommand(
                setMarkedText: composingText,
                insertText: nil,
                showFloatingWindow: hasContent
            )
        case .floatingComposition:
            return ClientRenderCommand(
                setMarkedText: nil,
                insertText: nil,
                showFloatingWindow: hasContent
            )
        }
    }

    public func applyCommit(text: String, bundleIdentifier: String? = nil) -> ClientRenderCommand {
        if let bundleIdentifier = bundleIdentifier {
            configureClient(bundleIdentifier: bundleIdentifier)
        }

        state.composingText = ""
        state.englishPrediction = nil
        state.chineseCandidates = []
        state.selectedCandidateIndex = 0
        state.aiRerankedBadgeVisible = false
        state.symbolCategory = nil
        state.isVisible = false
        let text = simplifiedOutput ? SimplifiedChinese.convert(text) : text

        switch state.compositionMode {
        case .inlineMarkedText:
            return ClientRenderCommand(
                setMarkedText: nil,
                insertText: text,
                showFloatingWindow: state.isVisible
            )
        case .floatingComposition:
            return ClientRenderCommand(
                setMarkedText: nil,
                insertText: text,
                showFloatingWindow: state.isVisible
            )
        }
    }
}
