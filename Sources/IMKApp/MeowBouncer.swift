import Foundation

public enum MeowLockReason: Equatable, Sendable {
    case rapidAdjacentKeyCluster
    case consonantStormWithoutVowel
}

public enum MeowBouncerDecision: Equatable, Sendable {
    case allow
    case locked(reason: MeowLockReason)
    case unlocked
}

public final class MeowBouncer: @unchecked Sendable {
    public struct KeyEventRecord: Equatable, Sendable {
        public let char: Character
        public let timestamp: TimeInterval

        public init(char: Character, timestamp: TimeInterval) {
            self.char = Character(char.lowercased())
            self.timestamp = timestamp
        }
    }

    public private(set) var isLocked: Bool = false
    public private(set) var lockReason: MeowLockReason? = nil
    public private(set) var recentEvents: [KeyEventRecord] = []

    public let rapidWindowSeconds: TimeInterval
    public let rapidThresholdCount: Int
    public let minAdjacentPairsCount: Int
    public let consonantStormThreshold: Int

    private static let qwertyCoordinates: [Character: (row: Int, col: Int)] = [
        "1": (0, 0), "2": (0, 1), "3": (0, 2), "4": (0, 3), "5": (0, 4),
        "6": (0, 5), "7": (0, 6), "8": (0, 7), "9": (0, 8), "0": (0, 9), "-": (0, 10), "=": (0, 11),
        "q": (1, 0), "w": (1, 1), "e": (1, 2), "r": (1, 3), "t": (1, 4),
        "y": (1, 5), "u": (1, 6), "i": (1, 7), "o": (1, 8), "p": (1, 9), "[": (1, 10), "]": (1, 11),
        "a": (2, 0), "s": (2, 1), "d": (2, 2), "f": (2, 3), "g": (2, 4),
        "h": (2, 5), "j": (2, 6), "k": (2, 7), "l": (2, 8), ";": (2, 9), "'": (2, 10),
        "z": (3, 0), "x": (3, 1), "c": (3, 2), "v": (3, 3), "b": (3, 4),
        "n": (3, 5), "m": (3, 6), ",": (3, 7), ".": (3, 8), "/": (3, 9)
    ]

    // Valid English vowels (a,e,i,o,u,y) or DaQian Bopomofo medials/finals/tones
    // (u,j,m,8,i,k,,,9,o,l,.,0,p,;,/,-,3,4,6,7,space)
    private static let vowelOrRhymeKeys: Set<Character> = [
        "a", "e", "i", "o", "u", "y",
        "j", "m", "8", "k", ",", "9", "l", ".", "0", "p", ";", "/", "-",
        "3", "4", "6", "7", " "
    ]

    public init(
        rapidWindowSeconds: TimeInterval = 0.180,
        rapidThresholdCount: Int = 6,
        minAdjacentPairsCount: Int = 4,
        consonantStormThreshold: Int = 7
    ) {
        self.rapidWindowSeconds = rapidWindowSeconds
        self.rapidThresholdCount = rapidThresholdCount
        self.minAdjacentPairsCount = minAdjacentPairsCount
        self.consonantStormThreshold = consonantStormThreshold
    }

    @discardableResult
    public func unlock() -> MeowBouncerDecision {
        isLocked = false
        lockReason = nil
        recentEvents.removeAll()
        return .unlocked
    }

    public func reset() {
        isLocked = false
        lockReason = nil
        recentEvents.removeAll()
    }

    public func processKey(
        char: Character,
        timestamp: TimeInterval,
        isOptionPressed: Bool = false,
        keyCode: UInt16? = nil
    ) -> MeowBouncerDecision {
        // Check unlock chord: Option + Escape (keyCode 53 or ASCII 27)
        if isOptionPressed && (keyCode == 53 || char == "\u{1B}") {
            return unlock()
        }

        if isLocked, let reason = lockReason {
            return .locked(reason: reason)
        }

        let lowerChar = Character(char.lowercased())
        recentEvents.append(KeyEventRecord(char: lowerChar, timestamp: timestamp))

        // Prune old events beyond 2 seconds to bound memory while preserving storm context
        let cutoff = timestamp - max(2.0, rapidWindowSeconds * 4)
        recentEvents.removeAll { $0.timestamp < cutoff }

        // Rule A: >= 6 rapid keystrokes within 180ms with >= 4 adjacent physical keys or repeated cluster keys
        let windowStart = timestamp - rapidWindowSeconds
        let rapidSlice = recentEvents.filter { $0.timestamp >= windowStart }
        if rapidSlice.count >= rapidThresholdCount {
            if isClusterOrAdjacentMash(rapidSlice.map(\.char)) {
                isLocked = true
                lockReason = .rapidAdjacentKeyCluster
                return .locked(reason: .rapidAdjacentKeyCluster)
            }
        }

        // Rule B: Key-down storm without valid Bopomofo/English vowel structure
        if recentEvents.count >= consonantStormThreshold {
            let tail = recentEvents.suffix(consonantStormThreshold)
            let span = (tail.last?.timestamp ?? timestamp) - (tail.first?.timestamp ?? timestamp)
            let hasVowelOrRhyme = tail.contains { Self.vowelOrRhymeKeys.contains($0.char) }
            if !hasVowelOrRhyme && span <= 1.2 {
                isLocked = true
                lockReason = .consonantStormWithoutVowel
                return .locked(reason: .consonantStormWithoutVowel)
            }
        }

        return .allow
    }

    public static func areKeysPhysicallyAdjacent(_ a: Character, _ b: Character) -> Bool {
        let ca = Character(a.lowercased())
        let cb = Character(b.lowercased())
        guard let posA = qwertyCoordinates[ca], let posB = qwertyCoordinates[cb] else {
            return false
        }
        let dRow = abs(posA.row - posB.row)
        let dCol = abs(posA.col - posB.col)
        return dRow <= 1 && dCol <= 1
    }

    private func isClusterOrAdjacentMash(_ chars: [Character]) -> Bool {
        guard chars.count >= 2 else { return false }

        var adjacentOrRepeatCount = 0
        for i in 1..<chars.count {
            if Self.areKeysPhysicallyAdjacent(chars[i - 1], chars[i]) {
                adjacentOrRepeatCount += 1
            }
        }

        if adjacentOrRepeatCount >= minAdjacentPairsCount {
            return true
        }

        // Check tight bounding box on physical keyboard (cat paw pressing a 3x3 cluster)
        let coords = chars.compactMap { Self.qwertyCoordinates[$0] }
        if coords.count >= rapidThresholdCount {
            let minRow = coords.map(\.row).min() ?? 0
            let maxRow = coords.map(\.row).max() ?? 0
            let minCol = coords.map(\.col).min() ?? 0
            let maxCol = coords.map(\.col).max() ?? 0
            if (maxRow - minRow) <= 2 && (maxCol - minCol) <= 3 {
                return true
            }
        }

        return false
    }
}
