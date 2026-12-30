import Foundation
import Combine

/// Thread-safe background sampler owned by a serial utility DispatchQueue so the main UI thread never blocks.
private final class TelemetryWorker: @unchecked Sendable {
    private let cpuCollector = CPUCollector()
    private let memoryCollector = MemoryCollector()
    private let gpuCollector = GPUCollector()
    private let networkCollector = NetworkCollector()
    private let diskCollector = DiskCollector()
    private let powerCollector = PowerAndSMCCollector()
    private let processCollector = ProcessCollector()
    private let aiCollector = AIUsageCollector()
    private let energyTracker: EnergyCostTracker

    private var cpuHistory = RingBuffer(capacity: 3600)
    private var gpuHistory = RingBuffer(capacity: 3600)
    private var memoryHistory = RingBuffer(capacity: 3600)
    private var netDownHistory = RingBuffer(capacity: 3600)
    private var netUpHistory = RingBuffer(capacity: 3600)

    private var lastCPUGPURAMTime: Date?
    private var lastNetDiskTime: Date?
    private var lastProcessTime: Date?

    private var latestSnapshot = SystemSnapshot()
    private let osVersionString: String

    init(storageRoot: URL? = nil) {
        self.energyTracker = EnergyCostTracker(storageRoot: storageRoot)
        let v = ProcessInfo.processInfo.operatingSystemVersion
        self.osVersionString = "macOS \(v.majorVersion).\(v.minorVersion)"
        self.latestSnapshot.machineModel = cpuCollector.machineModel
        self.latestSnapshot.chipName = cpuCollector.chipName
        self.latestSnapshot.osVersionString = self.osVersionString
    }

    func resetEnergyCounter() {
        energyTracker.reset()
    }

    func persistEnergyLedger() {
        energyTracker.persistNow()
    }

    func clearForegroundOnlyCaches(keepCPUSparkline: Bool) -> SystemSnapshot {
        processCollector.clearState()
        lastProcessTime = nil
        latestSnapshot.topCPUProcesses = []
        latestSnapshot.topMemoryProcesses = []
        if !keepCPUSparkline {
            latestSnapshot.cpuHistory = []
        }
        latestSnapshot.gpuHistory = []
        latestSnapshot.memoryHistory = []
        latestSnapshot.netDownHistory = []
        latestSnapshot.netUpHistory = []
        return latestSnapshot
    }

    func refreshAIOnly(settings: AppSettings) -> SystemSnapshot {
        autoreleasepool {
            var snap = latestSnapshot
            snap.aiUsage = aiCollector.sample(settings: settings, now: Date(), forceRefresh: true)
            latestSnapshot = snap
            return snap
        }
    }

