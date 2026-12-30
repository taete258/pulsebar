import Foundation

public enum MenuBarDisplayStyle: String, Codable, CaseIterable, Sendable {
    case iconOnly = "Icon Only"
    case iconAndCPU = "Icon + CPU %"
    case iconCPUTemp = "Icon + CPU + Temp"
    case miniSparkline = "Mini Sparkline"
}

public enum MenuBarDensity: String, Codable, CaseIterable, Sendable {
    case ultraCompact = "Ultra"
    case compact = "Compact"
    case comfortable = "Normal"

    public var fontSize: Double {
        switch self {
        case .ultraCompact: return 10.0
        case .compact: return 11.0
        case .comfortable: return 12.0
        }
    }

    public var iconPointSize: Double {
        switch self {
        case .ultraCompact: return 11.0
        case .compact: return 12.0
        case .comfortable: return 13.0
        }
    }
}

public enum MenuBarSeparator: String, Codable, CaseIterable, Sendable {
    case space = "Space"
    case dot = "·"
    case pipe = "|"

    public var token: String {
        switch self {
        case .space: return ""
        case .dot: return "·"
        case .pipe: return "|"
        }
    }
}

public enum MenuBarVisualTheme: String, Codable, CaseIterable, Sendable {
    case coloredIcons = "Icons (A)"
    case pillChips = "Pills (C)"
    case classic = "Classic"
}

public enum BatteryPowerMode: String, Codable, CaseIterable, Sendable {
    case auto = "Auto"
    case high = "High"
    case saver = "Saver"
}

public enum MenuBarItemKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case cpu
    case gpu
    case temp
    case ram
    case net
    case wifi
    case power
    case battery
    case language
    case dateTime

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .cpu: return "CPU %"
        case .gpu: return "GPU %"
        case .temp: return "Temp"
        case .ram: return "RAM %"
        case .net: return "Net ↓↑"
        case .wifi: return "Wi-Fi"
        case .power: return "Power W"
        case .battery: return "Battery"
        case .language: return "Language"
        case .dateTime: return "Date & Time"
        }
    }

    public static func normalizedOrder(_ raw: [MenuBarItemKind]?) -> [MenuBarItemKind] {
        var seen = Set<MenuBarItemKind>()
        var result: [MenuBarItemKind] = []
        if let raw {
            for item in raw where !seen.contains(item) {
                seen.insert(item)
                result.append(item)
            }
        }
        for item in allCases where !seen.contains(item) {
            result.append(item)
        }
        return result
    }
}

public enum PopoverViewMode: String, Codable, CaseIterable, Sendable {
    case bentoGrid = "Bento Grid"
    case compactList = "Compact List"
}

public enum TemperatureUnitPreference: String, Codable, CaseIterable, Sendable {
    case celsius = "°C"
    case fahrenheit = "°F"

    public func format(_ celsius: Double) -> String {
        guard celsius > 0 else { return "—°" }
        switch self {
        case .celsius:
            return "\(Int(celsius.rounded()))°C"
        case .fahrenheit:
            let f = celsius * 9.0 / 5.0 + 32.0
            return "\(Int(f.rounded()))°F"
        }
    }
}

public enum ThroughputUnitPreference: String, Codable, CaseIterable, Sendable {
    case megabytesPerSec = "MB/s"
    case megabitsPerSec = "Mbps"

    public func format(bytesPerSec: Double) -> String {
        let safe = max(0, bytesPerSec.isFinite ? bytesPerSec : 0)
        switch self {
        case .megabytesPerSec:
            let mb = safe / 1_000_000.0
            if mb >= 10 { return String(format: "%.1f MB/s", mb) }
            if mb >= 0.1 { return String(format: "%.2f MB/s", mb) }
            let kb = safe / 1_000.0
            return String(format: "%.0f KB/s", kb)
        case .megabitsPerSec:
            let mbps = (safe * 8.0) / 1_000_000.0
            return String(format: "%.1f Mbps", mbps)
        }
    }
}

public enum ElectricityCurrency: String, Codable, CaseIterable, Sendable {
    case thb = "฿ THB"
    case usd = "$ USD"
    case eur = "€ EUR"

