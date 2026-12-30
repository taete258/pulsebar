import Foundation
import Darwin
import CSysBridge

public final class MemoryCollector {
    private let totalPhysicalBytes: UInt64
    private let pageSize: UInt64

    public init() {
        self.totalPhysicalBytes = CPUCollector.readSysctlUInt64("hw.memsize")
        let ps = pb_kernel_page_size()
        self.pageSize = ps > 0 ? ps : 16_384
    }

    public func sample() -> MemoryMetrics {
        var m = MemoryMetrics()
        m.totalBytes = totalPhysicalBytes

        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)

        let kr = withUnsafeMutablePointer(to: &stats) { ptr -> kern_return_t in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, intPtr, &count)
            }
        }

        if kr == KERN_SUCCESS {
            let active = UInt64(stats.active_count) * pageSize
            let wired = UInt64(stats.wire_count) * pageSize
            let compressed = UInt64(stats.compressor_page_count) * pageSize
            let cached = (UInt64(stats.external_page_count) + UInt64(stats.purgeable_count)) * pageSize
            // Match Activity Monitor "Memory Used" = App Memory (internal - purgeable) + Wired + Compressed
            let internalPages = UInt64(stats.internal_page_count)
            let purgeablePages = UInt64(stats.purgeable_count)
            let appMemory = SafeArithmetic.safeDelta(internalPages, purgeablePages) * pageSize

            m.activeBytes = appMemory > 0 ? appMemory : active
            m.wiredBytes = wired
            m.compressedBytes = compressed
            m.cachedFilesBytes = cached
            let used = m.activeBytes + wired + compressed
            m.usedBytes = min(totalPhysicalBytes, used)
        }

        var swap = xsw_usage()
        var swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 {
            m.swapTotalBytes = swap.xsu_total
            m.swapUsedBytes = swap.xsu_used
        }

        let level = CPUCollector.readSysctlInt("kern.memorystatus_vm_pressure_level")
        switch level {
        case 4:
            m.pressureLevel = .critical
        case 2:
            m.pressureLevel = .warning
        default:
            m.pressureLevel = .normal
        }

        return m
    }
}
