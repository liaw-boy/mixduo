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
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.32),
                            Color.indigo.opacity(state.aiRerankedBadgeVisible ? 0.55 : 0.18)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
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
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    if let prediction = state.englishPrediction, !prediction.isEmpty {
                        HStack(spacing: 5) {
                            Text("Tab")
                                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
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
                                .font(.system(size: 13.5, weight: .medium, design: .monospaced))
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

                HStack(spacing: 6) {
                    ForEach(currentPageSlice, id: \.globalIndex) { item in
                        let isSelected = (item.globalIndex == state.selectedCandidateIndex)
                        HStack(spacing: 4) {
                            Text("\(item.pageRelIndex + 1)")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(isSelected ? Color.white.opacity(0.9) : .secondary)

                            Text(item.text)
                                .font(.system(size: 14, weight: isSelected ? .bold : .regular))
                                .foregroundStyle(isSelected ? Color.white : .primary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(isSelected ? Color.accentColor : Color.primary.opacity(0.05))
                        )
                        .onTapGesture {
                            onSelectCandidate?(item.globalIndex, item.text)
                        }
                    }

                    if totalPages > 1 {
                        Text("第 \(currentPageIndex + 1)/\(totalPages) 頁 · Space 換頁")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 6)
                    }
                }
            }
        }
    }
}

@MainActor
public final class FloatingCandidatePanel: NSPanel {
    public static let shared = FloatingCandidatePanel()

    private let hostingView: NSHostingView<FloatingCandidateHUDView>

    public init(state: FloatingCandidateState = FloatingCandidateState()) {
        let rootView = FloatingCandidateHUDView(state: state)
        self.hostingView = NSHostingView(rootView: rootView)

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
        self.ignoresMouseEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        self.contentView = hostingView
    }

    public func update(with state: FloatingCandidateState, at cursorOrigin: NSPoint? = nil) {
        hostingView.rootView = FloatingCandidateHUDView(state: state)
        let fitting = hostingView.fittingSize
        let targetSize = NSSize(width: max(fitting.width, 180), height: max(fitting.height, 44))

        if let origin = cursorOrigin {
            var x = origin.x
            var y = origin.y - targetSize.height - 6
            let screenFrame = NSScreen.screens.first(where: { $0.frame.contains(origin) })?.visibleFrame
                ?? NSScreen.main?.visibleFrame
            if let visible = screenFrame {
                if y < visible.minY {
                    y = origin.y + 24
                }
                x = min(max(x, visible.minX + 4), visible.maxX - targetSize.width - 4)
            }
            setFrame(NSRect(origin: NSPoint(x: x, y: y), size: targetSize), display: true)
        } else {
            var currentFrame = frame
            currentFrame.size = targetSize
            setFrame(currentFrame, display: true)
        }

        if state.isVisible {
            orderFrontRegardless()
        } else {
            orderOut(nil)
        }
    }
}