    public var symbol: String {
        switch self {
        case .thb: return "฿"
        case .usd: return "$"
        case .eur: return "€"
        }
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    // Adaptive Global Intervals
    public var activeInterval: Double = 1.0
    public var idleInterval: Double = 3.0 // 0 means Paused when closed
    public var batterySaverEnabled: Bool = true

    // Per-Module Interval Overrides (nil means Use Global)
    public var cpuGpuRamCustomInterval: Double? = nil
    public var netDiskIOCustomInterval: Double? = nil
    public var smcThermalCustomInterval: Double? = 2.0
    public var topProcessesCustomInterval: Double? = 3.0
    public var topProcessesOnlyWhenVisible: Bool = true
    public var batteryDiskCapacityInterval: Double = 30.0
    public var historyRetentionMinutes: Int = 60 // 15, 60, 360

    // Optional Electricity Cost Tracking
    public var electricityCostEnabled: Bool = false
    public var electricityCurrency: ElectricityCurrency = .thb
    public var electricityRatePerKWh: Double = 4.18
    public var electricityUpdateInterval: Double = 3600.0

    // Optional Local-First AI Usage Tracking (Claude Code CLI, AGY CLI, Ollama Local)
    public var aiTrackingEnabled: Bool = false
    public var aiClaudeCodeEnabled: Bool = true
    public var aiAGYCLIEnabled: Bool = true
    public var aiOllamaEnabled: Bool = true
    public var aiOllamaPort: Int = 11434
    public var aiRefreshInterval: Double = 30.0 // 0 = Manual Only
    public var aiDailyTokenBudget: Int = 500_000
    public var aiClaude5hTokenLimit: Int = 200_000
    public var aiClaudeWeeklyTokenLimit: Int = 2_000_000
    public var aiAGY5hConvLimit: Int = 20
    public var aiAGYWeeklyConvLimit: Int = 100
    public var aiAlertThresholdPercent: Int = 15

    // Display & Layout
    public var menuBarStyle: MenuBarDisplayStyle = .iconAndCPU
    public var menuBarVisualTheme: MenuBarVisualTheme = .coloredIcons
    public var menuBarFixedSlotWidth: Bool = true
    public var menuBarShowIcon: Bool = true
    public var menuBarShowSparkline: Bool = false
    public var menuBarShowCPU: Bool = true
    public var menuBarShowGPU: Bool = false
    public var menuBarShowTemp: Bool = false
    public var menuBarShowRAM: Bool = false
    public var menuBarShowNet: Bool = false
    public var menuBarShowWiFi: Bool = false
    public var menuBarShowPower: Bool = false
    public var menuBarShowBattery: Bool = false
    public var menuBarShowLanguage: Bool = false
    public var menuBarShowDateTime: Bool = false
    /// Optional for backward compatibility with older settings.json files.
    public var menuBarItemOrder: [MenuBarItemKind]? = nil
    public var splitMenuBarControls: Bool = true

    public var orderedMenuBarItems: [MenuBarItemKind] {
        MenuBarItemKind.normalizedOrder(menuBarItemOrder)
    }
    public var dateClickOpensNotificationCenter: Bool = true
    public var hasCompletedOnboarding: Bool = false
    public var batteryPowerMode: BatteryPowerMode = .auto
    public var menuBarShowLabels: Bool = true
    public var menuBarDensity: MenuBarDensity = .compact
    public var menuBarFontSize: Double = 11.0
    public var menuBarItemSpacing: Double = 5.0
    public var menuBarSeparator: MenuBarSeparator = .space
    public var popoverViewMode: PopoverViewMode = .bentoGrid
    public var temperatureUnit: TemperatureUnitPreference = .celsius
    public var throughputUnit: ThroughputUnitPreference = .megabytesPerSec
    public var widgets: [WidgetLayoutItem] = .defaultLayout

    public init() {}

    /// Enforces strict security bounds on every deserialized setting so malformed JSON
    /// can never cause 0ms timer spin-loops (CPU DoS), negative billing, or NaN propagation.
    public func sanitized() -> AppSettings {
        var copy = self
        copy.activeInterval = SafeArithmetic.clampFinite(activeInterval, min: 0.5, max: 30.0, fallback: 1.0)
        if idleInterval == 0 {
            copy.idleInterval = 0 // Paused in background
        } else {
            copy.idleInterval = SafeArithmetic.clampFinite(idleInterval, min: 1.0, max: 60.0, fallback: 3.0)
        }

        if let v = cpuGpuRamCustomInterval {
            copy.cpuGpuRamCustomInterval = SafeArithmetic.clampFinite(v, min: 0.5, max: 30.0, fallback: 1.0)
        }
        if let v = netDiskIOCustomInterval {
            copy.netDiskIOCustomInterval = SafeArithmetic.clampFinite(v, min: 0.5, max: 30.0, fallback: 1.0)
        }
        if let v = smcThermalCustomInterval {
            copy.smcThermalCustomInterval = SafeArithmetic.clampFinite(v, min: 1.0, max: 60.0, fallback: 2.0)
        }
        if let v = topProcessesCustomInterval {
            copy.topProcessesCustomInterval = SafeArithmetic.clampFinite(v, min: 1.0, max: 60.0, fallback: 3.0)
        }

        copy.batteryDiskCapacityInterval = SafeArithmetic.clampFinite(
            batteryDiskCapacityInterval,
            min: 5.0,
            max: 300.0,
            fallback: 30.0
        )

        let allowedHistory = [15, 60, 360]
        if !allowedHistory.contains(historyRetentionMinutes) {
            copy.historyRetentionMinutes = 60
        }

        copy.electricityRatePerKWh = SafeArithmetic.clampFinite(
            electricityRatePerKWh,
            min: 0.0,
            max: 1_000.0,
            fallback: 4.18
        )
        copy.electricityUpdateInterval = SafeArithmetic.clampFinite(
            electricityUpdateInterval,
            min: 3600.0,
            max: 86_400.0,
            fallback: 3600.0
        )

        // Strict bounds for local AI polling & Ollama loopback port
        if aiRefreshInterval == 0 {
            copy.aiRefreshInterval = 0
        } else {
            copy.aiRefreshInterval = SafeArithmetic.clampFinite(
                aiRefreshInterval,
                min: 10.0,
                max: 300.0,
                fallback: 30.0
            )
        }
        copy.aiOllamaPort = min(65_535, max(1_024, aiOllamaPort))
        copy.aiDailyTokenBudget = min(100_000_000, max(10_000, aiDailyTokenBudget))
        copy.aiClaude5hTokenLimit = min(50_000_000, max(10_000, aiClaude5hTokenLimit))
        copy.aiClaudeWeeklyTokenLimit = min(500_000_000, max(50_000, aiClaudeWeeklyTokenLimit))
        copy.aiAGY5hConvLimit = min(1_000, max(1, aiAGY5hConvLimit))
        copy.aiAGYWeeklyConvLimit = min(10_000, max(5, aiAGYWeeklyConvLimit))
        copy.aiAlertThresholdPercent = min(50, max(5, aiAlertThresholdPercent))
        copy.menuBarFontSize = SafeArithmetic.clampFinite(menuBarFontSize, min: 8.5, max: 16.0, fallback: 11.0)
        copy.menuBarItemSpacing = SafeArithmetic.clampFinite(menuBarItemSpacing, min: 1.0, max: 14.0, fallback: 5.0)
        if menuBarItemOrder != nil {
            copy.menuBarItemOrder = MenuBarItemKind.normalizedOrder(menuBarItemOrder)
        }

        copy.widgets = widgets.normalizedLayout()
        return copy
    }
}

/// Hardened local file store writing strictly to 0700 Application Support directory with 0600 atomic files.
public enum SecureAppStorage {
    public static func appSupportDirectory(customRoot: URL? = nil) throws -> URL {
        let base: URL
        if let customRoot {
            base = customRoot
        } else {
            guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
                throw CocoaError(.fileNoSuchFile)
            }
            base = support.appendingPathComponent("PulseBar", isDirectory: true)
        }