    func tick(settings: AppSettings, isUIVisible: Bool, forceAll: Bool) -> SystemSnapshot {
        autoreleasepool {
            let now = Date()
        var snap = latestSnapshot
        snap.uptimeSeconds = ProcessInfo.processInfo.systemUptime

        let multiplier = shouldApplyBatterySaver(settings: settings, power: snap.power) ? 2.0 : 1.0
        let baseGlobal = (isUIVisible ? settings.activeInterval : max(1.0, settings.idleInterval)) * multiplier

        let cpuInterval = (settings.cpuGpuRamCustomInterval ?? baseGlobal) * (settings.cpuGpuRamCustomInterval != nil ? multiplier : 1.0)
        let netInterval = (settings.netDiskIOCustomInterval ?? baseGlobal) * (settings.netDiskIOCustomInterval != nil ? multiplier : 1.0)
        let smcInterval = (settings.smcThermalCustomInterval ?? max(2.0, baseGlobal)) * multiplier
        let procInterval = (settings.topProcessesCustomInterval ?? 3.0) * multiplier

        // 1. CPU, GPU & Memory (when idle, only sample what menu bar or electricity needs)
        if forceAll || lastCPUGPURAMTime == nil || now.timeIntervalSince(lastCPUGPURAMTime!) >= cpuInterval {
            var cpu = cpuCollector.sample(includePerCore: isUIVisible)
            cpu.temperatureC = snap.cpu.temperatureC
            snap.cpu = cpu
            cpuHistory.push(Float(cpu.totalPercent))

            if isUIVisible || forceAll || settings.menuBarShowRAM {
                let mem = memoryCollector.sample()
                snap.memory = mem
                if isUIVisible || forceAll {
                    memoryHistory.push(Float(mem.usedPercent))
                }
            }
            if isUIVisible || forceAll || settings.menuBarShowGPU {
                var gpu = gpuCollector.sample()
                gpu.temperatureC = snap.gpu.temperatureC
                snap.gpu = gpu
                if isUIVisible || forceAll {
                    gpuHistory.push(Float(gpu.utilizationPercent))
                }
            }
            lastCPUGPURAMTime = now
        }

        // 2. Power, SMC Sensors & Optional Electricity Cost
        let needsSMCInIdle = settings.menuBarShowTemp || settings.menuBarShowPower || settings.menuBarShowBattery || settings.electricityCostEnabled
        if isUIVisible || forceAll || needsSMCInIdle {
            let pwrRes = powerCollector.sample(smcInterval: smcInterval, now: now)
            snap.power = pwrRes.power
            if pwrRes.cpuTempC > 0 { snap.cpu.temperatureC = pwrRes.cpuTempC }
            if pwrRes.gpuTempC > 0 { snap.gpu.temperatureC = pwrRes.gpuTempC }
            if pwrRes.ssdTempC > 0 { snap.disk.ssdTemperatureC = pwrRes.ssdTempC }

            snap.electricityCost = energyTracker.recordSample(
                currentUseWatts: pwrRes.power.currentUseWatts,
                currentChargeWatts: pwrRes.power.currentChargeWatts,
                isExternalPower: pwrRes.power.isExternalPowerConnected,
                settings: settings,
                now: now,
                forcePublish: forceAll
            )
        } else {
            snap.electricityCost.isEnabled = false
        }

        // 3. Network & Disk I/O (visibility-gated for deep details)
        if isUIVisible || forceAll || settings.menuBarShowNet || settings.menuBarShowWiFi {
            if forceAll || lastNetDiskTime == nil || now.timeIntervalSince(lastNetDiskTime!) >= netInterval {
                let net = networkCollector.sample(
                    includeExtendedDetails: isUIVisible,
                    includeWiFiSignal: isUIVisible || forceAll || settings.menuBarShowWiFi,
                    now: now
                )
                snap.network = net
                if isUIVisible || forceAll {
                    netDownHistory.push(Float(net.downloadBytesPerSec / 1_000_000.0))
                    netUpHistory.push(Float(net.uploadBytesPerSec / 1_000_000.0))

                    var disk = diskCollector.sample(
                        includeIOStats: isUIVisible,
                        capacityInterval: settings.batteryDiskCapacityInterval,
                        now: now
                    )
                    disk.ssdTemperatureC = snap.disk.ssdTemperatureC
                    snap.disk = disk
                }
                lastNetDiskTime = now
            }
        }

        // 4. Top Processes (strictly skipped when closed if topProcessesOnlyWhenVisible == true)
        let shouldSampleProcs = isUIVisible || !settings.topProcessesOnlyWhenVisible
        if shouldSampleProcs {
            if forceAll || lastProcessTime == nil || now.timeIntervalSince(lastProcessTime!) >= procInterval {
                let (topCPU, topMem) = processCollector.sample(limit: 8, now: now)
                snap.topCPUProcesses = topCPU
                snap.topMemoryProcesses = topMem
                lastProcessTime = now
            }
        }

        // 5. Optional Local-First AI Stats (Claude Code CLI, AGY CLI, Ollama Local)
        if settings.aiTrackingEnabled {
            if isUIVisible || forceAll {
                snap.aiUsage = aiCollector.sample(settings: settings, now: now, forceRefresh: forceAll)
            }
        } else {
            var disabled = AIUsageMetrics()
            disabled.isEnabled = false
            snap.aiUsage = disabled
        }

        // Export bounded sparkline arrays only when UI is visible (zero idle array copies!)
        if isUIVisible || settings.menuBarShowSparkline || settings.menuBarStyle == .miniSparkline || forceAll {
            let maxSamples = isUIVisible ? 120 : 24
            snap.cpuHistory = cpuHistory.recent(maxSamples)
            if isUIVisible || forceAll {
                snap.gpuHistory = gpuHistory.recent(maxSamples)
                snap.memoryHistory = memoryHistory.recent(maxSamples)
                snap.netDownHistory = netDownHistory.recent(maxSamples)
                snap.netUpHistory = netUpHistory.recent(maxSamples)
            }
        }

            latestSnapshot = snap
            return snap
        }
    }

