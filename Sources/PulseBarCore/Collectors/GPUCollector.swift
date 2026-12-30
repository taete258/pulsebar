import Foundation
import IOKit

public final class GPUCollector {
    public init() {}

    public func sample() -> GPUMetrics {
        var metrics = GPUMetrics()

        var iterator: io_iterator_t = IO_OBJECT_NULL
        let kr = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        )
        guard kr == KERN_SUCCESS, iterator != IO_OBJECT_NULL else {
            return metrics
        }
        defer { IOObjectRelease(iterator) }

        var service = IOIteratorNext(iterator)
        while service != IO_OBJECT_NULL {
            defer {
                IOObjectRelease(service)
                service = IOIteratorNext(iterator)
            }

            var propsRef: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let dict = propsRef?.takeRetainedValue() as? [String: Any] else {
                continue
            }

            if let model = dict["model"] as? String, !model.isEmpty {
                metrics.modelName = StringSanitizer.sanitize(model, maxLength: 48, fallback: "Apple GPU")
            } else if let modelData = dict["model"] as? Data,
                      let raw = String(data: modelData, encoding: .utf8) {
                metrics.modelName = StringSanitizer.sanitize(raw, maxLength: 48, fallback: "Apple GPU")
            }

            if let cores = dict["gpu-core-count"] as? NSNumber {
                metrics.coreCount = max(0, min(256, cores.intValue))
            }

            if let perf = dict["PerformanceStatistics"] as? [String: Any] {
                let deviceUtil = (perf["Device Utilization %"] as? NSNumber)?.doubleValue
                    ?? (perf["Renderer Utilization %"] as? NSNumber)?.doubleValue
                    ?? (perf["GPU Activity(%)"] as? NSNumber)?.doubleValue
                    ?? 0.0
                metrics.utilizationPercent = max(
                    metrics.utilizationPercent,
                    SafeArithmetic.clampFinite(deviceUtil, min: 0, max: 100)
                )

                if let mem = (perf["In use system memory"] as? NSNumber)?.uint64Value
                    ?? (perf["vramUsedBytes"] as? NSNumber)?.uint64Value {
                    metrics.inUseMemoryBytes = max(metrics.inUseMemoryBytes, mem)
                }
            }
        }

        return metrics
    }
}
