import Foundation
import Darwin
import CSysBridge

public final class CPUCollector {
    private struct CoreTicks {
        var user: UInt64
        var system: UInt64
        var nice: UInt64
        var idle: UInt64
    }

    private var previousCores: [CoreTicks] = []
    public let performanceCoreCount: Int
    public let efficiencyCoreCount: Int
    public let machineModel: String
    public let chipName: String

    public init() {
        self.performanceCoreCount = Self.readSysctlInt("hw.perflevel0.physicalcpu")
        self.efficiencyCoreCount = Self.readSysctlInt("hw.perflevel1.physicalcpu")
        self.machineModel = StringSanitizer.sanitize(Self.readSysctlString("hw.model"), maxLength: 48, fallback: "Mac")
        let brand = Self.readSysctlString("machdep.cpu.brand_string")
        self.chipName = StringSanitizer.sanitize(brand, maxLength: 48, fallback: "Apple Silicon")
    }

    public func sample(includePerCore: Bool) -> CPUMetrics {
        var metrics = CPUMetrics()
        metrics.performanceCoreCount = performanceCoreCount
        metrics.efficiencyCoreCount = efficiencyCoreCount

        var loads = [Double](repeating: 0, count: 3)
        if getloadavg(&loads, 3) == 3 {
            metrics.loadAvg1 = SafeArithmetic.clampFinite(loads[0], min: 0, max: 999)
            metrics.loadAvg5 = SafeArithmetic.clampFinite(loads[1], min: 0, max: 999)
            metrics.loadAvg15 = SafeArithmetic.clampFinite(loads[2], min: 0, max: 999)
        }

        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0

        let kr = host_processor_info(
            mach_host_self(),
            PROCESSOR_CPU_LOAD_INFO,
            &numCPUs,
            &cpuInfo,
            &numCPUInfo
        )

        guard kr == KERN_SUCCESS, let info = cpuInfo, numCPUs > 0 else {
            return metrics
        }
        // CRITICAL: Always deallocate out-of-line Mach VM memory allocated by host_processor_info
        defer {
            let byteSize = Int(numCPUInfo) * MemoryLayout<integer_t>.stride
            pb_vm_deallocate(UnsafeMutableRawPointer(info), byteSize)
        }

        let coreCount = min(Int(numCPUs), 128)
        let stride = Int(CPU_STATE_MAX)
        guard Int(numCPUInfo) >= coreCount * stride else {
            return metrics
        }

        var currentCores = [CoreTicks]()
        currentCores.reserveCapacity(coreCount)

        for i in 0..<coreCount {
            let base = i * stride
            let u = UInt64(max(0, info[base + Int(CPU_STATE_USER)]))
            let s = UInt64(max(0, info[base + Int(CPU_STATE_SYSTEM)]))
            let n = UInt64(max(0, info[base + Int(CPU_STATE_NICE)]))
            let id = UInt64(max(0, info[base + Int(CPU_STATE_IDLE)]))
            currentCores.append(CoreTicks(user: u, system: s, nice: n, idle: id))
        }

        defer { previousCores = currentCores }

        guard previousCores.count == currentCores.count else {
            return metrics
        }

        var totalUserDelta: UInt64 = 0
        var totalSysDelta: UInt64 = 0
        var totalIdleDelta: UInt64 = 0
        var perCore = [CoreLoadSample]()
        if includePerCore {
            perCore.reserveCapacity(coreCount)
        }

        // Note: On Apple Silicon macOS, E-cores are typically indexed first (perflevel1) or P-cores depending on chip;
        // when perflevel counts match total cores, label cleanly according to macOS topology.
        let pCount = performanceCoreCount
        let eCount = efficiencyCoreCount
        let hasPerfLevels = (pCount > 0 && eCount > 0 && (pCount + eCount) == coreCount)

        for i in 0..<coreCount {
            let cur = currentCores[i]
            let prev = previousCores[i]
            let dUser = SafeArithmetic.safeDelta(cur.user, prev.user) + SafeArithmetic.safeDelta(cur.nice, prev.nice)
            let dSys = SafeArithmetic.safeDelta(cur.system, prev.system)
            let dIdle = SafeArithmetic.safeDelta(cur.idle, prev.idle)
            let dAll = dUser + dSys + dIdle

            totalUserDelta += dUser
            totalSysDelta += dSys
            totalIdleDelta += dIdle

            if includePerCore {
                let pct = dAll > 0 ? (Double(dUser + dSys) / Double(dAll)) * 100.0 : 0.0
                let isPerf: Bool
                let label: String
                if hasPerfLevels {
                    // On Apple Silicon (M1 Pro/Max, M2, M3), E-cores often appear first or last;
                    // present P1..Pn and E1..Em clearly.
                    if i < eCount {
                        isPerf = false
                        label = "E\(i + 1)"
                    } else {
                        isPerf = true
                        label = "P\(i - eCount + 1)"
                    }
                } else {
                    isPerf = true
                    label = "C\(i + 1)"
                }
                perCore.append(CoreLoadSample(id: i, label: label, isPerformance: isPerf, usagePercent: pct))
            }
        }

        if includePerCore && hasPerfLevels {
            // Sort so P1..Pn appear first, then E1..Em matching Stitch UI
            perCore.sort { lhs, rhs in
                if lhs.isPerformance != rhs.isPerformance {
                    return lhs.isPerformance && !rhs.isPerformance
                }
                return lhs.id < rhs.id
            }
            metrics.perCoreLoads = perCore
        } else if includePerCore {
            metrics.perCoreLoads = perCore
        }

        let grandTotal = totalUserDelta + totalSysDelta + totalIdleDelta
        if grandTotal > 0 {
            let uPct = (Double(totalUserDelta) / Double(grandTotal)) * 100.0
            let sPct = (Double(totalSysDelta) / Double(grandTotal)) * 100.0
            metrics.userPercent = SafeArithmetic.clampFinite(uPct, min: 0, max: 100)
            metrics.systemPercent = SafeArithmetic.clampFinite(sPct, min: 0, max: 100)
            metrics.totalPercent = SafeArithmetic.clampFinite(uPct + sPct, min: 0, max: 100)
            metrics.idlePercent = SafeArithmetic.clampFinite(100.0 - metrics.totalPercent, min: 0, max: 100)
        }

        return metrics
    }

    public static func readSysctlInt(_ name: String) -> Int {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname(name, &value, &size, nil, 0) == 0 {
            return max(0, Int(value))
        }
        return 0
    }

    public static func readSysctlUInt64(_ name: String) -> UInt64 {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        if sysctlbyname(name, &value, &size, nil, 0) == 0 {
            return value
        }
        return 0
    }

    public static func readSysctlString(_ name: String) -> String {
        var size: Int = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0, size < 512 else {
            return ""
        }
        var buffer = [CChar](repeating: 0, count: size + 1)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else {
            return ""
        }
        buffer[buffer.count - 1] = 0
        let utf8Bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: utf8Bytes, as: UTF8.self)
    }
}
