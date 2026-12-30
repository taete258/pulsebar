import Foundation
import Darwin
import CSysBridge

public final class ProcessCollector {
    private static let maxTrackedPIDs = 4096
    private var pidBuffer = [pid_t](repeating: 0, count: maxTrackedPIDs)
    private var previousCPUNS: [pid_t: UInt64] = [:]
    private var lastSampleTime: Date?
    private let logicalCores: Double

    public init() {
        self.logicalCores = Double(max(1, ProcessInfo.processInfo.activeProcessorCount))
    }

    public func clearState() {
        previousCPUNS.removeAll(keepingCapacity: false)
        lastSampleTime = nil
    }

    public func sample(limit: Int = 8, now: Date = Date()) -> (topCPU: [ProcessEntry], topMemory: [ProcessEntry]) {
        let count = pidBuffer.withUnsafeMutableBufferPointer { buf -> Int in
            guard let base = buf.baseAddress else { return 0 }
            return Int(max(0, pb_list_pids(base, Int32(buf.count))))
        }
        guard count > 0 else { return ([], []) }

        let elapsedNS: Double
        if let prev = lastSampleTime {
            let dt = now.timeIntervalSince(prev)
            elapsedNS = dt >= 0.05 ? (dt * 1_000_000_000.0) : 0
        } else {
            elapsedNS = 0
        }
        lastSampleTime = now

        var nextCPUNS = [pid_t: UInt64](minimumCapacity: min(count, 1024))
        var entries = [ProcessEntry]()
        entries.reserveCapacity(min(count, 512))

        for i in 0..<count {
            let pid = pidBuffer[i]
            guard pid > 0 else { continue }

            var sample = pb_sample_pid(pid)
            guard sample.valid else { continue }

            nextCPUNS[pid] = sample.total_cpu_ns

            var cpuPct = 0.0
            if elapsedNS > 0, let prevNS = previousCPUNS[pid] {
                let deltaNS = SafeArithmetic.safeDelta(sample.total_cpu_ns, prevNS)
                // Normalize to 0..100% of total machine capacity (or per-core capped safely)
                let singleCorePct = (Double(deltaNS) / elapsedNS) * 100.0
                cpuPct = SafeArithmetic.clampFinite(singleCorePct / logicalCores * 2.0, min: 0, max: 100.0)
            }

            // Skip completely idle tiny background daemons to avoid unnecessary string allocations
            if cpuPct < 0.05 && sample.phys_footprint_bytes < 15_000_000 {
                continue
            }

            let rawPath = withUnsafePointer(to: &sample.path) { ptr -> String in
                ptr.withMemoryRebound(to: CChar.self, capacity: 4096) { String(cString: $0) }
            }
            let rawName = withUnsafePointer(to: &sample.name) { ptr -> String in
                ptr.withMemoryRebound(to: CChar.self, capacity: 256) { String(cString: $0) }
            }

            let bundlePath = Self.extractAppBundlePath(from: rawPath)
            let displayName = Self.cleanDisplayName(rawName: rawName, bundlePath: bundlePath)

            entries.append(
                ProcessEntry(
                    pid: pid,
                    name: displayName,
                    executablePath: rawPath,
                    bundlePath: bundlePath,
                    cpuPercent: cpuPct,
                    memoryBytes: sample.phys_footprint_bytes
                )
            )
        }

        // Replace dictionary completely so terminated PIDs never leak memory over weeks of uptime
        previousCPUNS = nextCPUNS

        let cap = max(1, min(limit, 25))
        let topCPU = Array(entries.sorted { $0.cpuPercent > $1.cpuPercent }.prefix(cap))
        let topMem = Array(entries.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(cap))
        return (topCPU, topMem)
    }

    /// Walks an executable path like `/Applications/Arc.app/Contents/MacOS/Arc Helper` up to `/Applications/Arc.app`.
    public static func extractAppBundlePath(from executablePath: String) -> String? {
        guard !executablePath.isEmpty, let range = executablePath.range(of: ".app/") else {
            return nil
        }
        return String(executablePath[..<range.upperBound].dropLast()) // includes ".app"
    }

    private static func cleanDisplayName(rawName: String, bundlePath: String?) -> String {
        if rawName.isEmpty, let bundlePath {
            let url = URL(fileURLWithPath: bundlePath)
            let stem = url.deletingPathExtension().lastPathComponent
            return StringSanitizer.sanitize(stem, maxLength: 40, fallback: "Process")
        }
        return StringSanitizer.sanitize(rawName, maxLength: 40, fallback: "Process")
    }
}
