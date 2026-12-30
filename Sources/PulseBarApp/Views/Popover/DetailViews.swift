import SwiftUI
import AppKit
import PulseBarCore

public struct DetailContainerView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    let selectedModule: PopoverModule
    let onBack: () -> Void
    let onSelectModule: (PopoverModule) -> Void
    let onOpenDashboard: () -> Void

    @LocalState private var chartSampleCount: Int = 60

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            drillDownHeader

            switch selectedModule {
            case .cpu:
                cpuDetail
            case .gpu:
                gpuDetail
            case .memory:
                memoryDetail
            case .network:
                networkDetail
            case .disk:
                diskDetail
            case .power:
                powerDetail
            case .ai:
                aiDetail
            }
        }
    }

    private var drillDownHeader: some View {
        VStack(spacing: 7) {
            HStack {
                Button(action: onBack) {
                    Text("← Overview")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PulseTheme.surfaceHigh))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(PulseTheme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)

                Spacer()

                Text(coordinator.snapshot.chipName)
                    .font(.system(size: 11.5))
                    .foregroundStyle(PulseTheme.textSecondary)
                    .lineLimit(1)
            }

            HStack(spacing: 4) {
                ForEach(PopoverModule.allCases) { mod in
                    let isSelected = (mod == selectedModule)
                    Button(action: { onSelectModule(mod) }) {
                        Text(mod.rawValue)
                            .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(isSelected ? PulseTheme.accentBlue.opacity(0.22) : PulseTheme.surface)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(isSelected ? PulseTheme.accentBlue.opacity(0.55) : PulseTheme.border, lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PulseTheme.border).frame(height: 1)
        }
    }

    // MARK: - CPU Detail

    private var cpuDetail: some View {
        let cpu = coordinator.snapshot.cpu
        let pwr = coordinator.snapshot.power
        let tempStr = coordinator.settings.temperatureUnit.format(cpu.temperatureC)
        let pCores = cpu.perCoreLoads.filter(\.isPerformance)
        let eCores = cpu.perCoreLoads.filter { !$0.isPerformance }

        return VStack(spacing: 8) {
            PulseCard {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(format: "%.0f%%", cpu.totalPercent))
                            .font(.system(size: 26, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("Total Load")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(PulseTheme.textSecondary)
                        Spacer()
                        Text(String(format: "%@ · %.1fW", tempStr, pwr.currentUseWatts))
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Divider().overlay(PulseTheme.border)
                    HStack {
                        Text(String(format: "User %.0f%% / Sys %.0f%% / Idle %.0f%%", cpu.userPercent, cpu.systemPercent, cpu.idlePercent))
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                        Spacer()
                        Text(String(format: "Load %.2f · %.2f · %.2f", cpu.loadAvg1, cpu.loadAvg5, cpu.loadAvg15))
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("CPU History")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        rangeSelector
                    }
                    SparklineCanvas(
                        values: Array(coordinator.snapshot.cpuHistory.suffix(chartSampleCount)),
                        fixedMax: 100,
                        primaryColor: PulseTheme.accentBlue
                    )
                    .frame(height: 54)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
                }
            }

            if !cpu.perCoreLoads.isEmpty {
                PulseCard {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Per-Core Utilization")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)

                        if !pCores.isEmpty {
                            Text("Performance Cores (\(pCores.first?.label ?? "P1")–\(pCores.last?.label ?? "Pn"))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PulseTheme.textSecondary)
                            coreGrid(pCores, color: PulseTheme.accentBlue)
                        }
                        if !eCores.isEmpty {
                            Text("Efficiency Cores (\(eCores.first?.label ?? "E1")–\(eCores.last?.label ?? "En"))")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PulseTheme.textSecondary)
                            coreGrid(eCores, color: PulseTheme.accentCyan)
                        }
                    }
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Top CPU Processes")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    ForEach(Array(coordinator.snapshot.topCPUProcesses.prefix(4))) { proc in
                        HStack(spacing: 6) {
                            ProcessIconRow(entry: proc, trailingText: String(format: "%.1f%%", proc.cpuPercent))
                            revealButton(for: proc)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Memory Detail

    private var memoryDetail: some View {
        let mem = coordinator.snapshot.memory
        let pressureColor: Color = mem.pressureLevel == .normal
            ? PulseTheme.accentGreen
            : (mem.pressureLevel == .warning ? PulseTheme.accentAmber : PulseTheme.accentRed)

        return VStack(spacing: 8) {
            PulseCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(PulseTheme.formatGB(mem.usedBytes)) / \(PulseTheme.formatGB(mem.totalBytes, decimals: 0))")
                                .font(.system(size: 20, weight: .bold))
                                .monospacedDigit()
                                .foregroundStyle(PulseTheme.textPrimary)
                            Text("\(Int(mem.usedPercent.rounded()))% Physical Memory Used")
                                .font(.system(size: 11.5))
                                .foregroundStyle(PulseTheme.textSecondary)
                        }
                        Spacer()
                        StatusPill(mem.pressureLevel.rawValue, color: pressureColor)
                    }
                    SparklineCanvas(
                        values: coordinator.snapshot.memoryHistory,
                        fixedMax: 100,
                        primaryColor: pressureColor
                    )
                    .frame(height: 46)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Memory Breakdown")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    breakdownRow("App Memory (Active)", value: PulseTheme.formatGB(mem.activeBytes), dot: PulseTheme.accentBlue)
                    breakdownRow("Wired Memory", value: PulseTheme.formatGB(mem.wiredBytes), dot: PulseTheme.accentAmber)
                    breakdownRow("Compressed", value: PulseTheme.formatGB(mem.compressedBytes), dot: PulseTheme.accentPurple)
                    breakdownRow("Cached Files", value: PulseTheme.formatGB(mem.cachedFilesBytes), dot: PulseTheme.accentGreen)
                    breakdownRow(
                        "Swap Used",
                        value: "\(PulseTheme.formatGB(mem.swapUsedBytes)) / \(PulseTheme.formatGB(mem.swapTotalBytes))",
                        dot: PulseTheme.accentCyan
                    )
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Top Memory Processes")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    ForEach(Array(coordinator.snapshot.topMemoryProcesses.prefix(4))) { proc in
                        HStack(spacing: 6) {
                            ProcessIconRow(entry: proc, trailingText: PulseTheme.formatGB(proc.memoryBytes))
                            revealButton(for: proc)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Network Detail

    private var networkDetail: some View {
        let net = coordinator.snapshot.network
        let unit = coordinator.settings.throughputUnit

        return VStack(spacing: 8) {
            PulseCard {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("↓ \(unit.format(bytesPerSec: net.downloadBytesPerSec))")
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(PulseTheme.accentCyan)
                            Text("Peak \(unit.format(bytesPerSec: net.peakDownloadBytesPerSec)) · \(PulseTheme.formatShortBytes(net.totalDownloadedBytes))")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(PulseTheme.textSecondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("↑ \(unit.format(bytesPerSec: net.uploadBytesPerSec))")
                                .font(.system(size: 14, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(PulseTheme.accentGreen)
                            Text("Peak \(unit.format(bytesPerSec: net.peakUploadBytesPerSec)) · \(PulseTheme.formatShortBytes(net.totalUploadedBytes))")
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
                    .frame(height: 52)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Wi-Fi & Interface")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        if net.txRateMbps > 0 {
                            Text(String(format: "Tx %.0f Mbps", net.txRateMbps))
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(PulseTheme.accentGreen)
                        }
                    }
                    Text("\(net.interfaceName) · \(net.ssidOrType)\(net.channelInfo.isEmpty ? "" : " (\(net.channelInfo))")")
                        .font(.system(size: 11.5))
                        .foregroundStyle(PulseTheme.textPrimary)
                    if net.rssiDBm != 0 {
                        HStack {
                            Text("RSSI \(net.rssiDBm) dBm")
                            Spacer()
                            Text("Noise \(net.noiseDBm) dBm")
                        }
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(PulseTheme.textSecondary)
                    }
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Addressing (100% Local — Zero Outbound Probes)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    HStack {
                        Text("Local IP")
                            .font(.system(size: 11.5))
                            .foregroundStyle(PulseTheme.textSecondary)
                        Spacer()
                        Text(net.localIPv4)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(net.localIPv4, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(PulseTheme.textSecondary)
                        }
                        .buttonStyle(.plain)
                        .help("Copy Local IP")
                    }
                    kvRow("Router", net.routerIPv4)
                    kvRow("DNS Server", net.dnsServer)
                }
            }
        }
    }

    // MARK: - GPU Detail

    private var gpuDetail: some View {
        let gpu = coordinator.snapshot.gpu
        let tempStr = coordinator.settings.temperatureUnit.format(gpu.temperatureC)

        return VStack(spacing: 8) {
            PulseCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(gpu.modelName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(PulseTheme.textPrimary)
                            Text(gpu.coreCount > 0 ? "\(gpu.coreCount)-Core Apple Metal Accelerator" : "Apple Metal GPU")
                                .font(.system(size: 11.5))
                                .foregroundStyle(PulseTheme.textSecondary)
                        }
                        Spacer()
                        Text(String(format: "%.0f%%", gpu.utilizationPercent))
                            .font(.system(size: 24, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.accentCyan)
                    }
                    SparklineCanvas(
                        values: coordinator.snapshot.gpuHistory,
                        fixedMax: 100,
                        primaryColor: PulseTheme.accentCyan
                    )
                    .frame(height: 60)
                    .padding(4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
                    HStack {
                        Text("VRAM / Unified In Use: \(PulseTheme.formatGB(gpu.inUseMemoryBytes))")
                        Spacer()
                        Text("GPU Temp: \(tempStr)")
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(PulseTheme.textSecondary)
                }
            }
        }
    }

    // MARK: - Disk Detail

    private var diskDetail: some View {
        let disk = coordinator.snapshot.disk
        let unit = coordinator.settings.throughputUnit
        let tempStr = coordinator.settings.temperatureUnit.format(disk.ssdTemperatureC)

        return VStack(spacing: 8) {
            PulseCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(disk.volumeName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        StatusPill("APFS Mounted", color: PulseTheme.accentGreen, showDot: false)
                    }
                    Text("\(PulseTheme.formatGB(disk.usedBytes)) used of \(PulseTheme.formatGB(disk.totalBytes, decimals: 0)) (\(PulseTheme.formatGB(disk.availableBytes)) free)")
                        .font(.system(size: 12, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.textPrimary)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(PulseTheme.surfaceHighest)
                            Capsule().fill(PulseTheme.accentBlue).frame(width: geo.size.width * CGFloat(disk.usedPercent / 100.0))
                        }
                    }
                    .frame(height: 8)
                    Divider().overlay(PulseTheme.border)
                    kvRow("Read Throughput", unit.format(bytesPerSec: disk.readBytesPerSec))
                    kvRow("Write Throughput", unit.format(bytesPerSec: disk.writeBytesPerSec))
                    kvRow("SSD Temperature", tempStr)
                }
            }
        }
    }

    // MARK: - Power, Electricity Cost & Sensors Detail

    private var powerDetail: some View {
        let p = coordinator.snapshot.power
        let cost = coordinator.snapshot.electricityCost
        let tempUnit = coordinator.settings.temperatureUnit
        let chargeColor = p.currentChargeWatts >= 0 ? PulseTheme.accentGreen : PulseTheme.accentAmber

        return VStack(spacing: 8) {
            PulseCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Power & Battery")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        if p.hasBattery {
                            Text("\(p.batteryPercent)% · Health \(p.batteryHealthPercent)% · Cycle \(p.cycleCount)")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(PulseTheme.accentGreen)
                        } else {
                            Text("AC Line Power")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(PulseTheme.accentGreen)
                        }
                    }

                    // Side-by-side Current Use & Current Charge tiles
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Current Use")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PulseTheme.textSecondary)
                            Text(String(format: "%.1f W", p.currentUseWatts))
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(PulseTheme.textPrimary)
                            Text("System load")
                                .font(.system(size: 11))
                                .foregroundStyle(PulseTheme.textSecondary)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.surfaceLow))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PulseTheme.border, lineWidth: 1))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Current Charge")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(PulseTheme.textSecondary)
                            Text(PulseTheme.formatChargeWatts(p.currentChargeWatts))
                                .font(.system(size: 18, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(chargeColor)
                            Text(p.adapterWatts > 0 ? "\(p.adapterWatts)W USB-C Adapter" : (p.isExternalPowerConnected ? "AC Connected" : "On Battery"))
                                .font(.system(size: 11))
                                .foregroundStyle(PulseTheme.textSecondary)
                                .lineLimit(1)
                        }
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.surfaceLow))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PulseTheme.border, lineWidth: 1))
                    }

                    if cost.isEnabled {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Electricity Cost · \(PulseTheme.formatMoney(cost.liveCostPerHour, symbol: cost.currencySymbol)) / hr")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                Spacer()
                                Text(cost.updateIntervalSeconds >= 86_400 ? "Updates daily" : "Updates hourly")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(PulseTheme.textSecondary)
                            }
                            HStack {
                                Text(String(format: "Today: %.3f kWh · %@", cost.todayKWh, PulseTheme.formatMoney(cost.todayCost, symbol: cost.currencySymbol)))
                                Spacer()
                                Text(String(format: "Month: %.2f kWh · %@", cost.monthKWh, PulseTheme.formatMoney(cost.monthCost, symbol: cost.currencySymbol)))
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                        }
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.surfaceLow))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PulseTheme.border, lineWidth: 1))
                    }
                }
            }

            PulseCard {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Thermal Sensors & Fans (SMC)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        Text(p.thermalStateLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        sensorTile("CPU Die", tempUnit.format(coordinator.snapshot.cpu.temperatureC))
                        sensorTile("GPU", tempUnit.format(coordinator.snapshot.gpu.temperatureC))
                        sensorTile("SSD", tempUnit.format(coordinator.snapshot.disk.ssdTemperatureC))
                        sensorTile("Battery", tempUnit.format(p.batteryTemperatureC))
                    }
                    HStack {
                        Text("Left Fan: \(p.fanLeftRPM) RPM")
                        Spacer()
                        Text("Right Fan: \(p.fanRightRPM) RPM")
                    }
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textSecondary)
                }
            }
        }
    }

    // MARK: - AI Usage Detail (Local-First: Claude Code CLI, AGY CLI, Ollama Local)

    private var aiDetail: some View {
        let ai = coordinator.snapshot.aiUsage
        let settings = coordinator.settings

        return VStack(spacing: 8) {
            PulseCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("AI Local Stats")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                StatusPill(
                                    ai.isEnabled ? "Read Only" : "Opt-in Off",
                                    color: ai.isEnabled ? PulseTheme.accentPurple : PulseTheme.textMuted,
                                    showDot: ai.isEnabled
                                )
                            }
                            Text(activeProviderSubtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(PulseTheme.textSecondary)
                        }
                        Spacer()
                        if ai.isEnabled && hasAnyAIProviderEnabled {
                            Button {
                                coordinator.refreshAIUsageNow()
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11.5, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                    .frame(width: 26, height: 26)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceHigh))
                                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(PulseTheme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .help("Refresh Local AI Stats")
                        }
                    }

                    if !ai.isEnabled {
                        HStack {
                            Text("Enable local AI tracking to scan read-only files & loopback Ollama.")
                                .font(.system(size: 11.5))
                                .foregroundStyle(PulseTheme.textSecondary)
                            Spacer()
                            Button("Enable") {
                                coordinator.settings.aiTrackingEnabled = true
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                    } else if ai.isLowBudgetAlert {
                        StatusPill(
                            "Budget below \(settings.aiAlertThresholdPercent)% threshold",
                            color: PulseTheme.accentAmber
                        )
                    }
                }
            }

            if ai.isEnabled {
                if !hasAnyAIProviderEnabled {
                    PulseCard {
                        Text("All AI providers are turned off. Enable one in Settings → AI Providers.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                }

                // Claude Code CLI Card (shown only when enabled)
                if settings.aiClaudeCodeEnabled {
                PulseCard {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            AIProviderLogo(.claude, size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Claude Code CLI")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                Text(ai.claude.lastModel != "—" ? "Model: \(ai.claude.lastModel)" : "~/.claude/projects")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(PulseTheme.textMuted)
                            }
                            Spacer()
                            StatusPill(
                                ai.claude.isAvailable ? "\(ai.claude.sessionsToday) sess today" : "Not Found",
                                color: ai.claude.isAvailable ? Color(red: 0.92, green: 0.56, blue: 0.40) : PulseTheme.textMuted,
                                showDot: ai.claude.isAvailable
                            )
                        }

                        if let checked = ai.claude.quotaUpdatedAt {
                            QuotaLimitBarView(
                                title: "5-Hour Limit Remaining",
                                window: ai.claude.fiveHourWindow,
                                tint: Color(red: 0.90, green: 0.50, blue: 0.34)
                            )
                            QuotaLimitBarView(
                                title: "Weekly Limit Remaining (All Models)",
                                window: ai.claude.weeklyWindow,
                                tint: Color(red: 0.85, green: 0.42, blue: 0.28)
                            )
                            kvRow("Plan Quota Checked", checked.formatted(date: .omitted, time: .shortened))
                        } else {
                            kvRow("Plan Quota", "Unavailable")
                        }

                        Divider().overlay(PulseTheme.border)
                        kvRow("Last 7 Days (In + Out)", formatTokenCount(ai.claude.totalTokens7d))
                        kvRow("Today (In / Out / Cache)", "\(formatTokenCount(ai.claude.inputTokensToday)) / \(formatTokenCount(ai.claude.outputTokensToday)) / \(formatTokenCount(ai.claude.cacheReadTokensToday))")
                    }
                }
                }

                // AGY CLI Card (shown only when enabled)
                if settings.aiAGYCLIEnabled {
                PulseCard {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(spacing: 8) {
                            AIProviderLogo(.agy, size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("AGY CLI")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                Text("\(ai.agy.conversationCount) conversations · \(PulseTheme.formatShortBytes(ai.agy.totalStorageBytes))")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(PulseTheme.textMuted)
                            }
                            Spacer()
                            StatusPill(
                                ai.agy.isLiveQuota ? "Live CLI" : (ai.agy.isAvailable ? "Local Est." : "Not Found"),
                                color: ai.agy.isLiveQuota ? PulseTheme.accentGreen : (ai.agy.isAvailable ? PulseTheme.accentBlue : PulseTheme.textMuted),
                                showDot: ai.agy.isAvailable
                            )
                        }

                        if ai.agy.isLiveQuota && !ai.agy.quotaGroups.isEmpty {
                            ForEach(ai.agy.quotaGroups) { group in
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(group.name)
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(PulseTheme.textPrimary)
                                    QuotaLimitBarView(
                                        title: "5-Hour Limit Remaining",
                                        window: group.fiveHour,
                                        tint: group.name.lowercased().contains("gemini") ? PulseTheme.accentBlue : Color(red: 0.90, green: 0.50, blue: 0.34)
                                    )
                                    QuotaLimitBarView(
                                        title: "Weekly Limit Remaining",
                                        window: group.weekly,
                                        tint: group.name.lowercased().contains("gemini") ? PulseTheme.accentPurple : Color(red: 0.85, green: 0.42, blue: 0.28)
                                    )
                                }
                                .padding(7)
                                .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
                            }
                        } else {
                            QuotaLimitBarView(
                                title: "5-Hour Limit (Local Conv)",
                                window: ai.agy.fiveHourWindow,
                                tint: PulseTheme.accentBlue
                            )
                            QuotaLimitBarView(
                                title: "Weekly Limit (7d Conv)",
                                window: ai.agy.weeklyWindow,
                                tint: PulseTheme.accentPurple
                            )
                        }

                        Divider().overlay(PulseTheme.border)
                        kvRow("CLI Logs Today", "\(ai.agy.cliLogsToday)")
                    }
                }
                }

                // Ollama Local Card (shown only when enabled)
                if settings.aiOllamaEnabled {
                PulseCard {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            AIProviderLogo(.ollama, size: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Ollama (Local)")
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                Text(ai.ollama.endpoint)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(PulseTheme.textMuted)
                            }
                            Spacer()
                            StatusPill(
                                ai.ollama.isReachable ? ai.ollama.statusNote : "Offline",
                                color: ai.ollama.isReachable ? PulseTheme.accentGreen : PulseTheme.textMuted,
                                showDot: ai.ollama.isReachable
                            )
                        }
                        if ai.ollama.loadedModels.isEmpty {
                            Text("No models currently loaded in VRAM.")
                                .font(.system(size: 11))
                                .foregroundStyle(PulseTheme.textSecondary)
                        } else {
                            ForEach(ai.ollama.loadedModels.prefix(4)) { model in
                                HStack {
                                    Text(model.name)
                                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(PulseTheme.textPrimary)
                                        .lineLimit(1)
                                    if !model.parameterSize.isEmpty {
                                        Text(model.parameterSize)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(PulseTheme.textMuted)
                                    }
                                    Spacer()
                                    Text("VRAM \(PulseTheme.formatShortBytes(model.vramBytes))")
                                        .font(.system(size: 11, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(PulseTheme.accentGreen)
                                }
                            }
                        }
                    }
                }
                }

                // 7-Day Activity Chart (shown only when Claude or AGY is enabled)
                if (settings.aiClaudeCodeEnabled || settings.aiAGYCLIEnabled) && !ai.daily7d.isEmpty {
                    PulseCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("7-Day Local Activity")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(PulseTheme.textPrimary)
                            let maxVal = max(1, ai.daily7d.map { $0.claudeTokens > 0 ? $0.claudeTokens : $0.agyActivityCount }.max() ?? 1)
                            HStack(alignment: .bottom, spacing: 8) {
                                ForEach(ai.daily7d) { bucket in
                                    let raw = bucket.claudeTokens > 0 ? bucket.claudeTokens : bucket.agyActivityCount
                                    let frac = CGFloat(raw) / CGFloat(maxVal)
                                    let barColor = bucket.claudeTokens > 0 ? PulseTheme.accentBlue : PulseTheme.accentCyan
                                    VStack(spacing: 4) {
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(raw > 0 ? barColor : PulseTheme.surfaceHighest)
                                            .frame(height: max(4, 34 * frac))
                                        Text(bucket.label)
                                            .font(.system(size: 9.5, design: .monospaced))
                                            .foregroundStyle(PulseTheme.textMuted)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                            .frame(height: 50)
                        }
                    }
                }
            }
        }
    }

    private var hasAnyAIProviderEnabled: Bool {
        let s = coordinator.settings
        return s.aiClaudeCodeEnabled || s.aiAGYCLIEnabled || s.aiOllamaEnabled
    }

    private var activeProviderSubtitle: String {
        let s = coordinator.settings
        var names: [String] = []
        if s.aiClaudeCodeEnabled { names.append("Claude Code CLI") }
        if s.aiAGYCLIEnabled { names.append("AGY CLI") }
        if s.aiOllamaEnabled { names.append("Ollama (127.0.0.1)") }
        return names.isEmpty ? "No providers enabled" : names.joined(separator: " · ")
    }

    private func formatTokenCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }

    // MARK: - Helpers

    private var rangeSelector: some View {
        HStack(spacing: 2) {
            ForEach([(30, "30s"), (60, "1m"), (120, "2m")], id: \.0) { count, label in
                let active = (chartSampleCount == count)
                Button {
                    chartSampleCount = count
                } label: {
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 4).fill(active ? PulseTheme.surfaceHighest : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 5).fill(PulseTheme.surfaceLow))
    }

    private func coreGrid(_ cores: [CoreLoadSample], color: Color) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 4) {
            ForEach(cores) { core in
                HStack(spacing: 5) {
                    Text(core.label)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(PulseTheme.textSecondary)
                        .frame(width: 22, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(PulseTheme.surfaceHighest)
                            Capsule().fill(color).frame(width: geo.size.width * CGFloat(core.usagePercent / 100.0))
                        }
                    }
                    .frame(height: 5)
                    Text("\(Int(core.usagePercent.rounded()))%")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.textPrimary)
                        .frame(width: 30, alignment: .trailing)
                }
            }
        }
    }

    private func breakdownRow(_ label: String, value: String, dot: Color) -> some View {
        HStack(spacing: 7) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(PulseTheme.textPrimary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textPrimary)
        }
        .padding(.vertical, 1)
    }

    private func kvRow(_ key: String, _ val: String) -> some View {
        HStack {
            Text(key)
                .font(.system(size: 11.5))
                .foregroundStyle(PulseTheme.textSecondary)
            Spacer()
            Text(val)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textPrimary)
        }
    }

    private func sensorTile(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(PulseTheme.textSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textPrimary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
    }

    private func revealButton(for entry: ProcessEntry) -> some View {
        Button {
            let path = entry.bundlePath ?? entry.executablePath
            guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else { return }
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
        } label: {
            Image(systemName: "magnifyingglass.circle")
                .font(.system(size: 12))
                .foregroundStyle(PulseTheme.textMuted)
        }
        .buttonStyle(.plain)
        .help("Reveal in Finder")
    }
}
