import SwiftUI
import PulseBarCore

public struct BentoOverviewView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    let onSelectModule: (PopoverModule) -> Void

    public var body: some View {
        VStack(spacing: 8) {
            ForEach(coordinator.settings.widgets.packedRows, id: \.first?.id) { row in
                HStack(spacing: 8) {
                    ForEach(row) { item in
                        // CPU shows a bar per core, so it needs more room than the card beside it
                        let narrowed = row.count == 2 && item.kind != .cpu && row.contains { $0.kind == .cpu }
                        widgetCard(for: item)
                            .frame(width: narrowed ? 150 : nil)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func widgetCard(for item: WidgetLayoutItem) -> some View {
        switch item.kind {
        case .cpu: cpuCard
        case .gpu: gpuCard
        case .memory: memoryCard
        case .network: networkCard
        case .disk: diskCard
        case .power: powerCard
        case .ai: aiCard
        case .processes: appsCard
        }
    }

    // MARK: - CPU and GPU

    private var cpuCard: some View {
        let cpu = coordinator.snapshot.cpu
        return card(.cpu) {
            cardTitle("CPU", symbol: "cpu", color: PulseTheme.accentBlue, trailing: coordinator.settings.temperatureUnit.format(cpu.temperatureC))
            HStack(spacing: 10) {
                bigNumber("\(Int(cpu.totalPercent.rounded()))%")
                SparklineCanvas(values: coordinator.snapshot.cpuHistory, primaryColor: PulseTheme.accentBlue)
                    .frame(height: 36)
            }
            CoreBarsView(cpu: cpu)
            note(String(format: "User %.0f%%, system %.0f%%", cpu.userPercent, cpu.systemPercent))
        }
    }

    private var gpuCard: some View {
        let gpu = coordinator.snapshot.gpu
        let memory = PulseTheme.formatMemory(gpu.inUseMemoryBytes)
        return card(.gpu) {
            cardTitle("GPU", symbol: "display", color: PulseTheme.accentCyan, trailing: coordinator.settings.temperatureUnit.format(gpu.temperatureC))
            bigNumber("\(Int(gpu.utilizationPercent.rounded()))%")
            Spacer(minLength: 0)
            SparklineCanvas(values: coordinator.snapshot.gpuHistory, primaryColor: PulseTheme.accentCyan)
                .frame(height: 36)
            note(gpu.coreCount > 0 ? "\(gpu.coreCount) cores, \(memory)" : memory)
        }
    }

    // MARK: - Memory

    private var memoryCard: some View {
        let mem = coordinator.snapshot.memory
        let total = max(1, Double(mem.totalBytes))
        let parts: [(name: String, bytes: UInt64, color: Color)] = [
            ("Active", mem.activeBytes, PulseTheme.accentPurple),
            ("Wired", mem.wiredBytes, PulseTheme.accentPink),
            ("Compressed", mem.compressedBytes, PulseTheme.accentIndigo)
        ]
        return card(.memory) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                cardTitle("Memory", symbol: "memorychip", color: PulseTheme.accentPurple)
                Text(PulseTheme.formatGB(mem.usedBytes).replacingOccurrences(of: " GB", with: ""))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(alertColor(.memory))
                note("of \(PulseTheme.formatGB(mem.totalBytes, decimals: 0))")
            }
            .monospacedDigit()

            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.name) { part in
                        part.color.frame(width: geo.size.width * min(1, Double(part.bytes) / total))
                    }
                }
            }
            .frame(height: 18)
            .background(PulseTheme.surfaceHighest)
            .clipShape(RoundedRectangle(cornerRadius: 5))

            HStack(spacing: 4) {
                ForEach(parts, id: \.name) { part in
                    RoundedRectangle(cornerRadius: 2).fill(part.color).frame(width: 8, height: 8)
                    note("\(part.name) \(PulseTheme.formatGB(part.bytes))", size: 11)
                    Spacer(minLength: 0)
                }
                note("Swap \(PulseTheme.formatGB(mem.swapUsedBytes))", size: 11)
            }
        }
    }

    // MARK: - Network

    private var networkCard: some View {
        let net = coordinator.snapshot.network
        let unit = coordinator.settings.throughputUnit
        return card(.network) {
            cardTitle(
                net.ssidOrType, symbol: "wifi", color: PulseTheme.accentGreen,
                trailing: net.rssiDBm != 0 ? "\(net.localIPv4), signal \(net.rssiDBm) dBm" : net.localIPv4
            )
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    speed("↓", unit.format(bytesPerSec: net.downloadBytesPerSec), color: PulseTheme.accentCyan)
                    speed("↑", unit.format(bytesPerSec: net.uploadBytesPerSec), color: PulseTheme.accentGreen)
                }
                .frame(width: 112, alignment: .leading)
                MirroredAreaCanvas(
                    up: coordinator.snapshot.netDownHistory, down: coordinator.snapshot.netUpHistory,
                    upColor: PulseTheme.accentCyan, downColor: PulseTheme.accentGreen
                )
                .frame(height: 40)
            }
        }
    }

    private func speed(_ arrow: String, _ value: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Text(arrow).foregroundStyle(color)
            Text(value).foregroundStyle(PulseTheme.textPrimary)
        }
        .font(.system(size: 15, weight: .semibold))
        .monospacedDigit()
        .lineLimit(1)
    }

    // MARK: - Power and disk

    private var powerCard: some View {
        let p = coordinator.snapshot.power
        let cost = coordinator.snapshot.electricityCost
        let isLow = coordinator.snapshot.healthAlerts.contains(.battery)
        let color = isLow ? PulseTheme.accentRed : PulseTheme.accentGreen
        let watts = String(format: "%.1f W", p.currentUseWatts)
        let status = p.isCharging ? "Charging, \(PulseTheme.formatChargeWatts(p.currentChargeWatts))" : (p.isExternalPowerConnected ? "Plugged in" : "On battery")
        return card(.power) {
            cardTitle(p.hasBattery ? "Battery" : "Power", symbol: "bolt", color: color)
            if p.hasBattery {
                HStack(spacing: 10) {
                    GeometryReader { geo in
                        RoundedRectangle(cornerRadius: 3).fill(color)
                            .frame(width: geo.size.width * Double(p.batteryPercent) / 100)
                    }
                    .padding(5)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(PulseTheme.textMuted, lineWidth: 2))
                    .frame(width: 58, height: 28)
                    bigNumber("\(p.batteryPercent)%", size: 24, color: isLow ? color : PulseTheme.textPrimary)
                }
                note(status)
            } else {
                bigNumber(watts, size: 24)
            }
            note([p.hasBattery ? "Using \(watts)" : nil, p.fanLeftRPM > 0 ? "fan \(p.fanLeftRPM.formatted()) rpm" : nil].compactMap { $0 }.joined(separator: ", "))
            if cost.isEnabled {
                note("\(PulseTheme.formatMoney(cost.todayCost, symbol: cost.currencySymbol)) today")
            }
        }
    }

    private var diskCard: some View {
        let disk = coordinator.snapshot.disk
        let unit = coordinator.settings.throughputUnit
        return card(.disk) {
            cardTitle("Disk", symbol: "internaldrive", color: PulseTheme.textMuted)
            HStack(spacing: 10) {
                Circle()
                    .stroke(PulseTheme.surfaceHighest, lineWidth: 6)
                    .overlay(
                        Circle()
                            .trim(from: 0, to: disk.usedPercent / 100)
                            .stroke(alertColor(.disk), lineWidth: 6)
                            .rotationEffect(.degrees(-90))
                    )
                    .padding(3)
                    .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(PulseTheme.formatGB(disk.availableBytes, decimals: 0)) free")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(alertColor(.disk))
                    note("of \(PulseTheme.formatGB(disk.totalBytes, decimals: 0)), \(Int(disk.usedPercent.rounded()))% used")
                }
                .monospacedDigit()
            }
            note("Read \(unit.format(bytesPerSec: disk.readBytesPerSec))")
            note("Write \(unit.format(bytesPerSec: disk.writeBytesPerSec))")
        }
    }

    // MARK: - AI usage

    private var aiCard: some View {
        let ai = coordinator.snapshot.aiUsage
        let s = coordinator.settings
        let count = [s.aiClaudeCodeEnabled, s.aiAGYCLIEnabled, s.aiOllamaEnabled].filter { $0 }.count
        return card(.ai) {
            if !ai.isEnabled || count == 0 {
                cardTitle("AI usage", symbol: "asterisk", color: PulseTheme.accentClay)
                note("Turn it on in Settings, AI Providers")
            } else if count == 1 && s.aiClaudeCodeEnabled {
                cardTitle("Claude Code", symbol: "asterisk", color: PulseTheme.accentClay, trailing: claudeStatus(ai.claude))
                quotas(ai.claude.isLiveQuota ? (ai.claude.fiveHourWindow, ai.claude.weeklyWindow) : nil, color: PulseTheme.accentClay)
            } else if count == 1 && s.aiAGYCLIEnabled {
                cardTitle("AGY", symbol: "asterisk", color: PulseTheme.accentCyan, trailing: agyStatus(ai.agy))
                quotas(ai.agy.isAvailable ? (ai.agy.fiveHourWindow, ai.agy.weeklyWindow) : nil, color: PulseTheme.accentCyan)
            } else {
                cardTitle("AI usage", symbol: "asterisk", color: PulseTheme.accentClay, trailing: "Quota left")
                if s.aiClaudeCodeEnabled {
                    aiRow("Claude Code", claudeStatus(ai.claude), color: PulseTheme.accentClay) {
                        quotas(ai.claude.isLiveQuota ? (ai.claude.fiveHourWindow, ai.claude.weeklyWindow) : nil, color: PulseTheme.accentClay, compact: true)
                    }
                }
                if s.aiAGYCLIEnabled {
                    aiRow("AGY", agyStatus(ai.agy), color: PulseTheme.accentCyan) {
                        quotas(ai.agy.isAvailable ? (ai.agy.fiveHourWindow, ai.agy.weeklyWindow) : nil, color: PulseTheme.accentCyan, compact: true)
                    }
                }
                if s.aiOllamaEnabled {
                    aiRow("Ollama", "No quota", color: PulseTheme.accentGreen) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(ollamaStatus(ai.ollama)).font(.system(size: 13)).foregroundStyle(PulseTheme.textPrimary)
                            if !ai.ollama.loadedModels.isEmpty {
                                note("Using \(PulseTheme.formatGB(ai.ollama.totalVRAMBytes)) of memory")
                            }
                        }
                    }
                }
            }
        }
    }

    private func claudeStatus(_ c: ClaudeCodeStats) -> String {
        c.isAvailable ? "\(c.sessionsToday) sessions today" : "Not found"
    }

    private func agyStatus(_ a: AGYCLIStats) -> String {
        a.isAvailable ? "\(a.activeTodayCount) sessions today" : "Not found"
    }

    private func ollamaStatus(_ o: OllamaLocalStats) -> String {
        guard o.isReachable else { return "Not running" }
        switch o.loadedModels.count {
        case 0: return "No model running"
        case 1: return "1 model running"
        default: return "\(o.loadedModels.count) models running"
        }
    }

    private func aiRow<Content: View>(_ name: String, _ status: String, color: Color, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 9) {
            Rectangle().fill(PulseTheme.border).frame(height: 1)
            HStack(alignment: .top, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.system(size: 13, weight: .semibold)).foregroundStyle(PulseTheme.textPrimary)
                        Text(status).font(.system(size: 11)).foregroundStyle(PulseTheme.textMuted)
                    }
                    .lineLimit(1)
                }
                .frame(width: 118, alignment: .leading)
                content().frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.top, 3)
    }

    @ViewBuilder
    private func quotas(_ windows: (fiveHour: QuotaWindowStats, weekly: QuotaWindowStats)?, color: Color, compact: Bool = false) -> some View {
        if let windows {
            HStack(spacing: compact ? 14 : 20) {
                quota("5 hours", windows.fiveHour, color: color, compact: compact)
                quota("Week", windows.weekly, color: color, compact: compact)
            }
        } else {
            note("Quota unavailable")
        }
    }

    private func quota(_ name: String, _ window: QuotaWindowStats, color: Color, compact: Bool) -> some View {
        let left = window.remainingPercent
        let isLow = left <= Double(coordinator.settings.aiAlertThresholdPercent)
        let percent = "\(Int(left.rounded()))%"
        return VStack(alignment: .leading, spacing: compact ? 3 : 4) {
            HStack(alignment: .firstTextBaseline) {
                note(name)
                Spacer(minLength: 2)
                Text(compact ? percent : "\(percent) left")
                    .font(.system(size: compact ? 12 : 15, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(isLow ? PulseTheme.accentRed : PulseTheme.textPrimary)
            }
            LevelBar(fraction: left / 100, color: isLow ? PulseTheme.accentRed : color, height: compact ? 6 : 10)
            Text(window.resetAt == nil ? " " : "Resets \(AIResetFormatter.format(window.resetAt))")
                .font(.system(size: compact ? 11 : 12))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textMuted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    // MARK: - Apps

    private var appsCard: some View {
        let isMemoryLow = coordinator.snapshot.healthAlerts.contains(.memory)
        let apps = (isMemoryLow ? coordinator.snapshot.topMemoryApps : coordinator.snapshot.topCPUApps).prefix(3)
        // Bars compare the listed apps; the floor keeps near-idle apps from looking busy
        let scale = max(25, apps.map(\.cpuPercent).max() ?? 0)
        return Button { onSelectModule(isMemoryLow ? .memory : .cpu) } label: {
            VStack(alignment: .leading, spacing: 6) {
                cardTitle(isMemoryLow ? "Apps using the most memory" : "Busiest apps", symbol: "chart.bar", color: PulseTheme.textMuted, trailing: "CPU and memory")
                if apps.isEmpty {
                    note("Checking apps…")
                }
                ForEach(apps) { app in
                    HStack(spacing: 8) {
                        Image(nsImage: AppIconCache.shared.icon(for: app)).resizable().frame(width: 16, height: 16)
                        Text(app.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        LevelBar(fraction: app.cpuPercent / scale, color: PulseTheme.accentBlue).frame(width: 80)
                        Text(String(format: "%.1f%%", app.cpuPercent)).frame(width: 52, alignment: .trailing)
                        Text(PulseTheme.formatMemory(app.memoryBytes))
                            .foregroundStyle(isMemoryLow && app == apps.first ? PulseTheme.accentRed : PulseTheme.textPrimary)
                            .frame(width: 58, alignment: .trailing)
                    }
                    .font(.system(size: 13))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textPrimary)
                    .frame(height: 20)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Shared pieces

    private func card<Content: View>(_ module: PopoverModule, @ViewBuilder content: () -> Content) -> some View {
        PulseCard(action: { onSelectModule(module) }, fillsHeight: true) {
            VStack(alignment: .leading, spacing: 6, content: content)
        }
    }

    private func cardTitle(_ title: String, symbol: String, color: Color, trailing: String = "") -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(color)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PulseTheme.textPrimary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if !trailing.isEmpty {
                note(trailing).layoutPriority(1)
            }
        }
    }

    private func bigNumber(_ text: String, size: CGFloat = 34, color: Color = PulseTheme.textPrimary) -> some View {
        Text(text)
            .font(.system(size: size, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(color)
            .lineLimit(1)
            .fixedSize()
    }

    private func note(_ text: String, size: CGFloat = 12) -> some View {
        Text(text)
            .font(.system(size: size))
            .monospacedDigit()
            .foregroundStyle(PulseTheme.textMuted)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
    }

    private func alertColor(_ alert: HealthAlert) -> Color {
        coordinator.snapshot.healthAlerts.contains(alert) ? PulseTheme.accentRed : PulseTheme.textPrimary
    }
}
