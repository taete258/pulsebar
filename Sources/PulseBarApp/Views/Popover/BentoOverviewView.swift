import SwiftUI
import PulseBarCore

public struct BentoOverviewView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    let onSelectModule: (PopoverModule) -> Void
    let onOpenDashboard: () -> Void

    private struct GridRow: Identifiable {
        let id = UUID()
        let items: [WidgetLayoutItem]
    }

    private var packedRows: [GridRow] {
        let active = coordinator.settings.widgets.filter(\.isEnabled)
        var rows = [GridRow]()
        var pendingSingle: WidgetLayoutItem?

        for item in active {
            if item.columnSpan == 2 {
                if let single = pendingSingle {
                    rows.append(GridRow(items: [single]))
                    pendingSingle = nil
                }
                rows.append(GridRow(items: [item]))
            } else {
                if let single = pendingSingle {
                    rows.append(GridRow(items: [single, item]))
                    pendingSingle = nil
                } else {
                    pendingSingle = item
                }
            }
        }
        if let single = pendingSingle {
            rows.append(GridRow(items: [single]))
        }
        return rows
    }

    public var body: some View {
        VStack(spacing: 8) {
            ForEach(packedRows) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(row.items) { item in
                        widgetCard(for: item)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func widgetCard(for item: WidgetLayoutItem) -> some View {
        switch item.kind {
        case .cpu:
            cpuCard
        case .gpu:
            gpuCard
        case .memory:
            memoryCard
        case .network:
            networkCard
        case .disk:
            diskCard
        case .power:
            powerCard
        case .ai:
            aiCard
        case .processes:
            processesCard
        }
    }

    private func cardHeader(_ title: String, trailing: String, trailingColor: Color = PulseTheme.textSecondary) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PulseTheme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(trailing)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(trailingColor)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(PulseTheme.textMuted)
        }
    }

    private var cpuCard: some View {
        let cpu = coordinator.snapshot.cpu
        let tempStr = coordinator.settings.temperatureUnit.format(cpu.temperatureC)
        return PulseCard(action: { onSelectModule(.cpu) }) {
            VStack(alignment: .leading, spacing: 8) {
                cardHeader("CPU", trailing: tempStr)
                HStack(spacing: 10) {
                    RingGaugeView(percent: cpu.totalPercent, strokeColor: PulseTheme.accentBlue)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(format: "User %.0f%%", cpu.userPercent))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                        Text(String(format: "Sys  %.0f%%", cpu.systemPercent))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                }
                SparklineCanvas(
                    values: coordinator.snapshot.cpuHistory,
                    fixedMax: 100,
                    primaryColor: PulseTheme.accentBlue
                )
                .frame(height: 22)
            }
        }
    }

    private var gpuCard: some View {
        let gpu = coordinator.snapshot.gpu
        let tempStr = coordinator.settings.temperatureUnit.format(gpu.temperatureC)
        return PulseCard(action: { onSelectModule(.gpu) }) {
            VStack(alignment: .leading, spacing: 8) {
                cardHeader("GPU", trailing: tempStr)
                HStack(spacing: 10) {
                    RingGaugeView(percent: gpu.utilizationPercent, strokeColor: PulseTheme.accentCyan)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(gpu.coreCount > 0 ? "\(gpu.coreCount)-c" : "Metal")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                        Text(PulseTheme.formatShortBytes(gpu.inUseMemoryBytes))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                }
                SparklineCanvas(
                    values: coordinator.snapshot.gpuHistory,
                    fixedMax: 100,
                    primaryColor: PulseTheme.accentCyan
                )
                .frame(height: 22)
            }
        }
    }

    private var memoryCard: some View {
        let mem = coordinator.snapshot.memory
        let total = max(1, Double(mem.totalBytes))
        let activeFrac = CGFloat(min(1, Double(mem.activeBytes) / total))
        let wiredFrac = CGFloat(min(1, Double(mem.wiredBytes) / total))
        let compFrac = CGFloat(min(1, Double(mem.compressedBytes) / total))
        let pressureColor: Color = {
            switch mem.pressureLevel {
            case .normal: return PulseTheme.accentGreen
            case .warning: return PulseTheme.accentAmber
            case .critical: return PulseTheme.accentRed
            }
        }()

        return PulseCard(action: { onSelectModule(.memory) }) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Text("Memory")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    StatusPill(mem.pressureLevel.rawValue, color: pressureColor, showDot: false)
                    Spacer(minLength: 4)
                    Text("\(PulseTheme.formatShortBytes(mem.usedBytes)) / \(PulseTheme.formatGB(mem.totalBytes, decimals: 0))")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.textPrimary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PulseTheme.textMuted)
                }

                GeometryReader { geo in
                    HStack(spacing: 1.5) {
                        Rectangle().fill(PulseTheme.accentBlue).frame(width: max(0, geo.size.width * activeFrac))
                        Rectangle().fill(PulseTheme.accentAmber).frame(width: max(0, geo.size.width * wiredFrac))
                        Rectangle().fill(PulseTheme.accentPurple).frame(width: max(0, geo.size.width * compFrac))
                        Spacer(minLength: 0)
                    }
                }
                .frame(height: 8)
                .background(Capsule().fill(PulseTheme.surfaceHighest))
                .clipShape(Capsule())

                HStack(spacing: 10) {
                    legendDot("Active \(PulseTheme.formatShortBytes(mem.activeBytes))", color: PulseTheme.accentBlue)
                    legendDot("Wired \(PulseTheme.formatShortBytes(mem.wiredBytes))", color: PulseTheme.accentAmber)
                    legendDot("Comp \(PulseTheme.formatShortBytes(mem.compressedBytes))", color: PulseTheme.accentPurple)
                    Spacer(minLength: 0)
                    Text("Swap \(PulseTheme.formatShortBytes(mem.swapUsedBytes))")
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.textSecondary)
                }
            }
        }
    }

    private var networkCard: some View {
        let net = coordinator.snapshot.network
        let unit = coordinator.settings.throughputUnit
        return PulseCard(action: { onSelectModule(.network) }) {
            VStack(alignment: .leading, spacing: 6) {
                cardHeader("Network · \(net.ssidOrType)", trailing: net.localIPv4)
                HStack(spacing: 12) {
                    Text("↓ \(unit.format(bytesPerSec: net.downloadBytesPerSec))")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.accentCyan)
                    Text("↑ \(unit.format(bytesPerSec: net.uploadBytesPerSec))")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.accentGreen)
                    Spacer(minLength: 4)
                    if net.rssiDBm != 0 {
                        Text("RSSI \(net.rssiDBm) dBm")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                }
                SparklineCanvas(
                    values: coordinator.snapshot.netDownHistory,
                    secondaryValues: coordinator.snapshot.netUpHistory,
                    fixedMax: nil,
                    primaryColor: PulseTheme.accentCyan,
                    secondaryColor: PulseTheme.accentGreen
                )
                .frame(height: 24)
            }
        }
    }

    private var diskCard: some View {
        let disk = coordinator.snapshot.disk
        let unit = coordinator.settings.throughputUnit
        return PulseCard(action: { onSelectModule(.disk) }) {
            VStack(alignment: .leading, spacing: 7) {
                cardHeader("Disk", trailing: "\(Int(disk.usedPercent.rounded()))%")
                Text("SSD \(PulseTheme.formatShortBytes(disk.usedBytes)) / \(PulseTheme.formatGB(disk.totalBytes, decimals: 0))")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textPrimary)
                progressBar(percent: disk.usedPercent, color: PulseTheme.accentBlue)
                Text("R \(unit.format(bytesPerSec: disk.readBytesPerSec)) · W \(unit.format(bytesPerSec: disk.writeBytesPerSec))")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textSecondary)
                    .lineLimit(1)
            }
        }
    }

    private var powerCard: some View {
        let p = coordinator.snapshot.power
        let cost = coordinator.snapshot.electricityCost
        let statusStr = p.hasBattery
            ? "\(p.batteryPercent)% \(p.isCharging ? "Chg" : (p.isExternalPowerConnected ? "AC" : "Bat"))"
            : "AC Power"
        let chargeColor = p.currentChargeWatts >= 0 ? PulseTheme.accentGreen : PulseTheme.accentAmber

        return PulseCard(action: { onSelectModule(.power) }) {
            VStack(alignment: .leading, spacing: 7) {
                cardHeader("Power", trailing: statusStr, trailingColor: PulseTheme.accentGreen)
                progressBar(percent: Double(p.batteryPercent), color: PulseTheme.accentGreen)
                HStack {
                    Text(String(format: "Use %.1fW", p.currentUseWatts))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer(minLength: 4)
                    Text("Chg \(PulseTheme.formatShortChargeWatts(p.currentChargeWatts))")
                        .foregroundStyle(chargeColor)
                }
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()

                HStack {
                    if cost.isEnabled {
                        Text("\(PulseTheme.formatMoney(cost.todayCost, symbol: cost.currencySymbol)) today")
                    } else if p.hasBattery {
                        Text("Health \(p.batteryHealthPercent)%")
                    } else {
                        Text("Thermal \(p.thermalStateLabel)")
                    }
                    Spacer(minLength: 4)
                    Text(p.fanLeftRPM > 0 ? "\(p.fanLeftRPM) RPM" : "Fan Idle")
                }
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textSecondary)
                .lineLimit(1)
            }
        }
    }

    private var aiCard: some View {
        let ai = coordinator.snapshot.aiUsage
        let settings = coordinator.settings

        return PulseCard(action: { onSelectModule(.ai) }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("AI Local Stats")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    StatusPill(
                        ai.isEnabled ? "Read Only" : "Opt-in Off",
                        color: ai.isEnabled ? PulseTheme.accentPurple : PulseTheme.textMuted,
                        showDot: ai.isEnabled
                    )
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PulseTheme.textMuted)
                }

                if !ai.isEnabled {
                    HStack(spacing: 6) {
                        AIProviderLogo(.claude, size: 18)
                        AIProviderLogo(.agy, size: 18)
                        AIProviderLogo(.ollama, size: 18)
                        Text("Enable in Settings → AI Providers")
                            .font(.system(size: 11.5))
                            .foregroundStyle(PulseTheme.textSecondary)
                            .lineLimit(1)
                    }
                } else {
                    VStack(spacing: 7) {
                        if settings.aiClaudeCodeEnabled {
                            aiProviderOverviewRow(
                                kind: .claude,
                                name: "Claude Code CLI",
                                statusText: ai.claude.isAvailable ? "\(ai.claude.sessionsToday) sess" : "Not Found",
                                statusColor: ai.claude.isAvailable ? Color(red: 0.92, green: 0.56, blue: 0.40) : PulseTheme.textMuted,
                                isActive: ai.claude.isAvailable,
                                hasQuota: ai.claude.isLiveQuota,
                                fiveHour: ai.claude.fiveHourWindow,
                                weekly: ai.claude.weeklyWindow,
                                barTint: Color(red: 0.90, green: 0.50, blue: 0.34)
                            )
                        }

                        if settings.aiAGYCLIEnabled {
                            aiProviderOverviewRow(
                                kind: .agy,
                                name: "AGY CLI",
                                statusText: ai.agy.isLiveQuota ? "Live CLI" : (ai.agy.isAvailable ? "\(ai.agy.activeTodayCount) today" : "Not Found"),
                                statusColor: ai.agy.isLiveQuota ? PulseTheme.accentGreen : (ai.agy.isAvailable ? PulseTheme.accentBlue : PulseTheme.textMuted),
                                isActive: ai.agy.isAvailable,
                                fiveHour: ai.agy.fiveHourWindow,
                                weekly: ai.agy.weeklyWindow,
                                barTint: PulseTheme.accentBlue
                            )
                        }

                        if settings.aiOllamaEnabled {
                            HStack(spacing: 8) {
                                AIProviderLogo(.ollama, size: 20)
                                Text("Ollama Local")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                Spacer()
                                if ai.ollama.isReachable && !ai.ollama.loadedModels.isEmpty {
                                    Text("VRAM \(PulseTheme.formatShortBytes(ai.ollama.totalVRAMBytes))")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(PulseTheme.textSecondary)
                                }
                                StatusPill(
                                    ai.ollama.isReachable ? ai.ollama.statusNote : "Offline",
                                    color: ai.ollama.isReachable ? PulseTheme.accentGreen : PulseTheme.textMuted,
                                    showDot: ai.ollama.isReachable
                                )
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(PulseTheme.surfaceLow))
                        }
                    }
                }
            }
        }
    }

    private func aiProviderOverviewRow(
        kind: AIProviderKind,
        name: String,
        statusText: String,
        statusColor: Color,
        isActive: Bool,
        hasQuota: Bool = true,
        fiveHour: QuotaWindowStats,
        weekly: QuotaWindowStats,
        barTint: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                AIProviderLogo(kind, size: 20)
                Text(name)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(PulseTheme.textPrimary)
                Spacer()
                StatusPill(statusText, color: statusColor, showDot: isActive)
            }

            if hasQuota {
                HStack(alignment: .top, spacing: 10) {
                    QuotaLimitBarView(title: "5h Limit", window: fiveHour, tint: barTint, compact: true)
                    QuotaLimitBarView(title: "Week Limit", window: weekly, tint: barTint.opacity(0.85), compact: true)
                }
            } else {
                Text("Plan quota unavailable")
                    .font(.system(size: 10.5))
                    .foregroundStyle(PulseTheme.textMuted)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(PulseTheme.surfaceLow))
    }

    private var processesCard: some View {
        let procs = Array(coordinator.snapshot.topCPUProcesses.prefix(3))
        return PulseCard(action: { onSelectModule(.cpu) }) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Top Processes")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Button(action: onOpenDashboard) {
                        Text("See all →")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(PulseTheme.accentBlue)
                    }
                    .buttonStyle(.plain)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PulseTheme.textMuted)
                }
                if procs.isEmpty {
                    Text("Sampling active processes…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(PulseTheme.textSecondary)
                        .padding(.vertical, 4)
                } else {
                    ForEach(procs) { proc in
                        ProcessIconRow(
                            entry: proc,
                            trailingText: String(format: "%.1f%% / %@", proc.cpuPercent, PulseTheme.formatShortBytes(proc.memoryBytes))
                        )
                    }
                }
            }
        }
    }

    private func progressBar(percent: Double, color: Color) -> some View {
        GeometryReader { geo in
            let w = geo.size.width * CGFloat(min(100, max(0, percent)) / 100.0)
            ZStack(alignment: .leading) {
                Capsule().fill(PulseTheme.surfaceHighest)
                Capsule().fill(color).frame(width: w)
            }
        }
        .frame(height: 6)
    }

    private func legendDot(_ label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textSecondary)
        }
    }
}
