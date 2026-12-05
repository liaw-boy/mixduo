import AppKit
import SwiftUI

/// Brief 中 / 英 badge next to the caret when Shift switches between mixed and pure-English typing,
/// so the user can see which mode is active (the input menu icon alone is easy to miss).
@MainActor
final class ModeIndicatorPanel: NSPanel {
    static let shared = ModeIndicatorPanel()
    static let visibleSeconds: TimeInterval = 0.9

    private let hostingView = NSHostingView(rootView: ModeBadge(label: "中"))
    private var hideWork: DispatchWorkItem?

    private init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 36, height: 30),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .popUpMenu
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        contentView = hostingView
    }

    /// Shows `label` just below `caret` (screen coordinates), or at the screen's center when the app
    /// does not report a caret position.
    func show(_ label: String, near caret: NSPoint?) {
        hostingView.rootView = ModeBadge(label: label)
        let size = hostingView.fittingSize
        let screen = NSScreen.screens.first { caret.map($0.frame.contains) ?? false } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 800, height: 600)
        var origin = caret.map { NSPoint(x: $0.x, y: $0.y - size.height - 6) }
            ?? NSPoint(x: visible.midX - size.width / 2, y: visible.midY)
        origin.x = min(max(origin.x, visible.minX + 4), visible.maxX - size.width - 4)
        origin.y = min(max(origin.y, visible.minY + 4), visible.maxY - size.height - 4)
        setFrame(NSRect(origin: origin, size: size), display: true)
        orderFrontRegardless()

        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.orderOut(nil) }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.visibleSeconds, execute: work)
    }
}

private struct ModeBadge: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(.white)
            .frame(minWidth: 30, minHeight: 28)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Brand.indigo))
            .accessibilityLabel(label == "英" ? "純英文模式" : "中英混打模式")
    }
}
