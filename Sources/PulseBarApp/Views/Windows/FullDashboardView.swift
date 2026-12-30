import SwiftUI
import PulseBarCore

public struct FullDashboardView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    @LocalState private var sortByMemory: Bool = false
    @LocalState private var rangeSeconds: Int = 60

    private static let nameWidth: CGFloat = 104
    private static let factsWidth: CGFloat = 152

    public init(coordinator: TelemetryCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let s = coordinator.snapshot

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .bottom) {
                    HealthHeader(snapshot: s, size: 26)
                    rangePicker
                }
                HStack(alignment: .top, spacing: 36) {
                    VStack(alignment: .leading, spacing: 20) {
                        tracks(s)
                        VStack(alignment: .leading, spacing: 10) {
                            heading("CPU cores")
                            CoreBarsView(cpu: s.cpu, barHeight: 56, gap: 20)
                        }
                    }
                    VStack(alignment: .leading, spacing: 24) {
                        remaining(s)
                        apps(s)
                    }
                    .frame(width: 340)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
        }
        .font(.system(size: 13))
        .monospacedDigit()
        .foregroundStyle(PulseTheme.textPrimary)
        .frame(minWidth: 940, minHeight: 600)
        .background(PulseTheme.surfaceLow)
    }

    private var rangePicker: some View {
        HStack(spacing: 0) {
            ForEach([(60, "1 min"), (90, "90 sec"), (120, "2 min")], id: \.0) { seconds, title in
                let active = rangeSeconds == seconds
                Button { rangeSeconds = seconds } label: {
                    Text(title)
                        .fontWeight(.medium)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background(RoundedRectangle(cornerRadius: 7).fill(active ? PulseTheme.surfaceHighest : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9).fill(PulseTheme.surface))
    }

    private func heading(_ text: String) -> some View {
        Text(text).fontWeight(.semibold).accessibilityAddTraits(.isHeader)
    }

    // MARK: - Charts

    private func tracks(_ s: SystemSnapshot) -> some View {
        let temp = coordinator.settings.temperatureUnit
        let unit = coordinator.settings.throughputUnit
        let (net, disk, p, cost) = (s.network, s.disk, s.power, s.electricityCost)
        let alerts = s.healthAlerts

        return VStack(spacing: 0) {
            track("CPU", "\(Int(s.cpu.totalPercent.rounded()))%", temp.format(s.cpu.temperatureC), \.cpuPercent, max: 100, PulseTheme.accentBlue, facts: [
                ("User", "\(Int(s.cpu.userPercent.rounded()))%"),
                ("System", "\(Int(s.cpu.systemPercent.rounded()))%"),
                ("Load", String(format: "%.2f", s.cpu.loadAvg1)),
                p.fanLeftRPM > 0 ? ("Fan", "\(p.fanLeftRPM.formatted()) rpm") : nil
            ])
            track("GPU", "\(Int(s.gpu.utilizationPercent.rounded()))%", temp.format(s.gpu.temperatureC), \.gpuPercent, max: 100, PulseTheme.accentCyan, facts: [
                s.gpu.coreCount > 0 ? ("Cores", "\(s.gpu.coreCount)") : nil,
                ("Memory", PulseTheme.formatMemory(s.gpu.inUseMemoryBytes))
            ])
            track("Memory", PulseTheme.formatGB(s.memory.usedBytes), "of \(PulseTheme.formatGB(s.memory.totalBytes, decimals: 0))", \.memoryPercent, max: 100, PulseTheme.accentPurple, isAlert: alerts.contains(.memory), facts: [
                ("Active", PulseTheme.formatGB(s.memory.activeBytes)),
                ("Wired", PulseTheme.formatGB(s.memory.wiredBytes)),
                ("Compressed", PulseTheme.formatGB(s.memory.compressedBytes)),
                ("Swap", PulseTheme.formatGB(s.memory.swapUsedBytes))
            ])
            track("Network", unit.format(bytesPerSec: net.downloadBytesPerSec + net.uploadBytesPerSec), net.ssidOrType, \.networkBytesPerSec, floor: 125_000, PulseTheme.accentGreen, facts: [
                ("Down", unit.format(bytesPerSec: net.downloadBytesPerSec)),
                ("Up", unit.format(bytesPerSec: net.uploadBytesPerSec)),
                ("Address", net.localIPv4),
                net.rssiDBm != 0 ? ("Signal", "\(net.rssiDBm) dBm") : ("Interface", net.interfaceName)
            ])
            track("Disk", unit.format(bytesPerSec: disk.readBytesPerSec + disk.writeBytesPerSec), disk.volumeName, \.diskBytesPerSec, floor: 1_000_000, PulseTheme.accentIndigo, facts: [
                ("Read", unit.format(bytesPerSec: disk.readBytesPerSec)),
                ("Write", unit.format(bytesPerSec: disk.writeBytesPerSec)),
                disk.ssdTemperatureC > 0 ? ("Temperature", temp.format(disk.ssdTemperatureC)) : nil
            ])
            track("Power", String(format: "%.1f W", p.currentUseWatts), cost.isEnabled ? "\(PulseTheme.formatMoney(cost.todayCost, symbol: cost.currencySymbol)) today" : p.thermalStateLabel, \.watts, floor: 20, PulseTheme.accentAmber, isAlert: alerts.contains(.heat), facts: [
                cost.isEnabled ? ("Today", String(format: "%.3f kWh", cost.todayKWh)) : nil,
                cost.isEnabled ? ("This month", PulseTheme.formatMoney(cost.monthCost, symbol: cost.currencySymbol)) : nil,
                p.hasBattery ? ("Battery", PulseTheme.formatChargeWatts(p.currentChargeWatts)) : nil,
                p.hasBattery ? ("Health", "\(p.batteryHealthPercent)%, \(p.cycleCount) cycles") : nil
            ])
            HStack {
                Text("\(rangeSeconds) seconds ago")
                Spacer()
                Text("Now")
            }
            .font(.system(size: 11))
            .foregroundStyle(PulseTheme.textMuted)
            .padding(.leading, Self.nameWidth + 16)
            .padding(.trailing, Self.factsWidth + 16)
            .padding(.top, 6)
            .overlay(alignment: .top) { separator }
        }
    }

    private var separator: some View {
        PulseTheme.border.frame(height: 1)
    }

    private func track(
        _ name: String, _ value: String, _ note: String,
        _ series: KeyPath<HistoryPoint, Double>, max: Double? = nil, floor: Double = 1,
        _ color: Color, isAlert: Bool = false, facts: [(String, String)?]
    ) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).foregroundStyle(PulseTheme.textMuted)
                Text(value)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isAlert ? PulseTheme.accentRed : PulseTheme.textPrimary)
                    .minimumScaleFactor(0.7)
                Text(note).font(.system(size: 11)).foregroundStyle(PulseTheme.textMuted)
            }
            .lineLimit(1)
            .padding(.top, 9)
            .frame(width: Self.nameWidth, alignment: .leading)
            .accessibilityElement(children: .combine)

            TimelineCanvas(history: coordinator.snapshot.history, value: series, seconds: Double(rangeSeconds), fixedMax: max, minimumPeak: floor, color: color)

            VStack(spacing: 2) {
                ForEach(facts.compactMap { $0 }, id: \.0) { fact in
                    HStack(spacing: 6) {
                        Text(fact.0).foregroundStyle(PulseTheme.textMuted)
                        Spacer(minLength: 0)
                        Text(fact.1).minimumScaleFactor(0.8)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.system(size: 11))
            .lineLimit(1)
            .padding(.top, 7)
            .frame(width: Self.factsWidth)
        }
        .frame(height: 76, alignment: .top)
        .overlay(alignment: .top) { separator }
    }

    // MARK: - What is left

    private func remaining(_ s: SystemSnapshot) -> some View {
        let (p, ai, settings) = (s.power, s.aiUsage, coordinator.settings)
        return VStack(alignment: .leading, spacing: 4) {
            heading("Left")
            if p.hasBattery {
                remainingRow("Battery", p.isCharging ? "Charging" : (p.isExternalPowerConnected ? "Plugged in" : "On battery"),
                             Double(p.batteryPercent), PulseTheme.accentGreen, isLow: s.healthAlerts.contains(.battery))
            }
            if ai.isEnabled && settings.aiClaudeCodeEnabled && ai.claude.isLiveQuota {
                quotaRow("Claude, 5 hours", ai.claude.fiveHourWindow, PulseTheme.accentClay)
                quotaRow("Claude, week", ai.claude.weeklyWindow, PulseTheme.accentClay)
            }
            if ai.isEnabled && settings.aiAGYCLIEnabled && ai.agy.isAvailable {
                quotaRow("AGY, 5 hours", ai.agy.fiveHourWindow, PulseTheme.accentCyan)
                quotaRow("AGY, week", ai.agy.weeklyWindow, PulseTheme.accentCyan)
            }
            remainingRow("Disk", "\(PulseTheme.formatGB(s.disk.availableBytes, decimals: 0).replacingOccurrences(of: " GB", with: "")) of \(PulseTheme.formatGB(s.disk.totalBytes, decimals: 0))",
                         100 - s.disk.usedPercent, PulseTheme.textPrimary, isLow: s.healthAlerts.contains(.disk))
        }
    }

    private func quotaRow(_ name: String, _ window: QuotaWindowStats, _ color: Color) -> some View {
        remainingRow(name, window.resetAt == nil ? "" : "Resets \(AIResetFormatter.format(window.resetAt))", window.remainingPercent, color,
                     isLow: window.remainingPercent <= Double(coordinator.settings.aiAlertThresholdPercent))
    }

    private func remainingRow(_ name: String, _ note: String, _ percent: Double, _ color: Color, isLow: Bool) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).fontWeight(.medium)
                if !note.isEmpty {
                    Text(note).font(.system(size: 11)).foregroundStyle(PulseTheme.textMuted)
                }
            }
            .lineLimit(1)
            .frame(width: 124, alignment: .leading)
            LevelBar(fraction: percent / 100, color: isLow ? PulseTheme.accentRed : color)
            Text("\(Int(percent.rounded()))%")
                .fontWeight(.semibold)
                .foregroundStyle(isLow ? PulseTheme.accentRed : PulseTheme.textPrimary)
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 44)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Apps

    private func apps(_ s: SystemSnapshot) -> some View {
        let list = sortByMemory ? s.topMemoryApps : s.topCPUApps
        return VStack(alignment: .leading, spacing: 4) {
            heading("Apps")
            VStack(spacing: 0) {
                appRow(
                    Text("Name").foregroundStyle(PulseTheme.textMuted),
                    sortButton("CPU", active: !sortByMemory) { sortByMemory = false },
                    sortButton("Memory", active: sortByMemory) { sortByMemory = true }
                )
                if list.isEmpty {
                    Text("Checking apps…").foregroundStyle(PulseTheme.textMuted).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                }
                ForEach(list) { app in
                    separator
                    appRow(
                        HStack(spacing: 8) {
                            Image(nsImage: AppIconCache.shared.icon(for: app)).resizable().frame(width: 16, height: 16)
                            Text(app.name).lineLimit(1)
                        },
                        Text(String(format: "%.1f%%", app.cpuPercent)),
                        Text(PulseTheme.formatMemory(app.memoryBytes))
                    )
                }
            }
        }
    }

    private func appRow(_ name: some View, _ cpu: some View, _ memory: some View) -> some View {
        HStack(spacing: 8) {
            name.frame(maxWidth: .infinity, alignment: .leading)
            cpu.frame(width: 64, alignment: .trailing)
            memory.frame(width: 80, alignment: .trailing)
        }
        .frame(height: 32)
    }

    private func sortButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Text(title)
                if active { Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)) }
            }
            .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textMuted)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Sort by \(title)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
