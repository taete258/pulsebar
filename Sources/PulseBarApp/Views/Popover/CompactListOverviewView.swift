import SwiftUI
import PulseBarCore

public struct CompactListOverviewView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    let onSelectModule: (PopoverModule) -> Void

    public var body: some View {
        let s = coordinator.snapshot
        let unit = coordinator.settings.throughputUnit
        let tempUnit = coordinator.settings.temperatureUnit

        VStack(spacing: 6) {
            compactStrip(
                title: "CPU",
                subtitle: String(format: "User %.0f%% · Sys %.0f%%", s.cpu.userPercent, s.cpu.systemPercent),
                value: String(format: "%.0f%% · %@", s.cpu.totalPercent, tempUnit.format(s.cpu.temperatureC)),
                percent: s.cpu.totalPercent,
                color: PulseTheme.accentBlue,
                action: { onSelectModule(.cpu) }
            )
            compactStrip(
                title: "GPU",
                subtitle: s.gpu.coreCount > 0 ? "\(s.gpu.coreCount)-Core Metal" : s.gpu.modelName,
                value: String(format: "%.0f%% · %@", s.gpu.utilizationPercent, tempUnit.format(s.gpu.temperatureC)),
                percent: s.gpu.utilizationPercent,
                color: PulseTheme.accentCyan,
                action: { onSelectModule(.gpu) }
            )
            compactStrip(
                title: "Memory",
                subtitle: "\(s.memory.pressureLevel.rawValue) · Swap \(PulseTheme.formatShortBytes(s.memory.swapUsedBytes))",
                value: "\(PulseTheme.formatShortBytes(s.memory.usedBytes)) / \(PulseTheme.formatGB(s.memory.totalBytes, decimals: 0))",
                percent: s.memory.usedPercent,
                color: PulseTheme.accentPurple,
                action: { onSelectModule(.memory) }
            )
            PulseCard(action: { onSelectModule(.network) }) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Network · \(s.network.ssidOrType)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("IP \(s.network.localIPv4)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("↓ \(unit.format(bytesPerSec: s.network.downloadBytesPerSec))")
                            .foregroundStyle(PulseTheme.accentCyan)
                        Text("↑ \(unit.format(bytesPerSec: s.network.uploadBytesPerSec))")
                            .foregroundStyle(PulseTheme.accentGreen)
                    }
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PulseTheme.textMuted)
                }
            }
            compactStrip(
                title: "Disk",
                subtitle: "R \(unit.format(bytesPerSec: s.disk.readBytesPerSec)) · W \(unit.format(bytesPerSec: s.disk.writeBytesPerSec))",
                value: "\(PulseTheme.formatShortBytes(s.disk.usedBytes)) / \(PulseTheme.formatGB(s.disk.totalBytes, decimals: 0))",
                percent: s.disk.usedPercent,
                color: PulseTheme.accentBlue,
                action: { onSelectModule(.disk) }
            )
            compactStrip(
                title: "Power",
                subtitle: String(
                    format: "Use %.1fW · Chg %@%@",
                    s.power.currentUseWatts,
                    PulseTheme.formatShortChargeWatts(s.power.currentChargeWatts),
                    s.electricityCost.isEnabled ? " · \(PulseTheme.formatMoney(s.electricityCost.todayCost, symbol: s.electricityCost.currencySymbol))" : ""
                ),
                value: s.power.hasBattery ? "\(s.power.batteryPercent)%" : "AC",
                percent: Double(s.power.batteryPercent),
                color: PulseTheme.accentGreen,
                action: { onSelectModule(.power) }
            )
            compactStrip(
                title: "AI",
                subtitle: aiCompactSubtitle(snapshot: s, settings: coordinator.settings),
                value: s.aiUsage.isEnabled ? (s.aiUsage.remainingBudgetPercent.map { "\(Int($0.rounded()))%" } ?? "—") : "Off",
                percent: s.aiUsage.isEnabled ? (s.aiUsage.remainingBudgetPercent ?? 0) : 0,
                color: PulseTheme.accentPurple,
                action: { onSelectModule(.ai) }
            )
        }
    }

    private func aiCompactSubtitle(snapshot: SystemSnapshot, settings: AppSettings) -> String {
        guard snapshot.aiUsage.isEnabled else { return "Opt-in disabled in Settings" }
        var parts: [String] = []
        if settings.aiClaudeCodeEnabled { parts.append("Claude \(snapshot.aiUsage.claude.sessionsToday)") }
        if settings.aiAGYCLIEnabled { parts.append("AGY \(snapshot.aiUsage.agy.activeTodayCount)") }
        if settings.aiOllamaEnabled { parts.append("Ollama \(snapshot.aiUsage.ollama.isReachable ? "On" : "Off")") }
        return parts.isEmpty ? "No providers enabled" : parts.joined(separator: " · ")
    }

    private func compactStrip(
        title: String,
        subtitle: String,
        value: String,
        percent: Double,
        color: Color,
        action: @escaping () -> Void
    ) -> some View {
        PulseCard(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(PulseTheme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(value)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.textPrimary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PulseTheme.textMuted)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(PulseTheme.surfaceHighest)
                        Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(100, max(0, percent)) / 100.0))
                    }
                }
                .frame(height: 5)
            }
        }
    }
}
