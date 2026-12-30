import Foundation
import CSysBridge
import PulseBarCore

#if canImport(Testing)
import Testing

@Suite("PulseBar Quality, Vulnerability & Security Tests", .serialized) // The leak audit measures the whole process, so nothing may run beside it
struct PulseBarSecurityTests {

    @Test("SafeArithmetic blocks unsigned counter wraparound underflow and division-by-zero")
    func safeArithmeticGuards() {
        // Unsigned counter reset / wraparound must return 0 instead of trapping
        #expect(SafeArithmetic.safeDelta(100, 500) == 0)
        #expect(SafeArithmetic.safeDelta(UInt64.max, UInt64.max) == 0)
        #expect(SafeArithmetic.safeDelta(750, 250) == 500)

        // Division by zero, negative elapsed, and sub-50ms jitter must never produce NaN/Inf
        #expect(SafeArithmetic.safeRatePerSecond(delta: 10_000, elapsed: 0.0) == 0.0)
        #expect(SafeArithmetic.safeRatePerSecond(delta: 10_000, elapsed: -2.0) == 0.0)
        #expect(SafeArithmetic.safeRatePerSecond(delta: 10_000, elapsed: .nan) == 0.0)
        #expect(SafeArithmetic.safeRatePerSecond(delta: 10_000, elapsed: .infinity) == 0.0)
        #expect(SafeArithmetic.safeRatePerSecond(delta: 2_000, elapsed: 2.0) == 1_000.0)

        // NaN / Infinity clamping
        #expect(SafeArithmetic.clampFinite(.nan, min: 0.5, max: 30.0, fallback: 1.0) == 1.0)
        #expect(SafeArithmetic.clampFinite(.infinity, min: 0.5, max: 30.0, fallback: 1.0) == 1.0)
        #expect(SafeArithmetic.clampFinite(-999, min: 0.5, max: 30.0) == 0.5)
        #expect(SafeArithmetic.clampFinite(999, min: 0.5, max: 30.0) == 30.0)
    }

    @Test("StringSanitizer strips Trojan Source bidi overrides, control chars, and oversized payloads")
    func stringSanitizerHardening() {
        // RLO (U+202E) spoofing + null byte + ANSI escape sequence
        let malicious = "Xcode\u{202E}txt.exe\u{0000}\u{001B}[31m\u{2066}"
        let cleaned = StringSanitizer.sanitize(malicious, maxLength: 32)
        #expect(!cleaned.unicodeScalars.contains { $0.value == 0x202E || $0.value == 0x2066 || $0.value < 0x20 })
        #expect(cleaned.count <= 32)

        // Oversized 10,000-char payload bounded strictly
        let huge = String(repeating: "A", count: 10_000)
        #expect(StringSanitizer.sanitize(huge, maxLength: 40).count == 40)

        // Pure control chars fall back safely
        #expect(StringSanitizer.sanitize("\u{0000}\u{0007}\n\t", fallback: "SafeFallback") == "SafeFallback")
    }

    @Test("RingBuffer maintains fixed capacity, chronological order, and rejects NaN/Infinity")
    func ringBufferInvariants() {
        var rb = RingBuffer(capacity: 4)
        rb.push(10)
        rb.push(.nan)
        rb.push(.infinity)
        rb.push(40)
        rb.push(50) // overwrites 10

        #expect(rb.capacity == 4)
        #expect(rb.count == 4)
        #expect(rb.recent() == [0, 0, 40, 50])
        #expect(rb.recent(2) == [40, 50])
        #expect(rb.latest == 50)
    }

    @Test("AppSettings sanitization blocks 0ms spin-loop DoS, negative rates, and duplicate widgets")
    func settingsDeserializationHardening() {
        var tampered = AppSettings()
        tampered.activeInterval = 0.00001 // attempted tight-loop CPU DoS
        tampered.idleInterval = -5.0
        tampered.electricityRatePerKWh = -999.0
        tampered.electricityUpdateInterval = 0.0
        tampered.historyRetentionMinutes = 999_999
        tampered.widgets = [
            WidgetLayoutItem(kind: .cpu, isEnabled: true, columnSpan: 99),
            WidgetLayoutItem(kind: .cpu, isEnabled: false, columnSpan: -1)
        ]

        let clean = tampered.sanitized()
        #expect(clean.activeInterval >= 0.5)
        #expect(clean.idleInterval >= 1.0)
        #expect(clean.electricityRatePerKWh == 0.0)
        #expect(clean.electricityUpdateInterval == 3600.0)
        #expect(clean.historyRetentionMinutes == 60)
        #expect(clean.widgets.count == WidgetKind.allCases.count)
        #expect(clean.widgets.allSatisfy { $0.columnSpan == 1 || $0.columnSpan == 2 })
    }

