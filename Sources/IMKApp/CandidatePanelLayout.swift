import CoreGraphics
import MixduoEngine

public enum CandidateTextSize: String, Codable, CaseIterable, Sendable {
    case small, standard, large

    /// Multiplies every font size in the candidate window; `standard` is the original look.
    var scale: CGFloat {
        switch self {
        case .small: return 0.86
        case .standard: return 1
        case .large: return 1.35
        }
    }
}

public enum CandidateLayout: String, Codable, CaseIterable, Sendable {
    case horizontal, vertical
}

/// How the candidate window looks; set from the settings, independent of what is being typed.
public struct CandidateStyle: Equatable, Sendable {
    public var textSize: CandidateTextSize = .standard
    public var layout: CandidateLayout = .horizontal
    public var homeRowKeys = false

    public init() {}

    /// The key that picks the candidate at `position` on the page (the digits keep working with home-row keys on).
    func keyLabel(at position: Int) -> String {
        guard homeRowKeys else { return "\(position + 1)" }
        return String(PunctuationAndSymbolTable.homeRowKeys[position])
    }
}

/// Where a candidate window goes. Pure geometry in AppKit screen coordinates (origin at the bottom left).
enum CandidatePanelPlacement {
    struct Screen { let frame: CGRect, visible: CGRect }

    /// `caret` is the line rectangle the client reported; nil (or not finite) keeps `current` where it is,
    /// or without one uses the bottom centre of the first screen.
    static func frame(size: CGSize, caret: CGRect?, current: CGPoint?, screens: [Screen], margin: CGFloat = 4) -> CGRect {
        let caret = caret.flatMap { [$0.minX, $0.minY, $0.height].allSatisfy(\.isFinite) ? $0 : nil }
        let fallback = screens.first.map { CGPoint(x: $0.visible.midX - size.width / 2, y: $0.visible.minY + 80) } ?? .zero
        let current = current ?? fallback
        let anchor = caret?.origin ?? current
        guard let visible = screen(for: anchor, in: screens)?.visible else { return CGRect(origin: anchor, size: size) }

        let width = min(size.width, visible.width - margin * 2)
        let height = min(size.height, visible.height - margin * 2)
        var origin = current
        if let caret {
            origin = CGPoint(x: caret.minX, y: caret.minY - height - 6)
            if origin.y < visible.minY { origin.y = caret.minY + max(24, caret.height + 6) }
        }
        origin.x = max(min(origin.x, visible.maxX - width - margin), visible.minX + margin)
        origin.y = max(min(origin.y, visible.maxY - height - margin), visible.minY + margin)
        return CGRect(x: origin.x, y: origin.y, width: width, height: height)
    }

    /// The screen holding the point, or the nearest one: a caret on the very edge belongs to no frame.
    private static func screen(for point: CGPoint, in screens: [Screen]) -> Screen? {
        func distance(_ r: CGRect) -> CGFloat {
            hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY))
        }
        return screens.first { $0.frame.contains(point) } ?? screens.min { distance($0.frame) < distance($1.frame) }
    }
}