    private func shouldApplyBatterySaver(settings: AppSettings, power: PowerMetrics) -> Bool {
        switch settings.batteryPowerMode {
        case .high:
            return false
        case .saver:
            return true
        case .auto:
            guard settings.batterySaverEnabled else { return false }
            if ProcessInfo.processInfo.isLowPowerModeEnabled {
                return true
            }
            if power.hasBattery && !power.isExternalPowerConnected {
                return true
            }
            return false
        }
    }
}

@MainActor
public final class TelemetryCoordinator: ObservableObject {
    private static let settingsFilename = "settings.json"

    @Published public private(set) var snapshot = SystemSnapshot()
    @Published public var settings: AppSettings {
        didSet {
            let clean = settings.sanitized()
            if clean != settings {
                settings = clean
                return
            }
            persistSettings()
            rescheduleTimer()
            triggerImmediateRefresh()
        }
    }

    @Published public var activeDetailModule: PopoverModule? = nil
    @Published public private(set) var isPopoverOpen: Bool = false
    @Published public private(set) var isDashboardOpen: Bool = false
    @Published public private(set) var isSettingsOrCustomizerOpen: Bool = false

    private let queue = DispatchQueue(label: "com.pulsebar.telemetry", qos: .utility)
    private let worker: TelemetryWorker
    private let storageRoot: URL?
    private var timerSource: DispatchSourceTimer?
    private var isSleeping: Bool = false

    public var isAnySurfaceVisible: Bool {
        isPopoverOpen || isDashboardOpen || isSettingsOrCustomizerOpen
    }

    public init(storageRoot: URL? = nil, autoStart: Bool = true) {
        self.storageRoot = storageRoot
        if let loaded = try? SecureAppStorage.readSecureJSON(
            AppSettings.self,
            filename: Self.settingsFilename,
            customRoot: storageRoot
        ) {
            self.settings = loaded.sanitized()
        } else {
            self.settings = AppSettings()
        }
        self.worker = TelemetryWorker(storageRoot: storageRoot)

        if autoStart {
            triggerImmediateRefresh()
            rescheduleTimer()
        }
    }

    public func setPopoverOpen(_ open: Bool) {
        guard isPopoverOpen != open else { return }
        isPopoverOpen = open
        if !open {
            activeDetailModule = nil
        }
        handleVisibilityTransition()
    }

    public func setDashboardOpen(_ open: Bool) {
        guard isDashboardOpen != open else { return }
        isDashboardOpen = open
        handleVisibilityTransition()
    }

    public func setAuxiliaryWindowOpen(_ open: Bool) {
        guard isSettingsOrCustomizerOpen != open else { return }
        isSettingsOrCustomizerOpen = open
        handleVisibilityTransition()
    }

    public func setSystemSleeping(_ sleeping: Bool) {
        guard isSleeping != sleeping else { return }
        isSleeping = sleeping
        if sleeping {
            cancelTimer()
        } else {
            triggerImmediateRefresh()
            rescheduleTimer()
        }
    }

