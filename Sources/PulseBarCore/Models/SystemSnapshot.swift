import Foundation

public enum PopoverModule: String, CaseIterable, Codable, Sendable, Identifiable {
    case cpu = "CPU"
    case gpu = "GPU"
    case memory = "RAM"
    case network = "Net"
    case disk = "Disk"
    case power = "Power"
    case ai = "AI"

    public var id: String { rawValue }
}

/// A group of identical cores, fastest first (e.g. Super, Performance, Efficiency).
public struct CoreLevel: Sendable, Equatable {
    public let name: String
    public let count: Int

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}

public struct CoreLoadSample: Sendable, Equatable, Identifiable {
    public let id: Int
    public let label: String
    public let level: Int // Index into CPUMetrics.coreLevels
    public let usagePercent: Double

    public init(id: Int, label: String, level: Int, usagePercent: Double) {
        self.id = id
        self.label = label
        self.level = level
        self.usagePercent = SafeArithmetic.clampFinite(usagePercent, min: 0, max: 100)
    }
}

public struct CPUMetrics: Sendable, Equatable {
    public var totalPercent: Double = 0
    public var userPercent: Double = 0
    public var systemPercent: Double = 0
    public var idlePercent: Double = 100
    public var loadAvg1: Double = 0
    public var loadAvg5: Double = 0
    public var loadAvg15: Double = 0
    public var coreLevels: [CoreLevel] = []
    public var perCoreLoads: [CoreLoadSample] = []
    public var temperatureC: Double = 0

    public init() {}
}

public enum MemoryPressureLevel: String, Sendable, Equatable {
    case normal = "Low Pressure"
    case warning = "Moderate"
    case critical = "High Pressure"
}

public struct MemoryMetrics: Sendable, Equatable {
    public var totalBytes: UInt64 = 0
    public var usedBytes: UInt64 = 0
    public var activeBytes: UInt64 = 0
    public var wiredBytes: UInt64 = 0
    public var compressedBytes: UInt64 = 0
    public var cachedFilesBytes: UInt64 = 0
    public var swapUsedBytes: UInt64 = 0
    public var swapTotalBytes: UInt64 = 0
    public var pressureLevel: MemoryPressureLevel = .normal

    public var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return SafeArithmetic.clampFinite(Double(usedBytes) / Double(totalBytes) * 100.0, min: 0, max: 100)
    }

    public init() {}
}

public struct GPUMetrics: Sendable, Equatable {
    public var modelName: String = "Apple GPU"
    public var coreCount: Int = 0
    public var utilizationPercent: Double = 0
    public var inUseMemoryBytes: UInt64 = 0
    public var temperatureC: Double = 0

    public init() {}
}

public struct NetworkMetrics: Sendable, Equatable {
    public var interfaceName: String = "en0"
    public var ssidOrType: String = "Wi-Fi"
    public var localIPv4: String = "—"
    public var routerIPv4: String = "—"
    public var dnsServer: String = "—"
    public var downloadBytesPerSec: Double = 0
    public var uploadBytesPerSec: Double = 0
    public var peakDownloadBytesPerSec: Double = 0
    public var peakUploadBytesPerSec: Double = 0
    public var totalDownloadedBytes: UInt64 = 0
    public var totalUploadedBytes: UInt64 = 0
    public var rssiDBm: Int = 0
    public var noiseDBm: Int = 0
    public var txRateMbps: Double = 0
    public var channelInfo: String = ""

    public init() {}
}

public struct DiskMetrics: Sendable, Equatable {
    public var volumeName: String = "Macintosh HD"
    public var totalBytes: UInt64 = 0
    public var usedBytes: UInt64 = 0
    public var availableBytes: UInt64 = 0
    public var readBytesPerSec: Double = 0
    public var writeBytesPerSec: Double = 0
    public var ssdTemperatureC: Double = 0

    public var usedPercent: Double {
        guard totalBytes > 0 else { return 0 }
        return SafeArithmetic.clampFinite(Double(usedBytes) / Double(totalBytes) * 100.0, min: 0, max: 100)
    }

    public init() {}
}

public struct PowerMetrics: Sendable, Equatable {
    public var hasBattery: Bool = false
    public var batteryPercent: Int = 100
    public var isCharging: Bool = false
    public var isExternalPowerConnected: Bool = true
    public var batteryHealthPercent: Int = 100
    public var cycleCount: Int = 0
    public var adapterWatts: Int = 0
    /// Live power currently consumed by the Mac system (Watts).
    public var currentUseWatts: Double = 0
    /// Live power flowing into (+) or out of (-) the battery (Watts).
    public var currentChargeWatts: Double = 0
    public var batteryTemperatureC: Double = 0
    public var fanLeftRPM: Int = 0
    public var fanRightRPM: Int = 0
    public var fanCount: Int = 0
    public var thermalStateLabel: String = "Normal"

    public init() {}
}

