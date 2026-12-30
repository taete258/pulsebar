import Foundation

public struct SafeArithmetic {
    /// Unsigned counter subtraction immune to counter wraparound or interface reset underflow.
    @inlinable
    public static func safeDelta(_ current: UInt64, _ previous: UInt64) -> UInt64 {
        guard current >= previous else { return 0 }
        return current - previous
    }

    /// Computes rate per second safely, rejecting tiny/negative intervals and non-finite results.
    @inlinable
    public static func safeRatePerSecond(delta: UInt64, elapsed: TimeInterval) -> Double {
        guard elapsed >= 0.05, elapsed.isFinite else { return 0.0 }
        let rate = Double(delta) / elapsed
        return rate.isFinite && rate >= 0.0 ? rate : 0.0
    }

    /// Clamps a floating-point value to [min, max], replacing NaN or +/-Infinity with fallback (min).
    @inlinable
    public static func clampFinite(_ value: Double, min minVal: Double, max maxVal: Double, fallback: Double? = nil) -> Double {
        guard value.isFinite else { return fallback ?? minVal }
        if value < minVal { return minVal }
        if value > maxVal { return maxVal }
        return value
    }

    @inlinable
    public static func clampFiniteFloat(_ value: Float, min minVal: Float, max maxVal: Float) -> Float {
        guard value.isFinite else { return minVal }
        if value < minVal { return minVal }
        if value > maxVal { return maxVal }
        return value
    }
}
