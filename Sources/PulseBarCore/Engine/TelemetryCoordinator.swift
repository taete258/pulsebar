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
        latestSnapshot.topCPUApps = []
        latestSnapshot.topMemoryApps = []
        if !keepCPUSparkline {
            latestSnapshot.cpuHistory = []
        }
        latestSnapshot.gpuHistory = []
        latestSnapshot.memoryHistory = []
        latestSnapshot.netDownHistory = []
        latestSnapshot.netUpHistory = []
        latestSnapshot.history = []
        return latestSnapshot
    }

    /// Returns nil when nothing changed, so an idle AI refresh never redraws the UI.
    func applyAIUsage(_ usage: AIUsageMetrics) -> SystemSnapshot? {
        guard latestSnapshot.aiUsage != usage else { return nil }
        latestSnapshot.aiUsage = usage
        return latestSnapshot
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
                let (topCPU, topMem, apps) = processCollector.sample(limit: 8, now: now)
                snap.topCPUProcesses = topCPU
                snap.topMemoryProcesses = topMem
                snap.topCPUApps = Array(apps.sorted { ($0.cpuPercent, $0.memoryBytes) > ($1.cpuPercent, $1.memoryBytes) }.prefix(8))
                snap.topMemoryApps = Array(apps.sorted { $0.memoryBytes > $1.memoryBytes }.prefix(8))
                lastProcessTime = now
            }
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

            if isUIVisible {
                snap.history.record(HistoryPoint(time: now, snapshot: snap))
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
            refreshAIUsage()
        }
    }

    @Published public var activeDetailModule: PopoverModule? = nil
    @Published public private(set) var isPopoverOpen: Bool = false
    @Published public private(set) var isDashboardOpen: Bool = false
    @Published public private(set) var isSettingsOrCustomizerOpen: Bool = false

    private let queue = DispatchQueue(label: "com.pulsebar.telemetry", qos: .utility)
    /// AI stats read logs and run CLIs for seconds at a time, so they never share the telemetry queue.
    private let aiQueue = DispatchQueue(label: "com.pulsebar.ai", qos: .utility)
    private let aiCollector = AIUsageCollector()
    private var isRefreshingAI = false
    private var pendingAIRefresh: (force: Bool, forceQuota: Bool)?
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
            refreshAIUsage(force: true) // The first full log read takes seconds, so do it before anyone opens the popover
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
        refreshAIUsage(force: true, forceQuota: true)
    }

    /// Refreshes AI stats when they are due. Requests made during a refresh are merged into one follow-up.
    private func refreshAIUsage(force: Bool = false, forceQuota: Bool = false) {
        guard !isSleeping else { return }
        guard !isRefreshingAI else {
            pendingAIRefresh = (force || pendingAIRefresh?.force == true, forceQuota || pendingAIRefresh?.forceQuota == true)
            return
        }
        isRefreshingAI = true
        let currentSettings = settings
        let fetchesQuota = isAnySurfaceVisible
        let collector = aiCollector
        aiQueue.async { [weak self] in
            // Show token counts first: the quota CLI takes a few seconds
            let usage = autoreleasepool { collector.sample(settings: currentSettings, forceRefresh: force) }
            self?.publishAIUsage(usage)
            if fetchesQuota, let updated = collector.refreshClaudeQuota(settings: currentSettings, force: forceQuota) {
                self?.publishAIUsage(updated)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.isRefreshingAI = false
                if let pending = self.pendingAIRefresh {
                    self.pendingAIRefresh = nil
                    self.refreshAIUsage(force: pending.force, forceQuota: pending.forceQuota)
                }
            }
        }
    }

    private nonisolated func publishAIUsage(_ usage: AIUsageMetrics) {
        let w = worker
        queue.async { [weak self] in
            guard let updated = w.applyAIUsage(usage) else { return }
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
            refreshAIUsage(force: true)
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
        // @Sendable: the handler runs on the telemetry queue, not the main actor
        timer.setEventHandler { @Sendable [weak self] in
            let updated = w.tick(settings: currentSettings, isUIVisible: visible, forceAll: false)
            Task { @MainActor [weak self] in
                self?.snapshot = updated
                if visible { self?.refreshAIUsage() }
            }
        }
        timer.resume()
        timerSource = timer
    }
}
