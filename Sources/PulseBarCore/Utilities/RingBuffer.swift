import Foundation

/// Fixed-capacity circular buffer with O(1) push and zero heap allocations during steady-state operation.
public struct RingBuffer: Sendable {
    private var storage: ContiguousArray<Float>
    private var writeIndex: Int = 0
    public private(set) var count: Int = 0
    public let capacity: Int

    public init(capacity: Int) {
        let safeCap = max(2, min(capacity, 21_600)) // Cap at 21,600 samples (~84 KB max)
        self.capacity = safeCap
        self.storage = ContiguousArray<Float>(repeating: 0, count: safeCap)
    }

    public mutating func push(_ value: Float) {
        let sanitized = value.isFinite ? value : 0
        storage[writeIndex] = sanitized
        writeIndex = (writeIndex + 1) % capacity
        if count < capacity {
            count += 1
        }
    }

    public mutating func clear() {
        writeIndex = 0
        count = 0
    }

    /// Returns the most recent `limit` samples in chronological order (oldest -> newest).
    public func recent(_ limit: Int? = nil) -> [Float] {
        guard count > 0 else { return [] }
        let take = min(count, max(1, limit ?? count))
        var result = [Float]()
        result.reserveCapacity(take)

        let startOffset = (writeIndex - take + capacity) % capacity
        for i in 0..<take {
            let idx = (startOffset + i) % capacity
            result.append(storage[idx])
        }
        return result
    }

    public var latest: Float {
        guard count > 0 else { return 0 }
        let idx = (writeIndex - 1 + capacity) % capacity
        return storage[idx]
    }
}
