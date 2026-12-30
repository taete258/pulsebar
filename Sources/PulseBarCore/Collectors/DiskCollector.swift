import Foundation
import IOKit

public final class DiskCollector {
    private var prevReadBytes: UInt64 = 0
    private var prevWriteBytes: UInt64 = 0
    private var lastIOTime: Date?
    private var lastCapacityTime: Date?
    private var cachedVolumeName = "Macintosh HD"
    private var cachedTotalBytes: UInt64 = 0
    private var cachedAvailableBytes: UInt64 = 0

    public init() {}

    public func sample(
        includeIOStats: Bool,
        capacityInterval: TimeInterval,
        now: Date = Date()
    ) -> DiskMetrics {
        if lastCapacityTime == nil || now.timeIntervalSince(lastCapacityTime!) >= max(5.0, capacityInterval) {
            refreshCapacity()
            lastCapacityTime = now
        }

        var m = DiskMetrics()
        m.volumeName = cachedVolumeName
        m.totalBytes = cachedTotalBytes
        m.availableBytes = cachedAvailableBytes
        m.usedBytes = SafeArithmetic.safeDelta(cachedTotalBytes, cachedAvailableBytes)

        guard includeIOStats else {
            return m
        }

        let (totalRead, totalWrite) = Self.readBlockStorageBytes()
        if let prevTime = lastIOTime {
            let elapsed = now.timeIntervalSince(prevTime)
            let dRead = SafeArithmetic.safeDelta(totalRead, prevReadBytes)
            let dWrite = SafeArithmetic.safeDelta(totalWrite, prevWriteBytes)
            m.readBytesPerSec = SafeArithmetic.safeRatePerSecond(delta: dRead, elapsed: elapsed)
            m.writeBytesPerSec = SafeArithmetic.safeRatePerSecond(delta: dWrite, elapsed: elapsed)
        }
        prevReadBytes = totalRead
        prevWriteBytes = totalWrite
        lastIOTime = now

        return m
    }

    private func refreshCapacity() {
        let rootURL = URL(fileURLWithPath: "/")
        guard let values = try? rootURL.resourceValues(forKeys: [
            .volumeNameKey,
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]) else {
            return
        }
        if let name = values.volumeName {
            cachedVolumeName = StringSanitizer.sanitize(name, maxLength: 32, fallback: "Macintosh HD")
        }
        if let total = values.volumeTotalCapacity, total > 0 {
            cachedTotalBytes = UInt64(total)
        }
        if let availImportant = values.volumeAvailableCapacityForImportantUsage, availImportant >= 0 {
            cachedAvailableBytes = min(cachedTotalBytes, UInt64(availImportant))
        } else if let avail = values.volumeAvailableCapacity, avail >= 0 {
            cachedAvailableBytes = min(cachedTotalBytes, UInt64(avail))
        }
    }

    private static func readBlockStorageBytes() -> (read: UInt64, write: UInt64) {
        var iterator: io_iterator_t = IO_OBJECT_NULL
        let kr = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOBlockStorageDriver"),
            &iterator
        )
        guard kr == KERN_SUCCESS, iterator != IO_OBJECT_NULL else {
            return (0, 0)
        }
        defer { IOObjectRelease(iterator) }

        var sumRead: UInt64 = 0
        var sumWrite: UInt64 = 0

        var service = IOIteratorNext(iterator)
        while service != IO_OBJECT_NULL {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any],
                  let stats = dict["Statistics"] as? [String: Any] else {
                continue
            }
            if let r = (stats["Bytes (Read)"] as? NSNumber)?.uint64Value {
                sumRead &+= r
            }
            if let w = (stats["Bytes (Write)"] as? NSNumber)?.uint64Value {
                sumWrite &+= w
            }
        }
        return (sumRead, sumWrite)
    }
}