public struct ElectricityCostSnapshot: Sendable, Equatable {
    public var isEnabled: Bool = false
    public var currencySymbol: String = "฿"
    public var ratePerKWh: Double = 4.18
    public var liveCostPerHour: Double = 0
    public var todayKWh: Double = 0
    public var todayCost: Double = 0
    public var monthKWh: Double = 0
    public var monthCost: Double = 0
    public var updateIntervalSeconds: Double = 30

    public init() {}
}

public struct ProcessEntry: Sendable, Equatable, Identifiable {
    public let pid: Int32
    public let name: String
    public let executablePath: String
    public let bundlePath: String?
    public let cpuPercent: Double
    public let memoryBytes: UInt64

    public var id: Int32 { pid }

    public init(
        pid: Int32,
        name: String,
        executablePath: String,
        bundlePath: String?,
        cpuPercent: Double,
        memoryBytes: UInt64
    ) {
        self.pid = pid
        self.name = name
        self.executablePath = executablePath
        self.bundlePath = bundlePath
        self.cpuPercent = SafeArithmetic.clampFinite(cpuPercent, min: 0, max: 3200)
        self.memoryBytes = memoryBytes
    }
}

public struct DailyTokenBucket: Sendable, Equatable, Identifiable {
    public let id: String // yyyy-MM-dd
    public let label: String // Mon, Tue, ...
    public let claudeTokens: Int
    public let agyActivityCount: Int

    public init(id: String, label: String, claudeTokens: Int, agyActivityCount: Int = 0) {
        self.id = id
        self.label = label
        self.claudeTokens = max(0, claudeTokens)
        self.agyActivityCount = max(0, agyActivityCount)
    }
}

public struct QuotaWindowStats: Sendable, Equatable {
    public var used: Int = 0
    public var limit: Int = 1
    public var resetAt: Date? = nil
    public var unitLabel: String = ""
    /// When provided by a real CLI quota API (e.g., `agy usage --json`), overrides used/limit percentage.
    public var exactRemainingPercent: Double? = nil

    public var usedPercent: Double {
        if let exactRemaining = exactRemainingPercent {
            return SafeArithmetic.clampFinite(100.0 - exactRemaining, min: 0, max: 100)
        }
        guard limit > 0 else { return 0 }
        return SafeArithmetic.clampFinite(Double(used) / Double(limit) * 100.0, min: 0, max: 100)
    }

    public var remainingPercent: Double {
        if let exactRemaining = exactRemainingPercent {
            return SafeArithmetic.clampFinite(exactRemaining, min: 0, max: 100)
        }
        return max(0, 100.0 - usedPercent)
    }

    public init(
        used: Int = 0,
        limit: Int = 1,
        resetAt: Date? = nil,
        unitLabel: String = "",
        exactRemainingPercent: Double? = nil
    ) {
        self.used = max(0, used)
        self.limit = max(1, limit)
        self.resetAt = resetAt
        self.unitLabel = unitLabel
        if let exact = exactRemainingPercent {
            self.exactRemainingPercent = SafeArithmetic.clampFinite(exact, min: 0, max: 100)
        } else {
            self.exactRemainingPercent = nil
        }
    }
}

public struct AGYQuotaGroupStats: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let fiveHour: QuotaWindowStats
    public let weekly: QuotaWindowStats

    public init(name: String, fiveHour: QuotaWindowStats, weekly: QuotaWindowStats) {
        self.name = name
        self.fiveHour = fiveHour
        self.weekly = weekly
    }
}

public struct ClaudeCodeStats: Sendable, Equatable {
    public var isAvailable: Bool = false
    public var sessionsToday: Int = 0
    public var inputTokensToday: Int = 0
    public var outputTokensToday: Int = 0
    public var cacheReadTokensToday: Int = 0
    public var totalTokens7d: Int = 0
    public var fiveHourWindow = QuotaWindowStats()
    public var weeklyWindow = QuotaWindowStats()
    /// When the CLI last reported the plan quota; nil means the two windows hold no real data.
    public var quotaUpdatedAt: Date? = nil
    public var isLiveQuota: Bool { quotaUpdatedAt != nil }
    public var lastModel: String = "—"
    public var lastActivity: Date? = nil

    public var totalTokensToday: Int {
        inputTokensToday + outputTokensToday
    }

    public init() {}
}

public struct AGYCLIStats: Sendable, Equatable {
    public var isAvailable: Bool = false
    public var isLiveQuota: Bool = false
    public var conversationCount: Int = 0
    public var activeTodayCount: Int = 0
    public var cliLogsToday: Int = 0
    public var totalStorageBytes: UInt64 = 0
    public var quotaGroups: [AGYQuotaGroupStats] = []
    public var fiveHourWindow = QuotaWindowStats(limit: 20, unitLabel: "conv")
    public var weeklyWindow = QuotaWindowStats(limit: 100, unitLabel: "conv")
    public var lastActivity: Date? = nil

    public init() {}
}

public struct OllamaLoadedModel: Sendable, Equatable, Identifiable {
    public var id: String { name }
    public let name: String
    public let parameterSize: String
    public let sizeBytes: UInt64
    public let vramBytes: UInt64

