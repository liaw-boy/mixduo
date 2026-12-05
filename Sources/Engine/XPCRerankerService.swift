import Foundation
import CoreML

/// Confidence gate that decides whether N-gram top-2 candidates require ANE AI disambiguation.
public struct ConfidenceGate: Sendable {
    public let defaultMarginThreshold: Double

    public init(defaultMarginThreshold: Double = 1.5) {
        self.defaultMarginThreshold = defaultMarginThreshold
    }

    public func shouldInvokeAI(
        reading: String,
        top1Score: Double,
        top2Score: Double,
        marginThreshold: Double = 1.5
    ) -> Bool {
        if ANEHomophoneReranker.confusionGroups[reading] != nil {
            return true
        }
        return abs(top1Score - top2Score) < marginThreshold
    }
}

/// Thread-safe LRU cache mapping `(prefixContext, reading, suffixContext)` to the winning candidate.
public final class RerankerLRUCache: @unchecked Sendable {
    public struct CacheKey: Hashable, Sendable {
        public let prefixContext: String
        public let reading: String
        public let suffixContext: String

        public init(prefixContext: String, reading: String, suffixContext: String) {
            self.prefixContext = prefixContext
            self.reading = reading
            self.suffixContext = suffixContext
        }
    }

    public let capacity: Int
    private let lock = NSLock()
    private var storage: [CacheKey: String] = [:]
    private var accessOrder: [CacheKey] = []

    public init(capacity: Int = 512) {
        self.capacity = max(1, capacity)
    }

    public var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage.count
    }

    public func get(_ key: CacheKey) -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard let value = storage[key] else {
            return nil
        }
        if let idx = accessOrder.firstIndex(of: key) {
            accessOrder.remove(at: idx)
        }
        accessOrder.append(key)
        return value
    }

    public func get(prefixContext: String, reading: String, suffixContext: String) -> String? {
        return get(CacheKey(prefixContext: prefixContext, reading: reading, suffixContext: suffixContext))
    }

    public func set(_ key: CacheKey, value: String) {
        lock.lock()
        defer { lock.unlock() }
        if storage[key] != nil {
            if let idx = accessOrder.firstIndex(of: key) {
                accessOrder.remove(at: idx)
            }
        } else if storage.count >= capacity, let oldest = accessOrder.first {
            accessOrder.removeFirst()
            storage.removeValue(forKey: oldest)
        }
        storage[key] = value
        accessOrder.append(key)
    }

    public func set(prefixContext: String, reading: String, suffixContext: String, winner: String) {
        set(CacheKey(prefixContext: prefixContext, reading: reading, suffixContext: suffixContext), value: winner)
    }

    public func clear() {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll(keepingCapacity: false)
        accessOrder.removeAll(keepingCapacity: false)
    }
}

/// Manages CoreML ANE model lifecycle, memory reclamation, caching, and telemetry.
public final class ANERerankerLifecycleManager: @unchecked Sendable {
    private let lock = NSLock()
    private let modelURL: URL?
    private let computeUnits: MLComputeUnits

    public let confidenceGate: ConfidenceGate
    public let cache: RerankerLRUCache

    public var idleTimeoutSeconds: TimeInterval = 180.0
    public var maxContextChars: Int = 16
    public private(set) var lastActivityTimestamp: TimeInterval = Date().timeIntervalSince1970
    public private(set) var autoUnloadCount: Int = 0

    public private(set) var isEnabled: Bool
    public private(set) var backend: ANECoreMLBackend?

    public private(set) var totalEvaluations: Int = 0
    public private(set) var cacheHits: Int = 0
    public private(set) var aneInvocations: Int = 0

    public var isModelLoaded: Bool {
        lock.lock()
        defer { lock.unlock() }
        return backend != nil
    }

    public init(
        modelURL: URL? = nil,
        computeUnits: MLComputeUnits = .cpuAndNeuralEngine,
        cacheCapacity: Int = 512,
        confidenceGate: ConfidenceGate = ConfidenceGate(),
        enabledByDefault: Bool = true
    ) {
        self.modelURL = modelURL
        self.computeUnits = computeUnits
        self.confidenceGate = confidenceGate
        self.cache = RerankerLRUCache(capacity: cacheCapacity)
        self.isEnabled = enabledByDefault
        self.lastActivityTimestamp = Date().timeIntervalSince1970
        if enabledByDefault {
            self.backend = ANECoreMLBackend(modelURL: modelURL, computeUnits: computeUnits)
        } else {
            self.backend = nil
        }
    }

    /// Loads or re-enables the CoreML ANE backend.
    public func enable() {
        lock.lock()
        defer { lock.unlock() }
        isEnabled = true
        lastActivityTimestamp = Date().timeIntervalSince1970
        if backend == nil {
            backend = ANECoreMLBackend(modelURL: modelURL, computeUnits: computeUnits)
        }
    }

