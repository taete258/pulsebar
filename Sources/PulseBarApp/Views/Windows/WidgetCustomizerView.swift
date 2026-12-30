import SwiftUI
import PulseBarCore

public struct WidgetCustomizerView: View {
    @ObservedObject var coordinator: TelemetryCoordinator

    public init(coordinator: TelemetryCoordinator) {
        self.coordinator = coordinator
    }

    public var body: some View {
        HStack(alignment: .top, spacing: 16) {
            // Left: Popover Grid Layout Customizer
            PulseCard {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Popover Grid Layout")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        Button("Reset Order") {
                            coordinator.settings.widgets = .defaultLayout
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(PulseTheme.accentBlue)
                    }

                    ForEach(Array(coordinator.settings.widgets.enumerated()), id: \.element.id) { idx, item in
                        HStack(spacing: 8) {
                            VStack(spacing: 1) {
                                Button {
                                    moveWidget(from: idx, delta: -1)
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .buttonStyle(.plain)
                                .disabled(idx == 0)

                                Button {
                                    moveWidget(from: idx, delta: 1)
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .bold))
                                }
                                .buttonStyle(.plain)
                                .disabled(idx == coordinator.settings.widgets.count - 1)
                            }
                            .foregroundStyle(PulseTheme.textSecondary)

                            Text(item.kind.displayTitle)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(PulseTheme.textPrimary)

                            Spacer()

                            Button {
                                var list = coordinator.settings.widgets
                                list[idx].columnSpan = (item.columnSpan == 1) ? 2 : 1
                                coordinator.settings.widgets = list
                            } label: {
                                Text(item.columnSpan == 2 ? "2×1 Wide" : "1×1")
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        RoundedRectangle(cornerRadius: 5)
                                            .fill(item.columnSpan == 2 ? PulseTheme.accentBlue.opacity(0.22) : PulseTheme.surfaceHigh)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 5)
                                            .strokeBorder(item.columnSpan == 2 ? PulseTheme.accentBlue.opacity(0.5) : PulseTheme.border, lineWidth: 1)
                                    )
                            }
                            .buttonStyle(.plain)

                            Toggle("", isOn: Binding(
                                get: { coordinator.settings.widgets[idx].isEnabled },
                                set: { val in
                                    var list = coordinator.settings.widgets
                                    list[idx].isEnabled = val
                                    coordinator.settings.widgets = list
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(PulseTheme.accentBlue)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.surfaceLow))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PulseTheme.border, lineWidth: 1))
                    }
                }
            }
            .frame(width: 360)

            // Right: Live Desktop Widget Style Previews
            VStack(alignment: .leading, spacing: 12) {
                Text("Compact & Summary Widget Previews")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(PulseTheme.textPrimary)

                HStack(alignment: .top, spacing: 12) {
                    smallWidgetPreview
                        .frame(width: 170)
                    mediumWidgetPreview
                        .frame(maxWidth: .infinity)
                }
                largeWidgetPreview
            }
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(minWidth: 820, minHeight: 460)
        .background(PulseTheme.surfaceLow)
        .preferredColorScheme(.dark)
    }

    private func moveWidget(from index: Int, delta: Int) {
        let target = index + delta
        var list = coordinator.settings.widgets
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        list.swapAt(index, target)
        coordinator.settings.widgets = list
    }

    private var smallWidgetPreview: some View {
        let s = coordinator.snapshot
        return PulseCard {
            VStack(spacing: 10) {
                HStack {
                    Text("PulseBar")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Text(coordinator.settings.temperatureUnit.format(s.cpu.temperatureC))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(PulseTheme.textSecondary)
                }
                RingGaugeView(percent: s.cpu.totalPercent, strokeColor: PulseTheme.accentBlue, diameter: 58, lineWidth: 5)
                HStack {
                    Text("RAM \(PulseTheme.formatShortBytes(s.memory.usedBytes))")
                    Spacer()
                    Text(s.power.hasBattery ? "\(s.power.batteryPercent)%" : "AC")
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(PulseTheme.textSecondary)
            }
        }
    }

    private var mediumWidgetPreview: some View {
        let s = coordinator.snapshot
        return PulseCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(s.chipName) · Live")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    Text("↓ \(coordinator.settings.throughputUnit.format(bytesPerSec: s.network.downloadBytesPerSec))")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(PulseTheme.accentCyan)
                }
                HStack(spacing: 8) {
                    metricBox("CPU", "\(Int(s.cpu.totalPercent.rounded()))%")
                    metricBox("GPU", "\(Int(s.gpu.utilizationPercent.rounded()))%")
                    metricBox("RAM", PulseTheme.formatShortBytes(s.memory.usedBytes))
                }
                HStack {
                    Text(s.network.ssidOrType)
                    Spacer()
                    Text(String(format: "Use %.1fW · Chg %@", s.power.currentUseWatts, PulseTheme.formatShortChargeWatts(s.power.currentChargeWatts)))
                }
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(PulseTheme.textSecondary)
            }
        }
    }

    private var largeWidgetPreview: some View {
        let s = coordinator.snapshot
        return PulseCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("System Snapshot · \(s.machineModel)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Text(s.power.fanLeftRPM > 0 ? "Fan \(s.power.fanLeftRPM) RPM" : "Silent")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(PulseTheme.accentGreen)
                }
                barLine("CPU", valueText: "\(Int(s.cpu.totalPercent.rounded()))%", pct: s.cpu.totalPercent, color: PulseTheme.accentBlue)
                barLine("GPU", valueText: "\(Int(s.gpu.utilizationPercent.rounded()))%", pct: s.gpu.utilizationPercent, color: PulseTheme.accentCyan)
                barLine("Memory", valueText: "\(PulseTheme.formatGB(s.memory.usedBytes)) / \(PulseTheme.formatGB(s.memory.totalBytes, decimals: 0))", pct: s.memory.usedPercent, color: PulseTheme.accentPurple)
                barLine("Disk SSD", valueText: "\(PulseTheme.formatGB(s.disk.usedBytes, decimals: 0)) / \(PulseTheme.formatGB(s.disk.totalBytes, decimals: 0))", pct: s.disk.usedPercent, color: PulseTheme.accentGreen)
            }
        }
    }

    private func metricBox(_ label: String, _ val: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(PulseTheme.textSecondary)
            Text(val)
                .font(.system(size: 15, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textPrimary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
    }

    private func barLine(_ label: String, valueText: String, pct: Double, color: Color) -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                Spacer()
                Text(valueText)
            }
            .font(.system(size: 11, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(PulseTheme.textSecondary)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(PulseTheme.surfaceHighest)
                    Capsule().fill(color).frame(width: geo.size.width * CGFloat(min(100, max(0, pct)) / 100.0))
                }
            }
            .frame(height: 6)
        }
    }
}