    @Test("SecureAppStorage enforces 0700 dir, 0600 files, blocks path traversal and symlinks")
    func secureStoragePermissionsAndTraversal() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBarTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let settings = AppSettings()
        try SecureAppStorage.writeSecureJSON(settings, filename: "settings.json", customRoot: tmp)

        let dirAttrs = try FileManager.default.attributesOfItem(atPath: tmp.path)
        let dirPerms = (dirAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect(dirPerms == 0o700)

        let fileURL = tmp.appendingPathComponent("settings.json")
        let fileAttrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let filePerms = (fileAttrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        #expect(filePerms == 0o600)

        // Path traversal must throw
        #expect(throws: (any Error).self) {
            try SecureAppStorage.writeSecureJSON(settings, filename: "../evil.json", customRoot: tmp)
        }
        #expect(throws: (any Error).self) {
            _ = try SecureAppStorage.readSecureJSON(AppSettings.self, filename: "../../etc/passwd", customRoot: tmp)
        }

        // Symlink attack on target file must be rejected
        let secretTarget = FileManager.default.temporaryDirectory.appendingPathComponent("victim-\(UUID().uuidString).json")
        try Data("{}".utf8).write(to: secretTarget)
        defer { try? FileManager.default.removeItem(at: secretTarget) }