        // Refuse symlink traversal on target directory if it already exists
        if let values = try? base.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            throw CocoaError(.fileReadNoPermission)
        }

        if !FileManager.default.fileExists(atPath: base.path) {
            try FileManager.default.createDirectory(
                at: base,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } else {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: base.path)
        }
        return base
    }

    public static func writeSecureJSON<T: Encodable>(_ value: T, filename: String, customRoot: URL? = nil) throws {
        // Ensure filename is a single path component with no traversal
        guard !filename.contains("/"), !filename.contains(".."), !filename.isEmpty else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let dir = try appSupportDirectory(customRoot: customRoot)
        let target = dir.appendingPathComponent(filename, isDirectory: false)

        if let values = try? target.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            throw CocoaError(.fileWriteNoPermission)
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(value)
        try data.write(to: target, options: [.atomic])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
    }

    public static func readSecureJSON<T: Decodable>(_ type: T.Type, filename: String, customRoot: URL? = nil, maxBytes: Int = 262_144) throws -> T {
        guard !filename.contains("/"), !filename.contains(".."), !filename.isEmpty else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let dir = try appSupportDirectory(customRoot: customRoot)
        let target = dir.appendingPathComponent(filename, isDirectory: false)

        let values = try target.resourceValues(forKeys: [.isSymbolicLinkKey, .fileSizeKey, .isRegularFileKey])
        if values.isSymbolicLink == true || values.isRegularFile == false {
            throw CocoaError(.fileReadNoPermission)
        }
        if let size = values.fileSize, size > maxBytes {
            throw CocoaError(.fileReadTooLarge)
        }

        let data = try Data(contentsOf: target)
        return try JSONDecoder().decode(T.self, from: data)
    }
}
