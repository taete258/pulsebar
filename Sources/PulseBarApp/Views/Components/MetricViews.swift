import SwiftUI
import PulseBarCore

/// One line saying whether the Mac is fine, then which Mac it is.
struct HealthHeader: View {
    let snapshot: SystemSnapshot
    var size: CGFloat = 20

    var body: some View {
        let alert = snapshot.healthAlerts.first
        VStack(alignment: .leading, spacing: 2) {
            Text(alert?.rawValue ?? (snapshot.power.thermalStateLabel == "Warm" ? "Running warm" : "Running cool"))
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(alert == nil ? PulseTheme.textPrimary : PulseTheme.accentRed)
            Text("\(snapshot.chipName), \(snapshot.osVersionString), \(PulseTheme.formatUptime(snapshot.uptimeSeconds).lowercased())")
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A bar per core, grouped by core type; every core gets the same width.
struct CoreBarsView: View {
    let cpu: CPUMetrics
    var barHeight: CGFloat = 30
    var gap: CGFloat = 8

    var body: some View {
        let cores = CGFloat(max(1, cpu.perCoreLoads.count))
        GeometryReader { geo in
            let perCore = max(0, geo.size.width - gap * CGFloat(max(0, cpu.coreLevels.count - 1))) / cores
            HStack(alignment: .top, spacing: gap) {
                ForEach(Array(cpu.coreLevels.enumerated()), id: \.offset) { index, level in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 3) {
                            ForEach(cpu.perCoreLoads.filter { $0.level == index }) { core in
                                PulseTheme.surfaceHighest
                                    .overlay(alignment: .bottom) {
                                        PulseTheme.coreLevelColor(level.name).frame(height: barHeight * core.usagePercent / 100)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 3))
                                    .help("\(core.label): \(Int(core.usagePercent.rounded()))%")
                            }
                        }
                        .frame(height: barHeight)
                        Text(level.name)
                            .font(.system(size: 11))
                            .foregroundStyle(PulseTheme.textMuted)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(width: perCore * CGFloat(level.count), alignment: .leading)
                }
            }
        }
        .frame(height: barHeight + 17)
    }
}

struct LevelBar: View {
    let fraction: Double
    let color: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            color.frame(width: geo.size.width * min(1, max(0, fraction)))
        }
        .frame(height: height)
        .background(PulseTheme.surfaceHighest)
        .clipShape(Capsule())
    }
}
