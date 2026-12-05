import Foundation

public enum ShiftTogglePolicy: String, Codable, Equatable, Sendable {
    case singleTapEitherShift // ASUS Smart IME classic style
    case doubleTapRightShift  // ZingIME default anti-misclick style
    case off                  // Shift never toggles (another toggle key is used)
}

public enum ShiftKeySide: Equatable, Sendable {
    case left   // macOS kVK_Shift = 56 (0x38)
    case right  // macOS kVK_RightShift = 60 (0x3C)

    public init?(keyCode: UInt16) {
        switch keyCode {
        case 56: self = .left
        case 60: self = .right
        default: return nil
        }
    }
}

public final class ShiftTapDetector: @unchecked Sendable {
    public var policy: ShiftTogglePolicy
    public let maxTapHoldDuration: TimeInterval
    public let maxDoubleTapInterval: TimeInterval

    private var activeShiftSide: ShiftKeySide? = nil
    private var shiftDownTimestamp: TimeInterval? = nil
    private var interruptedByOtherKey: Bool = false

    private var lastCleanTapSide: ShiftKeySide? = nil
    private var lastCleanTapUpTimestamp: TimeInterval? = nil

    public init(
        policy: ShiftTogglePolicy = .singleTapEitherShift,
        maxTapHoldDuration: TimeInterval = 0.250,
        maxDoubleTapInterval: TimeInterval = 0.350
    ) {
        self.policy = policy
        self.maxTapHoldDuration = maxTapHoldDuration
        self.maxDoubleTapInterval = maxDoubleTapInterval
    }

    public func reset() {
        activeShiftSide = nil
        shiftDownTimestamp = nil
        interruptedByOtherKey = false
        lastCleanTapSide = nil
        lastCleanTapUpTimestamp = nil
    }

    public func registerShiftDown(side: ShiftKeySide, timestamp: TimeInterval) {
        activeShiftSide = side
        shiftDownTimestamp = timestamp
        interruptedByOtherKey = false
    }

    public func registerOtherKeyDown(timestamp: TimeInterval) {
        if activeShiftSide != nil {
            interruptedByOtherKey = true
        }
        lastCleanTapSide = nil
        lastCleanTapUpTimestamp = nil
    }

    /// Returns `true` when the Shift release completes a valid mode-toggle gesture under `policy`.
    public func registerShiftUp(side: ShiftKeySide, timestamp: TimeInterval) -> Bool {
        defer {
            activeShiftSide = nil
            shiftDownTimestamp = nil
            interruptedByOtherKey = false
        }

        guard let downSide = activeShiftSide,
              downSide == side,
              let downTime = shiftDownTimestamp,
              !interruptedByOtherKey else {
            lastCleanTapSide = nil
            lastCleanTapUpTimestamp = nil
            return false
        }

        let holdDuration = timestamp - downTime
        guard holdDuration >= 0 && holdDuration <= maxTapHoldDuration else {
            lastCleanTapSide = nil
            lastCleanTapUpTimestamp = nil
            return false
        }

        switch policy {
        case .off:
            return false

        case .singleTapEitherShift:
            lastCleanTapSide = side
            lastCleanTapUpTimestamp = timestamp
            return true

        case .doubleTapRightShift:
            guard side == .right else {
                lastCleanTapSide = nil
                lastCleanTapUpTimestamp = nil
                return false
            }

            if let prevSide = lastCleanTapSide,
               prevSide == .right,
               let prevUpTime = lastCleanTapUpTimestamp,
               (timestamp - prevUpTime) <= maxDoubleTapInterval {
                lastCleanTapSide = nil
                lastCleanTapUpTimestamp = nil
                return true
            } else {
                lastCleanTapSide = .right
                lastCleanTapUpTimestamp = timestamp
                return false
            }
        }
    }
}
