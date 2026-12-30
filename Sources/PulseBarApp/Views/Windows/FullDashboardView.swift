import SwiftUI
import AppKit
import PulseBarCore

public struct FullDashboardView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    @LocalState private var sortByMemory: Bool = false
    @LocalState private var rangeSamples: Int = 60

    public init(coordinator: TelemetryCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        let s = coordinator.snapshot
        let tempUnit = coordinator.settings.temperatureUnit
        let speedUnit = coordinator.settings.throughputUnit

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                headerBar(s)

                HStack(alignment: .top, spacing: 12) {
                    cpuMainCard(s, tempUnit: tempUnit)
                        .frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        memoryCard(s)
                        gpuCard(s, tempUnit: tempUnit)
                    }
                    .frame(width: 380)
                }

                HStack(alignment: .top, spacing: 12) {
                    networkCard(s, speedUnit: speedUnit)
                    storageCard(s, speedUnit: speedUnit)
                    powerCard(s)
                }

                processesTableCard(s)
            }
            .padding(16)
        }
        .frame(minWidth: 980, minHeight: 660)
        .background(PulseTheme.surfaceLow)
        .preferredColorScheme(.dark)
    }

    private func headerBar(_ s: SystemSnapshot) -> some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(PulseTheme.accentBlue)
                Text("PulseBar Dashboard")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(PulseTheme.textPrimary)
                Text("· \(s.chipName) (\(s.machineModel))")
                    .font(.system(size: 12.5))
                    .foregroundStyle(PulseTheme.textSecondary)
            }
            Spacer()
            HStack(spacing: 4) {
                ForEach([(60, "1m"), (90, "90s"), (120, "2m")], id: \.0) { samples, title in
                    let active = (rangeSamples == samples)
                    Button {
                        rangeSamples = samples
                    } label: {
                        Text(title)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 5).fill(active ? PulseTheme.surfaceHighest : .clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(2)
            .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surface))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(PulseTheme.border, lineWidth: 1))

            StatusPill(s.power.thermalStateLabel, color: PulseTheme.accentGreen)
        }
    }

    private func cpuMainCard(_ s: SystemSnapshot, tempUnit: TemperatureUnitPreference) -> some View {
        let levelSummary = s.cpu.coreLevels.map { "\($0.count) \($0.name)" }.joined(separator: " + ")

        return PulseCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CPU Utilization")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text(s.cpu.coreLevels.count > 1 ? "\(s.cpu.perCoreLoads.count)-Core (\(levelSummary))" : "\(s.cpu.perCoreLoads.count)-Core")
                            .font(.system(size: 11.5))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(String(format: "%.0f%%", s.cpu.totalPercent))
                            .font(.system(size: 30, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text(String(format: "%@ · %.1fW", tempUnit.format(s.cpu.temperatureC), s.power.currentUseWatts))
                            .font(.system(size: 12, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                }

                SparklineCanvas(
                    values: Array(s.cpuHistory.suffix(rangeSamples)),
                    fixedMax: 100,
                    primaryColor: PulseTheme.accentBlue
                )
                .frame(height: 90)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.surfaceLow))

                if !s.cpu.perCoreLoads.isEmpty {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(Array(s.cpu.coreLevels.enumerated()), id: \.offset) { index, level in
                            verticalCoreGroup(
                                title: "\(level.name) Cores",
                                cores: s.cpu.perCoreLoads.filter { $0.level == index },
                                color: PulseTheme.coreLevelColor(level.name)
                            )
                        }
                    }
                }
            }
        }
    }

    private func verticalCoreGroup(title: String, cores: [CoreLoadSample], color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(PulseTheme.textSecondary)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(cores) { core in
                    VStack(spacing: 3) {
                        GeometryReader { geo in
                            VStack {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 2.5)
                                    .fill(color)
                                    .frame(height: max(2, geo.size.height * CGFloat(core.usagePercent / 100.0)))
                            }
                        }
                        .frame(height: 44)
                        .padding(2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(PulseTheme.surfaceLow))

                        Text(core.label)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func memoryCard(_ s: SystemSnapshot) -> some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Memory Pressure")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    StatusPill(s.memory.pressureLevel.rawValue, color: PulseTheme.accentGreen, showDot: false)
                    Spacer()
                    Text("\(PulseTheme.formatGB(s.memory.usedBytes)) / \(PulseTheme.formatGB(s.memory.totalBytes, decimals: 0))")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.textPrimary)
                }
                HStack(spacing: 6) {
                    miniTile("Active", PulseTheme.formatGB(s.memory.activeBytes))
                    miniTile("Wired", PulseTheme.formatGB(s.memory.wiredBytes))
                    miniTile("Comp", PulseTheme.formatGB(s.memory.compressedBytes))
                    miniTile("Swap", PulseTheme.formatGB(s.memory.swapUsedBytes))
                }
            }
        }
    }

    private func gpuCard(_ s: SystemSnapshot, tempUnit: TemperatureUnitPreference) -> some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(s.gpu.coreCount > 0 ? "GPU Utilization (\(s.gpu.coreCount)-Core)" : "GPU Utilization")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Text(String(format: "%.0f%% · %@", s.gpu.utilizationPercent, tempUnit.format(s.gpu.temperatureC)))
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.accentCyan)
                }
                SparklineCanvas(
                    values: Array(s.gpuHistory.suffix(rangeSamples)),
                    fixedMax: 100,
                    primaryColor: PulseTheme.accentCyan
                )
                .frame(height: 58)
            }
        }
    }

    private func networkCard(_ s: SystemSnapshot, speedUnit: ThroughputUnitPreference) -> some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Network Throughput")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Text("\(s.network.interfaceName) · \(s.network.localIPv4)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(PulseTheme.textSecondary)
                }
                HStack {
                    Text("↓ \(speedUnit.format(bytesPerSec: s.network.downloadBytesPerSec))")
                        .foregroundStyle(PulseTheme.accentCyan)
                    Spacer()
                    Text("↑ \(speedUnit.format(bytesPerSec: s.network.uploadBytesPerSec))")
                        .foregroundStyle(PulseTheme.accentGreen)
                }
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()

                SparklineCanvas(
                    values: Array(s.netDownHistory.suffix(rangeSamples)),
                    secondaryValues: Array(s.netUpHistory.suffix(rangeSamples)),
                    fixedMax: nil,
                    primaryColor: PulseTheme.accentCyan,
                    secondaryColor: PulseTheme.accentGreen
                )
                .frame(height: 44)
            }
        }
    }

    private func storageCard(_ s: SystemSnapshot, speedUnit: ThroughputUnitPreference) -> some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Storage (\(s.disk.volumeName))")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    StatusPill("APFS", color: PulseTheme.accentGreen, showDot: false)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(PulseTheme.surfaceHighest)
                        Capsule().fill(PulseTheme.accentBlue).frame(width: geo.size.width * CGFloat(s.disk.usedPercent / 100.0))
                    }
                }
                .frame(height: 8)
                HStack {
                    Text("\(PulseTheme.formatGB(s.disk.usedBytes, decimals: 0)) used · \(PulseTheme.formatGB(s.disk.availableBytes, decimals: 0)) free")
                    Spacer()
                    Text("R \(speedUnit.format(bytesPerSec: s.disk.readBytesPerSec))")
                }
                .font(.system(size: 11.5, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textSecondary)
            }
        }
    }

    private func powerCard(_ s: SystemSnapshot) -> some View {
        let p = s.power
        let cost = s.electricityCost
        return PulseCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Power & Thermal")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Text(p.hasBattery ? "\(p.batteryPercent)% \(p.isExternalPowerConnected ? "AC" : "Bat")" : "AC")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(PulseTheme.accentGreen)
                }
                HStack {
                    Text(String(format: "Current Use: %.1f W", p.currentUseWatts))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Text("Current Charge: \(PulseTheme.formatChargeWatts(p.currentChargeWatts))")
                        .foregroundStyle(p.currentChargeWatts >= 0 ? PulseTheme.accentGreen : PulseTheme.accentAmber)
                }
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()

                HStack {
                    if cost.isEnabled {
                        Text(String(format: "Est. Cost Today: %@ (%.3f kWh)", PulseTheme.formatMoney(cost.todayCost, symbol: cost.currencySymbol), cost.todayKWh))
                    } else {
                        Text(p.hasBattery ? "Battery Health \(p.batteryHealthPercent)% · Cycle \(p.cycleCount)" : "Thermal \(p.thermalStateLabel)")
                    }
                    Spacer()
                    Text(p.fanLeftRPM > 0 ? "\(p.fanLeftRPM) RPM" : "Fan Idle")
                }
                .font(.system(size: 11.5))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textSecondary)
            }
        }
    }

    private func processesTableCard(_ s: SystemSnapshot) -> some View {
        let list = sortByMemory ? s.topMemoryProcesses : s.topCPUProcesses

        return PulseCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Top Processes")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    HStack(spacing: 4) {
                        sortButton("Sort: CPU", active: !sortByMemory) { sortByMemory = false }
                        sortButton("Sort: Memory", active: sortByMemory) { sortByMemory = true }
                    }
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
                }

                VStack(spacing: 0) {
                    HStack {
                        Text("Process").frame(maxWidth: .infinity, alignment: .leading)
                        Text("PID").frame(width: 72, alignment: .trailing)
                        Text("CPU %").frame(width: 84, alignment: .trailing)
                        Text("Memory").frame(width: 96, alignment: .trailing)
                        Text("Impact").frame(width: 80, alignment: .trailing)
                    }
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PulseTheme.textSecondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(PulseTheme.surfaceLow)

                    ForEach(list) { proc in
                        Divider().overlay(PulseTheme.border)
                        HStack {
                            HStack(spacing: 8) {
                                Image(nsImage: AppIconCache.shared.icon(for: proc))
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 20, height: 20)
                                    .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                                Text(proc.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Text("\(proc.pid)")
                                .frame(width: 72, alignment: .trailing)
                                .foregroundStyle(PulseTheme.textSecondary)

                            Text(String(format: "%.1f%%", proc.cpuPercent))
                                .frame(width: 84, alignment: .trailing)
                                .foregroundStyle(PulseTheme.textPrimary)

                            Text(PulseTheme.formatGB(proc.memoryBytes))
                                .frame(width: 96, alignment: .trailing)
                                .foregroundStyle(PulseTheme.textPrimary)

                            Text(proc.impactLabel)
                                .frame(width: 80, alignment: .trailing)
                                .foregroundStyle(proc.impactLabel == "High" ? PulseTheme.accentAmber : PulseTheme.accentGreen)
                        }
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PulseTheme.border, lineWidth: 1))
            }
        }
    }

    private func miniTile(_ label: String, _ val: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(PulseTheme.textSecondary)
            Text(val)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textPrimary)
        }
        .padding(7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(PulseTheme.border, lineWidth: 1))
    }

    private func sortButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(RoundedRectangle(cornerRadius: 4.5).fill(active ? PulseTheme.surfaceHighest : .clear))
        }
        .buttonStyle(.plain)
    }
}