    /// Unloads the CoreML ANE backend to reclaim ~400MB memory and flushes the LRU cache.
    public func disable() {
        lock.lock()
        isEnabled = false
        backend = nil
        lock.unlock()
        cache.clear()
    }

    /// Unloads the CoreML ANE backend if idle duration exceeds idleTimeoutSeconds.
    @discardableResult
    public func unloadIfIdle(now: TimeInterval = Date().timeIntervalSince1970) -> Bool {
        lock.lock()
        if isEnabled, backend != nil, (now - lastActivityTimestamp) >= idleTimeoutSeconds {
            backend = nil
            autoUnloadCount += 1
            lock.unlock()
            cache.clear()
            return true
        }
        lock.unlock()
        return false
    }

    /// Responds to system memory pressure by immediately unloading the CoreML ANE backend and clearing cache.
    public func handleMemoryPressure() {
        lock.lock()
        backend = nil
        autoUnloadCount += 1
        lock.unlock()
        cache.clear()
    }

    public func resetTelemetry() {
        lock.lock()
        defer { lock.unlock() }
        totalEvaluations = 0
        cacheHits = 0
        aneInvocations = 0
    }

    /// Evaluates homophone candidates for a single slot using ConfidenceGate, LRU cache, and ANE backend.
    public func evaluateCandidate(
        prefixContext: String,
        reading: String,
        candidates: [String],
        suffixContext: String,
        top1Score: Double = 0.0,
        top2Score: Double = 0.0,
        marginThreshold: Double = 1.5
    ) -> String? {
        lock.lock()
        guard isEnabled else {
            lock.unlock()
            return nil
        }
        lastActivityTimestamp = Date().timeIntervalSince1970
        if backend == nil {
            backend = ANECoreMLBackend(modelURL: modelURL, computeUnits: computeUnits)
        }
        guard let activeBackend = backend else {
            lock.unlock()
            return nil
        }
        totalEvaluations += 1
        lock.unlock()

        guard confidenceGate.shouldInvokeAI(
            reading: reading,
            top1Score: top1Score,
            top2Score: top2Score,
            marginThreshold: marginThreshold
        ) else {
            return nil // no strong signal: keep the composer's word
        }

        if let cached = cache.get(prefixContext: prefixContext, reading: reading, suffixContext: suffixContext),
           candidates.contains(cached) {
            lock.lock()
            cacheHits += 1
            lock.unlock()
            return cached
        }

        lock.lock()
        aneInvocations += 1
        lock.unlock()

        let scores = activeBackend.scoreCandidates(
            prefixContext: prefixContext,
            candidates: candidates,
            suffixContext: suffixContext
        )

        // 2.0, as in HomophoneRefiner: the scorer's default 1.0 for 的 is no evidence and would undo 記得/覺得.
        guard let best = scores.max(by: { $0.value < $1.value }), best.value >= 2.0 else {
            return nil // scorer has no opinion: keep the composer's word
        }

        cache.set(
            prefixContext: prefixContext,
            reading: reading,
            suffixContext: suffixContext,
            winner: best.key
        )
        return best.key
    }

    /// Re-evaluates all ambiguous slots in a sentence buffer using bounded context and lazy ANE reloading.
    @discardableResult
    public func rerankSentence(segments: inout [String], ambiguousSlots: [AmbiguousSlot]) -> Bool {
        lock.lock()
        guard isEnabled else {
            lock.unlock()
            return false
        }
        if backend == nil {
            backend = ANECoreMLBackend(modelURL: modelURL, computeUnits: computeUnits)
        }
        lock.unlock()

        guard !ambiguousSlots.isEmpty, segments.count > 1 else {
            return false
        }

        var modified = false
        for slot in ambiguousSlots {
            guard slot.segmentIndex >= 0 && slot.segmentIndex < segments.count else { continue }
            // Slots are made per reading; a character outside the group (像 for ㄒㄧㄤˋ) is not ours to change.
            guard slot.candidates.contains(segments[slot.segmentIndex])
                    || ANEHomophoneReranker.mayReplace(segments[slot.segmentIndex], reading: slot.reading) else { continue }
            if (segments.count - 1 - slot.segmentIndex) > maxContextChars {
                continue
            }
            let prefix = String(segments[0..<slot.segmentIndex].joined().suffix(maxContextChars))
            let suffix = String(((slot.segmentIndex + 1 < segments.count)
                ? segments[(slot.segmentIndex + 1)..<segments.count].joined()
                : "").prefix(maxContextChars))

            if let winner = evaluateCandidate(
                prefixContext: prefix,
                reading: slot.reading,
                candidates: slot.candidates,
                suffixContext: suffix
            ), segments[slot.segmentIndex] != winner {
                segments[slot.segmentIndex] = winner
                modified = true
            }
        }

        return modified
    }
}
