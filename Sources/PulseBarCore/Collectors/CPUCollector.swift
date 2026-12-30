import Foundation
import Darwin
import IOKit
import CSysBridge

public final class CPUCollector {
    private struct CoreTicks {
        var user: UInt64
        var system: UInt64
        var nice: UInt64
        var idle: UInt64
    }

    private var previousCores: [CoreTicks] = []
    private let coreLevels: [CoreLevel]
    private let levelByCore: [Int]
    public let machineModel: String
    public let chipName: String

    public init() {
        let levels = Self.readCoreLevels()
        if let assigned = Self.assignLevels(clusterTypes: Self.readClusterTypes(), levels: levels) {
            self.coreLevels = levels
            self.levelByCore = assigned
        } else {
            self.coreLevels = []
            self.levelByCore = []
        }
        self.machineModel = StringSanitizer.sanitize(Self.readSysctlString("hw.model"), maxLength: 48, fallback: "Mac")
        let brand = Self.readSysctlString("machdep.cpu.brand_string")
        self.chipName = StringSanitizer.sanitize(brand, maxLength: 48, fallback: "Apple Silicon")
    }

    public func sample(includePerCore: Bool) -> CPUMetrics {
        var metrics = CPUMetrics()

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

        // Intel Macs and unknown layouts show one plain group instead of guessed core types.
        let isKnownLayout = levelByCore.count == coreCount
        metrics.coreLevels = isKnownLayout ? coreLevels : [CoreLevel(name: "CPU", count: coreCount)]
        var numberInLevel = [Int](repeating: 0, count: metrics.coreLevels.count)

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
                let level = isKnownLayout ? levelByCore[i] : 0
                numberInLevel[level] += 1
                let label = "\(metrics.coreLevels[level].name.prefix(1))\(numberInLevel[level])"
                perCore.append(CoreLoadSample(id: i, label: label, level: level, usagePercent: pct))
            }
        }

        metrics.perCoreLoads = perCore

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

    /// Maps each core to a level using its device-tree cluster type: P is the fastest, then M, then E.
    /// Core numbering does not follow level order (on M6: 6 Efficiency, 2 Super, 4 Performance).
    public static func assignLevels(clusterTypes: [String], levels: [CoreLevel]) -> [Int]? {
        let present = ["P", "M", "E"].filter(clusterTypes.contains)
        guard !levels.isEmpty, present.count == levels.count else { return nil }
        let assigned = clusterTypes.compactMap { present.firstIndex(of: $0) }
        guard assigned.count == clusterTypes.count else { return nil }
        for (index, level) in levels.enumerated() where assigned.filter({ $0 == index }).count != level.count {
            return nil
        }
        return assigned
    }

    private static func readCoreLevels() -> [CoreLevel] {
        (0..<min(8, readSysctlInt("hw.nperflevels"))).map { index in
            CoreLevel(
                name: StringSanitizer.sanitize(readSysctlString("hw.perflevel\(index).name"), maxLength: 24, fallback: "Level \(index)"),
                count: readSysctlInt("hw.perflevel\(index).physicalcpu")
            )
        }
    }

    /// Cluster type letter for each core, ordered by core number.
    private static func readClusterTypes() -> [String] {
        let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard cpus != IO_OBJECT_NULL else { return [] }
        defer { IOObjectRelease(cpus) }
        var iterator: io_iterator_t = IO_OBJECT_NULL
        guard IORegistryEntryGetChildIterator(cpus, "IODeviceTree", &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }

        var types: [(core: Int, type: String)] = []
        while case let cpu = IOIteratorNext(iterator), cpu != IO_OBJECT_NULL {
            defer { IOObjectRelease(cpu) }
            func property(_ key: String) -> Any? {
                IORegistryEntryCreateCFProperty(cpu, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            guard let type = property("cluster-type") as? Data,
                  let core = (property("logical-cpu-id") as? NSNumber)?.intValue
                    ?? (property("cpu-id") as? Data)?.first.map(Int.init) else { return [] }
            types.append((core, String(decoding: type.prefix { $0 != 0 }, as: UTF8.self)))
        }
        return types.sorted { $0.core < $1.core }.map(\.type)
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