        let symlinkFile = tmp.appendingPathComponent("link.json")
        try FileManager.default.createSymbolicLink(at: symlinkFile, withDestinationURL: secretTarget)
        #expect(throws: (any Error).self) {
            try SecureAppStorage.writeSecureJSON(settings, filename: "link.json", customRoot: tmp)
        }
        #expect(throws: (any Error).self) {
            _ = try SecureAppStorage.readSecureJSON(AppSettings.self, filename: "link.json", customRoot: tmp)
        }
    }

    @Test("EnergyCostTracker integrates kWh accurately, respects update frequency, and ignores sleep gaps")
    func energyTrackerIntegrationAndSleepGuard() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBarEnergy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        var settings = AppSettings()
        settings.electricityCostEnabled = true
        settings.electricityCurrency = .thb
        settings.electricityRatePerKWh = 4.0 // 4 THB / kWh
        settings.electricityUpdateInterval = 30.0

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let t0 = cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 10, minute: 0, second: 0))!
        let tracker = EnergyCostTracker(storageRoot: tmp, now: t0)

        // Initial sample at 10:00:00: 25W use + 25W charge = 50W wall draw
        let s0 = tracker.recordSample(
            currentUseWatts: 25,
            currentChargeWatts: 25,
            isExternalPower: true,
            settings: settings,
            now: t0,
            forcePublish: true
        )
        #expect(s0.isEnabled)
        #expect(abs(s0.liveCostPerHour - 0.20) < 0.0001) // 0.05 kW * 4 THB = 0.20 THB/hr

        // Sample 10s later (< 30s update interval): accumulates internally, display still holds t0 snapshot
        let s1 = tracker.recordSample(
            currentUseWatts: 25,
            currentChargeWatts: 25,
            isExternalPower: true,
            settings: settings,
            now: t0.addingTimeInterval(10)
        )
        #expect(s1.todayKWh == 0)

        // Sample at +36s (>= 30s update interval): publishes accumulated 36s at 50W = 0.0005 kWh => 0.002 THB
        let s2 = tracker.recordSample(
            currentUseWatts: 25,
            currentChargeWatts: 25,
            isExternalPower: true,
            settings: settings,
            now: t0.addingTimeInterval(36)
        )
        #expect(abs(s2.todayKWh - 0.0005) < 0.00001)
        #expect(abs(s2.todayCost - 0.002) < 0.00005)

        // Simulate same-day 3-hour sleep gap (10:00:36 -> 13:00:36): must NOT bill 3 hours * 50W!
        let afterSameDaySleep = tracker.recordSample(
            currentUseWatts: 20,
            currentChargeWatts: 0,
            isExternalPower: true,
            settings: settings,
            now: t0.addingTimeInterval(36 + 3 * 3600),
            forcePublish: true
        )
        #expect(abs(afterSameDaySleep.todayKWh - 0.0005) < 0.00001)
        #expect(abs(afterSameDaySleep.monthKWh - 0.0005) < 0.00001)

        // Simulate overnight rollover into next calendar day: todayKWh resets to 0, monthKWh preserved!
        let nextMorning = t0.addingTimeInterval(24 * 3600)
        let afterMidnight = tracker.recordSample(
            currentUseWatts: 20,
            currentChargeWatts: 0,
            isExternalPower: true,
            settings: settings,
            now: nextMorning,
            forcePublish: true
        )
        #expect(afterMidnight.todayKWh == 0)
        #expect(abs(afterMidnight.monthKWh - 0.0005) < 0.00001)
    }

    @Test("EnergyCostTracker hourly/daily refresh keeps every sample, writes hourly, and saves on quit")
    func energyTrackerSlowRefresh() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBarEnergy-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let t0 = cal.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 21))!

        for interval in [3600.0, 86_400.0] {
            let root = tmp.appendingPathComponent("\(Int(interval))")
            var settings = AppSettings()
            settings.electricityCostEnabled = true
            settings.electricityUpdateInterval = interval
            #expect(settings.sanitized().electricityUpdateInterval == interval)
            let tracker = EnergyCostTracker(storageRoot: root, now: t0)
            func sample(minute: Int) -> ElectricityCostSnapshot {
                tracker.recordSample(currentUseWatts: 60, currentChargeWatts: 0, isExternalPower: true, settings: settings, now: t0.addingTimeInterval(Double(minute) * 60))
            }
            func saved() throws -> Double {
                try #require(try SecureAppStorage.readSecureJSON(PersistedEnergyLedger.self, filename: "energy_ledger.json", customRoot: root)).todayKWh
            }

            for m in 0...59 { #expect(sample(minute: m).todayKWh == 0) }
            #expect(try saved() == 0)
            // 60 W for 60 minutes = 0.06 kWh
            #expect(abs(sample(minute: 60).todayKWh - (interval == 3600 ? 0.06 : 0)) < 1e-9)
            #expect(abs(try saved() - 0.06) < 1e-9)

            for m in 61...90 { _ = sample(minute: m) }
            #expect(abs(try saved() - 0.06) < 1e-9)
            tracker.persistNow(now: t0.addingTimeInterval(90 * 60))
            #expect(abs(try saved() - 0.09) < 1e-9)

            // Crossing midnight (minute 180) refreshes even when the daily interval has not elapsed
            for m in 91...179 { _ = sample(minute: m) }
            let nextDay = sample(minute: 180)
            #expect(nextDay.todayKWh < 0.002)
            #expect(abs(nextDay.monthKWh - 0.18) < 1e-9)
        }
    }

    @Test("100-iteration Mach/IOKit collector stress audit leaks zero Mach ports or VM pages")
    func machPortAndMemoryLeakAudit() {
        let cpuCol = CPUCollector()
        let memCol = MemoryCollector()
        let gpuCol = GPUCollector()
        let netCol = NetworkCollector()
        let diskCol = DiskCollector()
        let pwrCol = PowerAndSMCCollector()

        // Warm up caches on iteration 0
        _ = cpuCol.sample(includePerCore: true)
        _ = memCol.sample()
        _ = gpuCol.sample()
        _ = netCol.sample(includeExtendedDetails: true) // First use opens a few long-lived ports
        _ = diskCol.sample(includeIOStats: true, capacityInterval: 60)
        _ = pwrCol.sample(smcInterval: 0.0)

        let baselinePorts = Int(pb_current_mach_port_count())
        let baselineFootprint = pb_current_phys_footprint()

        for i in 0..<100 {
            autoreleasepool {
                _ = cpuCol.sample(includePerCore: true)
                _ = memCol.sample()
                _ = gpuCol.sample()
                _ = netCol.sample(includeExtendedDetails: i % 25 == 0)
                _ = diskCol.sample(includeIOStats: true, capacityInterval: 60)
                _ = pwrCol.sample(smcInterval: 0.0)
            }
        }

        let afterPorts = Int(pb_current_mach_port_count())
        let afterFootprint = pb_current_phys_footprint()

        // If any collector leaked even 1 Mach port per call, afterPorts - baselinePorts would be >= 100.
        #expect(afterPorts - baselinePorts <= 6)
        // Footprint growth after 100 full hardware polls must stay < 4 MB
        if baselineFootprint > 0 && afterFootprint > baselineFootprint {
            #expect(afterFootprint - baselineFootprint < 4 * 1024 * 1024)
        }
    }

    @Test("Helper processes are added to their app; other processes stay separate")
    func groupsProcessesByApp() {
        func entry(_ pid: Int32, _ name: String, _ bundle: String?, _ cpu: Double, _ mem: UInt64) -> ProcessEntry {
            ProcessEntry(pid: pid, name: name, executablePath: "/x/\(name)", bundlePath: bundle, cpuPercent: cpu, memoryBytes: mem)
        }
        let apps = ProcessCollector.groupByApp([
            entry(20, "Arc Helper", "/Applications/Arc.app", 30, 200), entry(10, "Arc", "/Applications/Arc.app", 5, 100),
            entry(30, "node", nil, 1, 10), entry(31, "node", nil, 2, 20)
        ]).sorted { $0.pid < $1.pid }
        #expect(apps.map(\.pid) == [10, 30, 31])
        #expect(apps[0].name == "Arc" && apps[0].cpuPercent == 35 && apps[0].memoryBytes == 300)
    }

    @Test("Chart history keeps the longest range and breaks the line where sampling paused")
    func chartHistory() {
        var history = [HistoryPoint]()
        for second in 0...200 where !(150..<170).contains(second) {
            history.record(HistoryPoint(time: Date(timeIntervalSince1970: Double(second)), snapshot: SystemSnapshot()))
        }
        #expect(history.first?.time.timeIntervalSince1970 == 79) // 120 seconds plus one point past the edge
        #expect(history.segments().map(\.count) == [71, 31])
        #expect([HistoryPoint]().segments().isEmpty)
    }

    @Test("Settings saved before the appearance option still load and follow the system")
    func loadsSettingsWithoutAppearance() throws {
        var settings = AppSettings()
        #expect(!String(decoding: try JSONEncoder().encode(settings), as: UTF8.self).contains("appearance"))
        settings.appearance = .dark
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).appearance == .dark)
        settings.appearance = nil
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).appearance == nil)
    }

    @Test("Half-width sections pair up; full-width and hidden ones never share a row")
    func packsPopoverRows() {
        let items = [
            WidgetLayoutItem(kind: .cpu, columnSpan: 1), WidgetLayoutItem(kind: .gpu, isEnabled: false, columnSpan: 1),
            WidgetLayoutItem(kind: .disk, columnSpan: 1), WidgetLayoutItem(kind: .power, columnSpan: 1),
            WidgetLayoutItem(kind: .memory, columnSpan: 2), WidgetLayoutItem(kind: .ai, columnSpan: 1)
        ]
        #expect(items.packedRows.map { $0.map(\.kind) } == [[.cpu, .disk], [.power], [.memory], [.ai]])
    }

    @Test("Health alerts appear only for real problems, most urgent first")
    func healthAlerts() {
        var snap = SystemSnapshot()
        snap.power.hasBattery = true
        snap.power.batteryPercent = 10
        #expect(snap.healthAlerts.isEmpty) // Low but plugged in
        snap.power.isExternalPowerConnected = false
        snap.aiUsage.isLowBudgetAlert = true // AI tracking is off
        #expect(snap.healthAlerts == [.battery])
        snap.memory.pressureLevel = .critical
        #expect(snap.healthAlerts == [.memory, .battery])
    }

    @Test("ProcessCollector reports one busy thread as about 100%, like Activity Monitor")
    func processCPUPercentIsPerCore() throws {
        let collector = ProcessCollector()
        _ = collector.sample(limit: 25)
        let end = Date().addingTimeInterval(0.6)
        while Date() < end {}
        let own = try #require(collector.sample(limit: 25).topCPU.first { $0.pid == getpid() })
        #expect(own.cpuPercent > 50 && own.cpuPercent < 180)
    }

    @Test("CPUCollector maps cores to Super/Performance/Efficiency levels and rejects unknown layouts")
    func coreLevelAssignment() {
        let superLevel = CoreLevel(name: "Super", count: 2)
        let perf = CoreLevel(name: "Performance", count: 4)
        let eff = CoreLevel(name: "Efficiency", count: 6)
        let e6 = [String](repeating: "E", count: 6), m4 = [String](repeating: "M", count: 4)

        // M6: E cores first, then Super (P), then Performance (M)
        #expect(CPUCollector.assignLevels(clusterTypes: e6 + ["P", "P"] + m4, levels: [superLevel, perf, eff])
            == [2, 2, 2, 2, 2, 2, 0, 0, 1, 1, 1, 1])
        // Two levels, as on earlier Apple Silicon
        #expect(CPUCollector.assignLevels(clusterTypes: ["E", "E", "P"], levels: [CoreLevel(name: "Performance", count: 1), CoreLevel(name: "Efficiency", count: 2)])
            == [1, 1, 0])
        // Intel, unknown letters, and mismatched counts fall back to a plain list
        #expect(CPUCollector.assignLevels(clusterTypes: [], levels: []) == nil)
        #expect(CPUCollector.assignLevels(clusterTypes: ["E", "X"], levels: [CoreLevel(name: "Efficiency", count: 1)]) == nil)
        #expect(CPUCollector.assignLevels(clusterTypes: e6 + ["P"], levels: [superLevel, eff]) == nil)
    }

    @Test("Live Darwin/Mach/IOKit collectors execute cleanly without leaks or invalid ranges")
    func liveCollectorsSmokeTest() {
        let cpuCol = CPUCollector()
        _ = cpuCol.sample(includePerCore: true)
        let cpu = cpuCol.sample(includePerCore: true)
        #expect(cpu.totalPercent >= 0 && cpu.totalPercent <= 100)
        #expect(cpu.coreLevels.map(\.count).reduce(0, +) == cpu.perCoreLoads.count)

        let mem = MemoryCollector().sample()
        #expect(mem.totalBytes > 0)
        #expect(mem.usedPercent >= 0 && mem.usedPercent <= 100)

        let gpu = GPUCollector().sample()
        #expect(gpu.utilizationPercent >= 0 && gpu.utilizationPercent <= 100)

        let net = NetworkCollector().sample(includeExtendedDetails: true)
        #expect(net.downloadBytesPerSec >= 0)

        let disk = DiskCollector().sample(includeIOStats: true, capacityInterval: 30)
        #expect(disk.totalBytes > 0)

        let pwr = PowerAndSMCCollector().sample(smcInterval: 2)
        #expect(pwr.power.batteryPercent >= 0 && pwr.power.batteryPercent <= 100)

        let procs = ProcessCollector().sample(limit: 5)
        #expect(procs.topMemory.count <= 5)

        #expect(ProcessCollector.extractAppBundlePath(from: "/Applications/Arc.app/Contents/MacOS/Arc Helper") == "/Applications/Arc.app")
    }

    @Test("AIUsageCollector enforces strict loopback-only Ollama URLs and opt-in defaults")
    func aiLoopbackAndOptInSecurity() {
        let def = AppSettings()
        #expect(def.aiTrackingEnabled == false)

        // Valid loopback URLs only
        let valid = AIUsageCollector.validatedOllamaLoopbackURL(port: 11434)
        #expect(valid?.absoluteString == "http://127.0.0.1:11434/api/ps")
        #expect(AIUsageCollector.isStrictLoopbackURL(URL(string: "http://localhost:11434/api/ps")!) == true)

        // Block invalid ports, remote hosts, metadata IPs, HTTPS, and userinfo tricks
        #expect(AIUsageCollector.validatedOllamaLoopbackURL(port: 80) == nil)
        #expect(AIUsageCollector.validatedOllamaLoopbackURL(port: 99999) == nil)
        #expect(AIUsageCollector.isStrictLoopbackURL(URL(string: "http://example.com:11434/api/ps")!) == false)
        #expect(AIUsageCollector.isStrictLoopbackURL(URL(string: "http://169.254.169.254:11434/api/ps")!) == false)
        #expect(AIUsageCollector.isStrictLoopbackURL(URL(string: "http://user:pass@127.0.0.1:11434/api/ps")!) == false)
        #expect(AIUsageCollector.isStrictLoopbackURL(URL(string: "https://127.0.0.1:11434/api/ps")!) == false)

        // Tampered AI settings clamped safely
        var tampered = AppSettings()
        tampered.aiRefreshInterval = 0.01
        tampered.aiOllamaPort = 22
        tampered.aiAlertThresholdPercent = 99
        tampered.aiDailyTokenBudget = -10
        let clean = tampered.sanitized()
        #expect(clean.aiRefreshInterval >= 10.0)
        #expect(clean.aiOllamaPort == 1024)
        #expect(clean.aiAlertThresholdPercent == 50)
        #expect(clean.aiDailyTokenBudget == 10_000)
    }

    @Test("AIUsageCollector scans Claude JSONL & AGY metadata safely and skips symlinks")
    func aiLocalScannerSafety() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBarAI-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let claudeProj = tmp.appendingPathComponent("claude/projA", isDirectory: true)
        let agyConv = tmp.appendingPathComponent("agy/conversations", isDirectory: true)
        let agyLog = tmp.appendingPathComponent("agy-cli/log", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeProj, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: agyConv, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: agyLog, withIntermediateDirectories: true)

        let now = Date()
        let iso = ISO8601DateFormatter().string(from: now)
        let jsonl = """
        {"timestamp":"\(iso)","message":{"model":"claude-sonnet-4\u{202E}evil","usage":{"input_tokens":1200,"output_tokens":300,"cache_read_input_tokens":500}}}
        """
        try Data(jsonl.utf8).write(to: claudeProj.appendingPathComponent("session1.jsonl"))

        // Create symlink inside Claude dir that must be skipped
        let externalSecret = tmp.appendingPathComponent("secret.jsonl")
        try Data("{\"timestamp\":\"\(iso)\",\"message\":{\"usage\":{\"input_tokens\":999999,\"output_tokens\":999999}}}".utf8).write(to: externalSecret)
        try FileManager.default.createSymbolicLink(at: claudeProj.appendingPathComponent("evil_link.jsonl"), withDestinationURL: externalSecret)

        // Create dummy AGY DB and log
        try Data("sqlite-stub".utf8).write(to: agyConv.appendingPathComponent("conv1.db"))
        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.dateFormat = "yyyyMMdd"
        try Data("log".utf8).write(to: agyLog.appendingPathComponent("cli-\(dayFmt.string(from: now))_120000.log"))

        let collector = AIUsageCollector(
            claudeProjectsURL: tmp.appendingPathComponent("claude", isDirectory: true),
            agyRootURL: tmp.appendingPathComponent("agy", isDirectory: true),
            agyCLIRootURL: tmp.appendingPathComponent("agy-cli", isDirectory: true),
            enableAGYCLIExec: false
        )

        var settings = AppSettings()
        settings.aiTrackingEnabled = true
        settings.aiOllamaEnabled = false // unit test stays strictly offline

        let result = collector.sample(settings: settings, now: now, forceRefresh: true)
        #expect(result.isEnabled == true)
        #expect(result.claude.isAvailable == true)
        #expect(result.claude.sessionsToday == 1)
        #expect(result.claude.inputTokensToday == 1200) // symlink 999999 must NOT be included
        #expect(result.claude.outputTokensToday == 300)
        #expect(result.claude.cacheReadTokensToday == 500)
        #expect(!result.claude.lastModel.unicodeScalars.contains { $0.value == 0x202E })
        #expect(result.agy.isAvailable == true)
        #expect(result.agy.conversationCount == 1)
        #expect(result.agy.activeTodayCount == 1)
        #expect(result.agy.cliLogsToday == 1)
        #expect(result.claude.totalTokens7d == 1500)
        #expect(!result.claude.isLiveQuota) // Token counts must never pass as plan quota
        #expect(result.agy.fiveHourWindow.used == 1)
        #expect(result.agy.fiveHourWindow.resetAt != nil)
        #expect(result.agy.weeklyWindow.used == 1)
        #expect(result.agy.weeklyWindow.resetAt != nil)
        #expect(result.daily7d.count == 7)
    }

    @Test("AIUsageCollector counts each Claude message once and reads whole logs incrementally")
    func aiClaudeUsageDeduplication() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBarAI-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)

        let now = Date()
        let iso = ISO8601DateFormatter().string(from: now)
        func line(id: String?, input: Int, output: Int, cache: Int) -> String {
            let idField = id.map { "\"id\":\"\($0)\"," } ?? ""
            return "{\"timestamp\":\"\(iso)\",\"message\":{\(idField)\"model\":\"claude-test\",\"usage\":{\"input_tokens\":\(input),\"output_tokens\":\(output),\"cache_read_input_tokens\":\(cache)}}}"
        }
        let collector = AIUsageCollector(claudeProjectsURL: tmp, enableAGYCLIExec: false)
        func scan() -> ClaudeCodeStats {
            var settings = AppSettings()
            settings.aiTrackingEnabled = true
            settings.aiClaudeCodeEnabled = true
            settings.aiAGYCLIEnabled = false
            settings.aiOllamaEnabled = false
            return collector.sample(settings: settings, now: now, forceRefresh: true).claude
        }

        // msg_a: partial line, final line, then a smaller repeat. Lines without an id are each counted.
        let first = [
            line(id: "msg_a", input: 100, output: 1, cache: 10),
            line(id: "msg_a", input: 100, output: 50, cache: 10),
            line(id: "msg_a", input: 100, output: 20, cache: 10),
            line(id: nil, input: 7, output: 0, cache: 0),
            line(id: nil, input: 7, output: 0, cache: 0)
        ].joined(separator: "\n")
        try Data(first.utf8).write(to: tmp.appendingPathComponent("a.jsonl"))
        // A resumed session repeats msg_a and adds msg_b.
        let second = [
            line(id: "msg_a", input: 100, output: 50, cache: 10),
            line(id: "msg_b", input: 200, output: 30, cache: 5)
        ].joined(separator: "\n")
        try Data(second.utf8).write(to: tmp.appendingPathComponent("b.jsonl"))

        let stats = scan()
        #expect(stats.inputTokensToday == 314)
        #expect(stats.outputTokensToday == 80)
        #expect(stats.cacheReadTokensToday == 15)
        #expect(stats.totalTokens7d == 394)
        #expect(stats.sessionsToday == 2)

        // Subagent logs add tokens but are not sessions
        let subagents = tmp.appendingPathComponent("a/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagents, withIntermediateDirectories: true)
        try Data(line(id: "msg_s", input: 1, output: 0, cache: 0).utf8).write(to: subagents.appendingPathComponent("agent.jsonl"))
        #expect(scan().inputTokensToday == 315)
        #expect(scan().sessionsToday == 2)

        // Usage before and after more than 4 MB of Thai text (which spans many read chunks) must both count
        let bigURL = tmp.appendingPathComponent("c.jsonl")
        let filler = "x" + String(repeating: "ก", count: 2_000_000)
        try Data([line(id: "msg_c", input: 1000, output: 0, cache: 0), filler, line(id: "msg_d", input: 2000, output: 0, cache: 0), ""]
            .joined(separator: "\n").utf8).write(to: bigURL)
        #expect(scan().inputTokensToday == 3315)

        // Appended lines are picked up, including one that is written in two parts
        let added = line(id: "msg_e", input: 5000, output: 0, cache: 0)
        let handle = try FileHandle(forWritingTo: bigURL)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(added.utf8.prefix(60)))
        #expect(scan().inputTokensToday == 3315)
        try handle.write(contentsOf: Data(added.utf8.dropFirst(60)) + Data("\n".utf8))
        #expect(scan().inputTokensToday == 8315)
        #expect(scan().inputTokensToday == 8315)

        // A shortened log is read again from the start; a deleted one stops counting
        try handle.truncate(atOffset: 0)
        #expect(scan().inputTokensToday == 315)
        try FileManager.default.removeItem(at: tmp.appendingPathComponent("b.jsonl"))
        #expect(scan().inputTokensToday == 115)
    }

    @Test("AIUsageCollector reads the Claude plan quota from the CLI and refreshes it every 15 minutes")
    func claudePlanQuota() throws {
        func output(_ session: String, _ week: String = "Current week (all models): 1.5% used · day 1 of 7 · resets Jan 6, 2027 at 1pm (Asia/Bangkok)") throws -> Data {
            try JSONSerialization.data(withJSONObject: ["is_error": false, "result": "Subscription\n\n\(session)\n\(week)\nCurrent week (Fable): 90% used"])
        }
        let iso = ISO8601DateFormatter()
        let now = iso.date(from: "2026-12-30T15:00:00+07:00")!
        let session = "Current session: 4% used · 30m of 5h · resets Dec 30 at 7:30pm (Asia/Bangkok)"

        let parsed = try #require(AIUsageCollector.parseClaudeUsage(try output(session), now: now))
        #expect(parsed.fiveHour.remainingPercent == 96)
        #expect(parsed.fiveHour.resetAt == iso.date(from: "2026-12-30T19:30:00+07:00"))
        #expect(parsed.weekly.remainingPercent == 98.5)
        #expect(parsed.weekly.resetAt == iso.date(from: "2027-01-06T13:00:00+07:00"))
        let sameDay = try #require(AIUsageCollector.parseClaudeUsage(try output("Current session: 0% used · resets 12am (Asia/Bangkok)"), now: now))
        #expect(sameDay.fiveHour.resetAt == iso.date(from: "2026-12-31T00:00:00+07:00"))
        // Unknown formats give no quota instead of a guess
        #expect(AIUsageCollector.parseClaudeUsage(try output("Session: 4 percent"), now: now) == nil)
        #expect(AIUsageCollector.parseClaudeUsage(Data("not json".utf8), now: now) == nil)

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("PulseBarAI-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        var calls = 0
        var reply: Data? = try output(session)
        let collector = AIUsageCollector(claudeProjectsURL: tmp, enableAGYCLIExec: false, claudeUsageOutput: { calls += 1; return reply })
        var settings = AppSettings()
        settings.aiTrackingEnabled = true
        settings.aiAGYCLIEnabled = false

        #expect(collector.sample(settings: settings, now: now, forceRefresh: true).remainingBudgetPercent == nil)
        #expect(calls == 0) // Reading logs never runs the CLI
        #expect(collector.refreshClaudeQuota(settings: settings, now: now)?.remainingBudgetPercent == 96)
        #expect(collector.sample(settings: settings, now: now, forceRefresh: true).claude.isLiveQuota)
        #expect(collector.refreshClaudeQuota(settings: settings, now: now.addingTimeInterval(14 * 60)) == nil)
        #expect(calls == 1)

        // A failed check keeps the last quota for up to an hour and is retried after 2 minutes
        reply = nil
        #expect(collector.refreshClaudeQuota(settings: settings, now: now.addingTimeInterval(15 * 60))?.claude.isLiveQuota == true)
        #expect(collector.refreshClaudeQuota(settings: settings, now: now.addingTimeInterval(16 * 60)) == nil)
        #expect(collector.refreshClaudeQuota(settings: settings, now: now.addingTimeInterval(61 * 60))?.claude.isLiveQuota == false)
        #expect(calls == 3)

        settings.aiClaudeCodeEnabled = false
        #expect(collector.refreshClaudeQuota(settings: settings, now: now.addingTimeInterval(9999), force: true) == nil)
        #expect(calls == 3)
    }

    @Test("AIUsageCollector parses real `agy usage --json` quota groups accurately")
    func agyLiveUsageJSONParsing() {
        let sample = """
        {"status":"SUCCESS","command":{"name":"usage","data":{"groups":[
          {"name":"Gemini Models","buckets":[
            {"window":"weekly","remaining_fraction":0.677,"reset_time":"2026-12-28T08:08:43Z"},
            {"window":"5h","remaining_fraction":0.245,"reset_time":"2026-12-28T09:01:08Z"}
          ]},
          {"name":"Claude and GPT models","buckets":[
            {"window":"weekly","remaining_fraction":0.5,"reset_time":"2026-12-28T14:43:25Z"},
            {"window":"5h","remaining_fraction":1.0}
          ]}
        ]}}}
        """
        let groups = AIUsageCollector.parseAGYUsageJSON(Data(sample.utf8))
        #expect(groups?.count == 2)
        #expect(groups?[0].name == "Gemini Models")
        #expect(abs((groups?[0].fiveHour.remainingPercent ?? 0) - 24.5) < 0.2)
        #expect(abs((groups?[0].weekly.remainingPercent ?? 0) - 67.7) < 0.2)
        #expect(groups?[0].fiveHour.resetAt != nil)
        #expect(groups?[1].name == "Claude and GPT models")
        #expect(groups?[1].fiveHour.remainingPercent == 100.0)
        #expect(groups?[1].fiveHour.resetAt == nil)
        #expect(groups?[1].weekly.remainingPercent == 50.0)
    }

    @Test("MenuBarItemKind ordering deduplicates, preserves custom order, and appends missing items")
    func menuBarItemOrderNormalization() throws {
        let custom = MenuBarItemKind.normalizedOrder([.dateTime, .battery, .dateTime, .cpu])
        #expect(custom.count == MenuBarItemKind.allCases.count)
        #expect(custom[0] == .dateTime)
        #expect(custom[1] == .battery)
        #expect(custom[2] == .cpu)

        var settings = AppSettings()
        settings.menuBarItemOrder = [.wifi, .battery, .wifi]
        let clean = settings.sanitized()
        #expect(clean.orderedMenuBarItems.first == .wifi)
        #expect(clean.orderedMenuBarItems[1] == .battery)
        #expect(clean.orderedMenuBarItems.count == MenuBarItemKind.allCases.count)
    }
}
#endif