    public init(name: String, parameterSize: String = "", sizeBytes: UInt64 = 0, vramBytes: UInt64 = 0) {
        self.name = name
        self.parameterSize = parameterSize
        self.sizeBytes = sizeBytes
        self.vramBytes = vramBytes
    }
}

public struct OllamaLocalStats: Sendable, Equatable {
    public var isReachable: Bool = false
    public var endpoint: String = "http://127.0.0.1:11434"
    public var loadedModels: [OllamaLoadedModel] = []
    public var statusNote: String = "Idle"

    public var totalVRAMBytes: UInt64 {
        loadedModels.reduce(0) { $0 &+ $1.vramBytes }
    }

    public init() {}
}

public struct AIUsageMetrics: Sendable, Equatable {
    public var isEnabled: Bool = false
    public var claude = ClaudeCodeStats()
    public var agy = AGYCLIStats()
    public var ollama = OllamaLocalStats()
    public var daily7d: [DailyTokenBucket] = []
    /// Lowest remaining quota across providers; nil when none reports one.
    public var remainingBudgetPercent: Double? = nil
    public var isLowBudgetAlert: Bool = false
    public var lastUpdated: Date? = nil

    public init() {}
}

/// One moment of the Dashboard charts. Timed, because the refresh rate varies and sampling pauses while no window is open.
public struct HistoryPoint: Sendable, Equatable {
    public let time: Date
    public let cpuPercent: Double
    public let gpuPercent: Double
    public let memoryPercent: Double
    public let networkBytesPerSec: Double
    public let diskBytesPerSec: Double
    public let watts: Double

    public init(time: Date, snapshot s: SystemSnapshot) {
        self.time = time
        cpuPercent = s.cpu.totalPercent
        gpuPercent = s.gpu.utilizationPercent
        memoryPercent = s.memory.usedPercent
        networkBytesPerSec = s.network.downloadBytesPerSec + s.network.uploadBytesPerSec
        diskBytesPerSec = s.disk.readBytesPerSec + s.disk.writeBytesPerSec
        watts = s.power.currentUseWatts
    }
}

public extension Array where Element == HistoryPoint {
    /// Adds a point and drops those older than the longest chart range.
    mutating func record(_ point: HistoryPoint, keepingSeconds: TimeInterval = 120) {
        append(point)
        // The one point past the edge lets the line reach the left side of the chart
        let firstInside = firstIndex { point.time.timeIntervalSince($0.time) <= keepingSeconds } ?? 0
        if firstInside > 1 { removeFirst(firstInside - 1) }
    }

    /// Unbroken stretches: a gap longer than the slowest refresh means nothing was sampled.
    func segments(maxGap: TimeInterval = 12) -> [ArraySlice<HistoryPoint>] {
        var result = [ArraySlice<HistoryPoint>]()
        var start = startIndex
        for i in indices.dropFirst() where self[i].time.timeIntervalSince(self[i - 1].time) > maxGap {
            result.append(self[start..<i])
            start = i
        }
        if start < endIndex { result.append(self[start...]) }
        return result
    }
}

/// Something the user should look at, most urgent first.
public enum HealthAlert: String, CaseIterable, Sendable {
    case memory = "Memory is almost full"
    case heat = "Your Mac is running hot"
    case battery = "Battery is low"
    case disk = "Disk is almost full"
    case aiQuota = "AI quota is low"
}

public struct SystemSnapshot: Sendable, Equatable {
    public var machineModel: String = "Mac"
    public var chipName: String = "Apple Silicon"
    public var osVersionString: String = ""
    public var uptimeSeconds: TimeInterval = 0

    public var cpu = CPUMetrics()
    public var gpu = GPUMetrics()
    public var memory = MemoryMetrics()
    public var network = NetworkMetrics()
    public var disk = DiskMetrics()
    public var power = PowerMetrics()
    public var electricityCost = ElectricityCostSnapshot()
    public var aiUsage = AIUsageMetrics()

    public var topCPUProcesses: [ProcessEntry] = []
    public var topMemoryProcesses: [ProcessEntry] = []
    /// Like the process lists, with helper processes added to their app.
    public var topCPUApps: [ProcessEntry] = []
    public var topMemoryApps: [ProcessEntry] = []

    public var cpuHistory: [Float] = []
    public var gpuHistory: [Float] = []
    public var memoryHistory: [Float] = []
    public var netDownHistory: [Float] = []
    public var netUpHistory: [Float] = []
    public var history: [HistoryPoint] = []

    public init() {}

    public var healthAlerts: [HealthAlert] {
        HealthAlert.allCases.filter {
            switch $0 {
            case .memory: return memory.pressureLevel == .critical
            case .heat: return ["High", "Critical"].contains(power.thermalStateLabel)
            case .battery: return power.hasBattery && !power.isExternalPowerConnected && power.batteryPercent <= 15
            case .disk: return disk.usedPercent >= 95
            case .aiQuota: return aiUsage.isEnabled && aiUsage.isLowBudgetAlert
            }
        }
    }
}
