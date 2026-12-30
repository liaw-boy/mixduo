import AppKit
import SwiftUI
import MixduoEngine

public struct FloatingCandidateHUDView: View {
    public let state: FloatingCandidateState
    public let onSelectCandidate: ((Int, String) -> Void)?

    private static let pageSize = DualTrackEngine.candidatePageSize

    public init(state: FloatingCandidateState, onSelectCandidate: ((Int, String) -> Void)? = nil) {
        self.state = state
        self.onSelectCandidate = onSelectCandidate
    }

    /// Fonts and spacing follow the candidate text size setting; standard is 1.
    private func scaled(_ value: CGFloat) -> CGFloat { value * state.style.textSize.scale }

    private var currentPageIndex: Int {
        guard !state.chineseCandidates.isEmpty else { return 0 }
        return max(0, state.selectedCandidateIndex) / Self.pageSize
    }

    private var totalPages: Int {
        guard !state.chineseCandidates.isEmpty else { return 0 }
        return (state.chineseCandidates.count + Self.pageSize - 1) / Self.pageSize
    }

    private var currentPageSlice: [(globalIndex: Int, pageRelIndex: Int, text: String)] {
        guard !state.chineseCandidates.isEmpty else { return [] }
        let start = currentPageIndex * Self.pageSize
        let end = min(start + Self.pageSize, state.chineseCandidates.count)
        guard start < end else { return [] }
        return (start..<end).map { globalIdx in
            (globalIndex: globalIdx, pageRelIndex: globalIdx - start, text: state.chineseCandidates[globalIdx])
        }
    }

    public var body: some View {
        compositionContent
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(.ultraThinMaterial)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.24), radius: 12, x: 0, y: 6)
    }

    private var showsComposingHeader: Bool {
        state.compositionMode == .floatingComposition ||
        (state.chineseCandidates.isEmpty && (state.englishPrediction ?? "").isEmpty)
    }

    private var compositionContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if showsComposingHeader || !(state.englishPrediction ?? "").isEmpty {
                HStack(spacing: 10) {
                    if showsComposingHeader {
                        Text(state.composingText.isEmpty ? " " : state.composingText)
                            .font(.system(size: scaled(16), weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    if let prediction = state.englishPrediction, !prediction.isEmpty {
                        HStack(spacing: 5) {
                            Text("Tab")
                                .font(.system(size: scaled(10.5), weight: .bold, design: .monospaced))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.accentColor.opacity(0.18))
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.8)
                                )
                                .foregroundStyle(Color.accentColor)

                            Text(prediction)
                                .lineLimit(1)
                                .font(.system(size: scaled(13.5), weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.leading, showsComposingHeader ? 2 : 0)
                    }
                }
            }

            if !state.chineseCandidates.isEmpty {
                if showsComposingHeader || !(state.englishPrediction ?? "").isEmpty {
                    Divider()
                        .opacity(0.5)
                }

                if state.style.layout == .vertical {
                    VStack(alignment: .leading, spacing: 3) { candidateList }
                } else {
                    HStack(spacing: 6) { candidateList }
                }
            }
        }
    }

    @ViewBuilder private var candidateList: some View {
        ForEach(currentPageSlice, id: \.globalIndex) { item in
            CandidateCell(
                key: state.style.keyLabel(at: item.pageRelIndex),
                text: item.text,
                isSelected: item.globalIndex == state.selectedCandidateIndex,
                fillsRow: state.style.layout == .vertical,
                scale: state.style.textSize.scale
            )
            .onTapGesture { onSelectCandidate?(item.globalIndex, item.text) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onSelectCandidate?(item.globalIndex, item.text) }
        }

        if let hint {
            Text(hint)
                .font(.system(size: scaled(10.5), weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .fixedSize()
                .padding(.leading, 6)
        }
    }

    private var hint: String? {
        let page = totalPages > 1 ? "第 \(currentPageIndex + 1)/\(totalPages) 頁 · Space 換頁" : nil
        guard let category = state.symbolCategory else { return page }
        return [category, page, "` 換類別"].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct CandidateCell: View {
    let key: String
    let text: String
    let isSelected: Bool
    let fillsRow: Bool
    let scale: CGFloat

    var body: some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 11 * scale, weight: .semibold, design: .monospaced))
                .foregroundStyle(isSelected ? Color.white.opacity(0.9) : .secondary)
                .fixedSize()

            // One line: a candidate too long for the screen ends in … instead of growing the window.
            Text(text)
                .font(.system(size: 14 * scale, weight: isSelected ? .bold : .regular))
                .foregroundStyle(isSelected ? Color.white : .primary)
                .lineLimit(1)
        }
        .frame(maxWidth: fillsRow ? .infinity : nil, alignment: .leading)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.05))
        )
        .contentShape(Rectangle())
    }
}

/// The candidate window never becomes key, so without this the first click would only be swallowed.
private final class ClickThroughHostingView: NSHostingView<FloatingCandidateHUDView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One window for the whole process: only one client has the keyboard, and a list left open by another
/// client can then never stay behind on the screen.
@MainActor
public final class FloatingCandidatePanel: NSPanel {
    public static let shared = FloatingCandidatePanel()

    private let hostingView: NSHostingView<FloatingCandidateHUDView>
    private weak var owner: AnyObject?

    override public var canBecomeKey: Bool { false }

    init() {
        self.hostingView = ClickThroughHostingView(rootView: FloatingCandidateHUDView(state: FloatingCandidateState()))

        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 72),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        self.isFloatingPanel = true
        self.level = .popUpMenu
        self.backgroundColor = .clear
        self.isOpaque = false
        self.hasShadow = false
        self.hidesOnDeactivate = false  // only `hide` may take it away, or `isVisible` there is wrong
        self.ignoresMouseEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.contentView = hostingView
    }

    /// Shows `state` below `caret`. The window is exactly as large as what is drawn, and takes clicks only while
    /// it lists candidates, so it never covers the app with an area that looks empty.
    public func show(_ state: FloatingCandidateState, at caret: NSRect?, owner: AnyObject, onSelect: @escaping (Int, String) -> Void) {
        // An app that reports no caret must not get the window where another app last had it.
        let current = owner === self.owner ? frame.origin : nil
        self.owner = owner
        hostingView.rootView = FloatingCandidateHUDView(state: state, onSelectCandidate: onSelect)
        let screens = NSScreen.screens.map { CandidatePanelPlacement.Screen(frame: $0.frame, visible: $0.visibleFrame) }
        let target = CandidatePanelPlacement.frame(size: hostingView.fittingSize, caret: caret, current: current, screens: screens)
        setFrame(target, display: true)
        if ignoresMouseEvents != state.chineseCandidates.isEmpty { ignoresMouseEvents.toggle() }
        orderFrontRegardless()
    }

    /// Hides the window if `owner` is the one showing it or that one is gone; nil hides it whoever that is.
    public func hide(owner: AnyObject? = nil) {
        guard isVisible, owner == nil || self.owner == nil || owner === self.owner else { return }  // runs on every key typed
        ignoresMouseEvents = true
        orderOut(nil)
    }
}