    public func resetIntervalsToDefault() {
        var next = settings
        let def = AppSettings()
        next.activeInterval = def.activeInterval
        next.idleInterval = def.idleInterval
        next.batterySaverEnabled = def.batterySaverEnabled
        next.cpuGpuRamCustomInterval = def.cpuGpuRamCustomInterval
        next.netDiskIOCustomInterval = def.netDiskIOCustomInterval
        next.smcThermalCustomInterval = def.smcThermalCustomInterval
        next.topProcessesCustomInterval = def.topProcessesCustomInterval
        next.topProcessesOnlyWhenVisible = def.topProcessesOnlyWhenVisible
        next.batteryDiskCapacityInterval = def.batteryDiskCapacityInterval
        next.historyRetentionMinutes = def.historyRetentionMinutes
        settings = next
    }

    public func resetEnergyCounter() {
        let currentSettings = settings
        let visible = isAnySurfaceVisible
        let w = worker
        queue.async { [weak self] in
            w.resetEnergyCounter()
            let updated = w.tick(settings: currentSettings, isUIVisible: visible, forceAll: true)
            Task { @MainActor [weak self] in
                self?.snapshot = updated
            }
        }
    }

    public func persistEnergyBeforeQuit() {
        let w = worker
        queue.sync { w.persistEnergyLedger() }
    }

    public func triggerImmediateRefresh() {
        guard !isSleeping else { return }
        let currentSettings = settings
        let visible = isAnySurfaceVisible
        let w = worker
        queue.async { [weak self] in
            let updated = w.tick(settings: currentSettings, isUIVisible: visible, forceAll: true)
            Task { @MainActor [weak self] in
                self?.snapshot = updated
            }
        }
    }

    public func refreshAIUsageNow() {
        guard !isSleeping else { return }
        let currentSettings = settings
        let w = worker
        queue.async { [weak self] in
            let updated = w.refreshAIOnly(settings: currentSettings)
            Task { @MainActor [weak self] in
                self?.snapshot = updated
            }
        }
    }

    private func handleVisibilityTransition() {
        if !isAnySurfaceVisible {
            let keepSparkline = settings.menuBarShowSparkline || settings.menuBarStyle == .miniSparkline
            let w = worker
            queue.async { [weak self] in
                let trimmed = autoreleasepool {
                    w.clearForegroundOnlyCaches(keepCPUSparkline: keepSparkline)
                }
                Task { @MainActor [weak self] in
                    guard let self, !self.isAnySurfaceVisible else { return }
                    self.snapshot = trimmed
                }
            }
        } else {
            triggerImmediateRefresh()
        }
        rescheduleTimer()
    }

    private func persistSettings() {
        try? SecureAppStorage.writeSecureJSON(
            settings,
            filename: Self.settingsFilename,
            customRoot: storageRoot
        )
    }

    private func cancelTimer() {
        timerSource?.cancel()
        timerSource = nil
    }

    private func rescheduleTimer() {
        cancelTimer()
        guard !isSleeping else { return }

        let visible = isAnySurfaceVisible
        let interval: Double
        if visible {
            // Tick at the fastest active module cadence
            let candidates = [
                settings.activeInterval,
                settings.cpuGpuRamCustomInterval ?? settings.activeInterval,
                settings.netDiskIOCustomInterval ?? settings.activeInterval
            ]
            interval = max(0.5, candidates.min() ?? 1.0)
        } else {
            if settings.idleInterval == 0 && !settings.electricityCostEnabled && !settings.menuBarShowDateTime {
                return // Completely paused in background!
            }
            let idleBase: Double
            if settings.idleInterval > 0 {
                idleBase = settings.idleInterval
            } else if settings.menuBarShowDateTime {
                idleBase = 15.0
            } else {
                idleBase = 60.0 // The energy tracker ignores gaps over 65s, so sample at least once a minute
            }
            interval = max(1.0, idleBase)
        }

        let currentSettings = settings
        let w = worker
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let leeway = DispatchTimeInterval.milliseconds(Int(min(500, interval * 150))) // Allow macOS timer coalescing for lower power!
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: leeway)
        timer.setEventHandler { [weak self] in
            let updated = w.tick(settings: currentSettings, isUIVisible: visible, forceAll: false)
            Task { @MainActor [weak self] in
                self?.snapshot = updated
            }
        }
        timer.resume()
        timerSource = timer
    }
}
