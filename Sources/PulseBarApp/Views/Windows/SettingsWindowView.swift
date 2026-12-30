import SwiftUI
import UniformTypeIdentifiers
import ServiceManagement
import PulseBarCore

public struct SettingsWindowView: View {
    private enum SettingsTab: String, CaseIterable, Identifiable {
        case intervals = "Polling & Intervals"
        case display = "Menu Bar & Layout"
        case electricity = "Electricity & Units"
        case ai = "AI Providers"
        case general = "General & Security"

        var id: String { rawValue }
        var icon: String {
            switch self {
            case .intervals: return "timer"
            case .display: return "menubar.rectangle"
            case .electricity: return "bolt.circle"
            case .ai: return "sparkles"
            case .general: return "lock.shield"
            }
        }
    }

    @ObservedObject var coordinator: TelemetryCoordinator
    var onOpenPermissions: (() -> Void)?
    @LocalState private var selectedTab: SettingsTab = .intervals
    @LocalState private var rateInputText: String = ""
    @LocalState private var launchAtLogin: Bool = false
    @LocalState private var launchAtLoginStatus: String = ""

    public init(coordinator: TelemetryCoordinator, onOpenPermissions: (() -> Void)? = nil) {
        self.coordinator = coordinator
        self.onOpenPermissions = onOpenPermissions
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().overlay(PulseTheme.border)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedTab {
                    case .intervals:
                        adaptiveGlobalIntervalsCard
                        perModuleIntervalsCard
                        electricityCostCard
                    case .display:
                        menuBarAndDisplayCard
                    case .electricity:
                        electricityCostCard
                        unitsCard
                    case .ai:
                        aiProvidersCard
                    case .general:
                        generalAndSecurityCard
                    }
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 820, minHeight: 620)
        .background(PulseTheme.surfaceLow)
        .preferredColorScheme(.dark)
        .onAppear {
            rateInputText = String(format: "%.2f", coordinator.settings.electricityRatePerKWh)
            let st = LaunchAtLoginService.status()
            launchAtLogin = st.enabled
            launchAtLoginStatus = st.label
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            let st = LaunchAtLoginService.status()
            launchAtLogin = st.enabled
            launchAtLoginStatus = st.label
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(PulseTheme.accentBlue.opacity(0.2))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(PulseTheme.accentBlue.opacity(0.45), lineWidth: 1))
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(PulseTheme.accentBlue)
                }
                .frame(width: 30, height: 30)

                VStack(alignment: .leading, spacing: 1) {
                    Text("PulseBar Settings")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Text("v\(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev") · Zero-Dep")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(PulseTheme.textSecondary)
                }
            }
            .padding(.bottom, 6)

            ForEach(SettingsTab.allCases) { tab in
                let active = (selectedTab == tab)
                Button {
                    selectedTab = tab
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(active ? PulseTheme.accentBlue : PulseTheme.textSecondary)
                            .frame(width: 18)
                        Text(tab.rawValue)
                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                            .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 7)
                            .fill(active ? PulseTheme.accentBlue.opacity(0.2) : .clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(active ? PulseTheme.accentBlue.opacity(0.42) : .clear, lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
            }

            Spacer()

            Text(coordinator.snapshot.chipName)
                .font(.system(size: 11))
                .foregroundStyle(PulseTheme.textSecondary)
        }
        .padding(14)
        .frame(width: 215)
        .background(PulseTheme.surfaceLowest)
    }

    // MARK: - Card 1: Adaptive Global Intervals

    private var adaptiveGlobalIntervalsCard: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Adaptive Global Intervals")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    StatusPill("Est. background overhead: < 0.1% CPU", color: PulseTheme.accentGreen)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Active Refresh Interval")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("While Popover or Dashboard is open")
                            .font(.system(size: 11))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    segmentedSecondsPicker(
                        options: [(0.5, "0.5s"), (1.0, "1s"), (2.0, "2s"), (5.0, "5s")],
                        selection: coordinator.settings.activeInterval
                    ) { coordinator.settings.activeInterval = $0 }
                }

                Divider().overlay(PulseTheme.border)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Background / Idle Interval")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("When Popover is closed — updates Menu Bar readout only")
                            .font(.system(size: 11))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    segmentedSecondsPicker(
                        options: [(2.0, "2s"), (3.0, "3s"), (5.0, "5s"), (10.0, "10s"), (0.0, "Paused")],
                        selection: coordinator.settings.idleInterval
                    ) { coordinator.settings.idleInterval = $0 }
                }

                Divider().overlay(PulseTheme.border)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Battery Saver")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("Automatically double intervals on Battery or macOS Low Power Mode")
                            .font(.system(size: 11))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: $coordinator.settings.batterySaverEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(PulseTheme.accentBlue)
                }
            }
        }
    }

    // MARK: - Card 2: Per-Module Interval Overrides

    private var perModuleIntervalsCard: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Per-Module Interval Overrides")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Button("Reset Intervals to Default") {
                        coordinator.resetIntervalsToDefault()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PulseTheme.accentBlue)
                }

                moduleOverrideRow(
                    title: "CPU, GPU & Memory",
                    options: [(nil, "Use Global"), (0.5, "0.5s"), (1.0, "1s"), (2.0, "2s"), (5.0, "5s")],
                    current: coordinator.settings.cpuGpuRamCustomInterval
                ) { coordinator.settings.cpuGpuRamCustomInterval = $0 }

                Divider().overlay(PulseTheme.border)

                moduleOverrideRow(
                    title: "Network & Disk I/O",
                    options: [(nil, "Use Global"), (0.5, "0.5s"), (1.0, "1s"), (2.0, "2s"), (5.0, "5s")],
                    current: coordinator.settings.netDiskIOCustomInterval
                ) { coordinator.settings.netDiskIOCustomInterval = $0 }

                Divider().overlay(PulseTheme.border)

                moduleOverrideRow(
                    title: "Thermal Sensors & Fans (SMC)",
                    options: [(nil, "Use Global"), (1.0, "1s"), (2.0, "2s"), (5.0, "5s"), (10.0, "10s")],
                    current: coordinator.settings.smcThermalCustomInterval
                ) { coordinator.settings.smcThermalCustomInterval = $0 }

                Divider().overlay(PulseTheme.border)

                HStack {
                    Text("Top Processes")
                        .font(.system(size: 12.5))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Toggle("Only when visible", isOn: $coordinator.settings.topProcessesOnlyWhenVisible)
                        .font(.system(size: 11))
                        .foregroundStyle(PulseTheme.accentGreen)
                        .toggleStyle(.checkbox)
                    Spacer()
                    optionalSecondsMenu(
                        options: [(nil, "Use Global"), (1.0, "1s"), (2.0, "2s"), (3.0, "3s"), (5.0, "5s")],
                        current: coordinator.settings.topProcessesCustomInterval
                    ) { coordinator.settings.topProcessesCustomInterval = $0 }
                }

                Divider().overlay(PulseTheme.border)

                HStack {
                    Text("Battery Health & Disk Capacity")
                        .font(.system(size: 12.5))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    segmentedSecondsPicker(
                        options: [(10.0, "10s"), (30.0, "30s"), (60.0, "60s")],
                        selection: coordinator.settings.batteryDiskCapacityInterval
                    ) { coordinator.settings.batteryDiskCapacityInterval = $0 }
                }
            }
        }
    }

    // MARK: - Card 3: Optional Electricity Cost Tracking

    private var electricityCostCard: some View {
        let cost = coordinator.snapshot.electricityCost
        return PulseCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Electricity Cost Tracking")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    StatusPill("Optional", color: PulseTheme.accentCyan, showDot: false)
                    Spacer()
                    Toggle("", isOn: $coordinator.settings.electricityCostEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(PulseTheme.accentBlue)
                }

                Divider().overlay(PulseTheme.border)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Electricity Unit Rate")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("Utility price per kilowatt-hour (0 – 1000)")
                            .font(.system(size: 11))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    Picker("", selection: $coordinator.settings.electricityCurrency) {
                        ForEach(ElectricityCurrency.allCases, id: \.self) { cur in
                            Text(cur.rawValue).tag(cur)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 95)

                    TextField("4.18", text: $rateInputText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                        .multilineTextAlignment(.trailing)
                        .frame(width: 74)
                        .onSubmit { commitRateInput() }
                        .onChange(of: rateInputText) { _, newValue in
                            let normalized = newValue.replacingOccurrences(of: ",", with: ".")
                            if let parsed = Double(normalized), parsed.isFinite, parsed >= 0, parsed <= 1000 {
                                coordinator.settings.electricityRatePerKWh = parsed
                            }
                        }

                    Text("per kWh")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(PulseTheme.textSecondary)
                }

                Divider().overlay(PulseTheme.border)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cost Update Frequency")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("Background refresh rate; also refreshes when you open PulseBar")
                            .font(.system(size: 11))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    segmentedSecondsPicker(
                        options: [(3600.0, "1 hr"), (86_400.0, "1 day")],
                        selection: coordinator.settings.electricityUpdateInterval
                    ) { coordinator.settings.electricityUpdateInterval = $0 }
                }

                Divider().overlay(PulseTheme.border)

                HStack {
                    let sym = coordinator.settings.electricityCurrency.symbol
                    Text(String(
                        format: "Accumulated Today: %.3f kWh (%@) · This Month: %.2f kWh (%@)",
                        cost.todayKWh,
                        PulseTheme.formatMoney(cost.todayCost, symbol: sym),
                        cost.monthKWh,
                        PulseTheme.formatMoney(cost.monthCost, symbol: sym)
                    ))
                    .font(.system(size: 11.5, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textSecondary)

                    Spacer()

                    Button("Reset Counter") {
                        coordinator.resetEnergyCounter()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(PulseTheme.textPrimary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(PulseTheme.surfaceHigh))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(PulseTheme.border, lineWidth: 1))
                }
            }
        }
    }

    // MARK: - Card 4: Menu Bar, Units & Security

    private var menuBarAndDisplayCard: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 11) {
                Text("Menu Bar & Popover Display")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(PulseTheme.textPrimary)

                // Live Menu Bar Preview
                menuBarLivePreview

                Divider().overlay(PulseTheme.border)

                // Visual Theme & Anti-Jitter Controls
                HStack(spacing: 10) {
                    Text("Visual Style")
                        .font(.system(size: 12))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    HStack(spacing: 4) {
                        ForEach(MenuBarVisualTheme.allCases, id: \.self) { theme in
                            let active = (coordinator.settings.menuBarVisualTheme == theme)
                            Button {
                                coordinator.settings.menuBarVisualTheme = theme
                            } label: {
                                Text(theme.rawValue)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 5).fill(active ? PulseTheme.accentBlue.opacity(0.22) : PulseTheme.surfaceLow))
                                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? PulseTheme.accentBlue.opacity(0.5) : PulseTheme.border, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                Toggle("Lock Slot Width (Prevent layout shifting when digits change)", isOn: $coordinator.settings.menuBarFixedSlotWidth)
                    .font(.system(size: 12))
                    .foregroundStyle(PulseTheme.textPrimary)
                    .toggleStyle(.switch)
                    .tint(PulseTheme.accentBlue)

                Toggle("Split Quick Controls (Wi-Fi, Language, Battery, Date clickable separately)", isOn: $coordinator.settings.splitMenuBarControls)
                    .font(.system(size: 12))
                    .foregroundStyle(PulseTheme.textPrimary)
                    .toggleStyle(.switch)
                    .tint(PulseTheme.accentBlue)

                Toggle("Click Date & Time opens macOS Notification Center", isOn: $coordinator.settings.dateClickOpensNotificationCenter)
                    .font(.system(size: 12))
                    .foregroundStyle(PulseTheme.textPrimary)
                    .toggleStyle(.switch)
                    .tint(PulseTheme.accentBlue)

                Divider().overlay(PulseTheme.border)

                // Individual Item Toggles (Single Menu Bar Slot)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Visible Metrics (Single Unified Menu Bar Slot)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(PulseTheme.textSecondary)

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        menuBarToggleChip("Icon", isOn: $coordinator.settings.menuBarShowIcon)
                        menuBarToggleChip("Sparkline", isOn: $coordinator.settings.menuBarShowSparkline)
                        menuBarToggleChip("CPU %", isOn: $coordinator.settings.menuBarShowCPU)
                        menuBarToggleChip("GPU %", isOn: $coordinator.settings.menuBarShowGPU)
                        menuBarToggleChip("Temp", isOn: $coordinator.settings.menuBarShowTemp)
                        menuBarToggleChip("RAM %", isOn: $coordinator.settings.menuBarShowRAM)
                        menuBarToggleChip("Net ↓↑", isOn: $coordinator.settings.menuBarShowNet)
                        menuBarToggleChip("Wi-Fi", isOn: $coordinator.settings.menuBarShowWiFi)
                        menuBarToggleChip("Power W", isOn: $coordinator.settings.menuBarShowPower)
                        menuBarToggleChip("Battery", isOn: $coordinator.settings.menuBarShowBattery)
                        menuBarToggleChip("Language", isOn: $coordinator.settings.menuBarShowLanguage)
                        menuBarToggleChip("Date & Time", isOn: $coordinator.settings.menuBarShowDateTime)
                        menuBarToggleChip("Labels C/R", isOn: $coordinator.settings.menuBarShowLabels)
                    }
                }

                Divider().overlay(PulseTheme.border)

                menuBarOrderSection

                Divider().overlay(PulseTheme.border)

                // Density / Size / Gap Controls
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Text Size / Density")
                            .font(.system(size: 12))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(MenuBarDensity.allCases, id: \.self) { d in
                                let active = (coordinator.settings.menuBarDensity == d && abs(coordinator.settings.menuBarFontSize - d.fontSize) < 0.05)
                                Button {
                                    coordinator.settings.menuBarDensity = d
                                    coordinator.settings.menuBarFontSize = d.fontSize
                                } label: {
                                    Text(d.rawValue)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(RoundedRectangle(cornerRadius: 5).fill(active ? PulseTheme.accentBlue.opacity(0.22) : PulseTheme.surfaceLow))
                                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? PulseTheme.accentBlue.opacity(0.5) : PulseTheme.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Text("Font Size")
                            .font(.system(size: 12))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Slider(value: $coordinator.settings.menuBarFontSize, in: 8.5...16.0, step: 0.5)
                            .tint(PulseTheme.accentBlue)
                        Text(String(format: "%.1f pt", coordinator.settings.menuBarFontSize))
                            .font(.system(size: 11.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .frame(width: 56, alignment: .trailing)
                    }

                    HStack {
                        Text("Separator")
                            .font(.system(size: 12))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        HStack(spacing: 4) {
                            ForEach(MenuBarSeparator.allCases, id: \.self) { sep in
                                let active = (coordinator.settings.menuBarSeparator == sep)
                                Button {
                                    coordinator.settings.menuBarSeparator = sep
                                } label: {
                                    Text(sep.rawValue)
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(RoundedRectangle(cornerRadius: 5).fill(active ? PulseTheme.accentBlue.opacity(0.22) : PulseTheme.surfaceLow))
                                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(active ? PulseTheme.accentBlue.opacity(0.5) : PulseTheme.border, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Text("Gap / Spacing")
                            .font(.system(size: 12))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Slider(value: $coordinator.settings.menuBarItemSpacing, in: 1...14, step: 1)
                            .tint(PulseTheme.accentBlue)
                        Text("\(Int(coordinator.settings.menuBarItemSpacing)) pt")
                            .font(.system(size: 11.5, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textSecondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }

                Divider().overlay(PulseTheme.border)

                HStack {
                    Text("Popover View Mode")
                        .font(.system(size: 12.5))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Spacer()
                    Picker("", selection: $coordinator.settings.popoverViewMode) {
                        ForEach(PopoverViewMode.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 220)
                }

                unitsInlineSection
            }
        }
    }

    private var unitsCard: some View {
        PulseCard {
            unitsInlineSection
        }
    }

    private var unitsInlineSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Temperature Unit")
                    .font(.system(size: 12.5))
                    .foregroundStyle(PulseTheme.textPrimary)
                Spacer()
                Picker("", selection: $coordinator.settings.temperatureUnit) {
                    ForEach(TemperatureUnitPreference.allCases, id: \.self) { u in
                        Text(u.rawValue).tag(u)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 120)
            }
            HStack {
                Text("Network & Disk Speed Unit")
                    .font(.system(size: 12.5))
                    .foregroundStyle(PulseTheme.textPrimary)
                Spacer()
                Picker("", selection: $coordinator.settings.throughputUnit) {
                    ForEach(ThroughputUnitPreference.allCases, id: \.self) { u in
                        Text(u.rawValue).tag(u)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
            }
        }
    }

    private var aiProvidersCard: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Local AI Providers (Optional)")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Text("Off by default · Read-only local files, loopback 127.0.0.1, and your own CLIs")
                            .font(.system(size: 11.5))
                            .foregroundStyle(PulseTheme.textSecondary)
                    }
                    Spacer()
                    Toggle("", isOn: $coordinator.settings.aiTrackingEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(PulseTheme.accentPurple)
                }

                Divider().overlay(PulseTheme.border)

                Group {
                    Toggle("Claude Code CLI (local logs + plan quota every 15 min)", isOn: $coordinator.settings.aiClaudeCodeEnabled)
                        .font(.system(size: 12.5))
                        .foregroundStyle(PulseTheme.textPrimary)
                        .toggleStyle(.switch)

                    Toggle("AGY CLI (~/.gemini/antigravity metadata)", isOn: $coordinator.settings.aiAGYCLIEnabled)
                        .font(.system(size: 12.5))
                        .foregroundStyle(PulseTheme.textPrimary)
                        .toggleStyle(.switch)

                    HStack {
                        Toggle("Ollama Local (http://127.0.0.1:\(coordinator.settings.aiOllamaPort)/api/ps)", isOn: $coordinator.settings.aiOllamaEnabled)
                            .font(.system(size: 12.5))
                            .foregroundStyle(PulseTheme.textPrimary)
                            .toggleStyle(.switch)
                        Spacer()
                    }

                    Divider().overlay(PulseTheme.border)

                    HStack {
                        Text("Refresh Interval")
                            .font(.system(size: 12.5))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        segmentedSecondsPicker(
                            options: [(10, "10s"), (30, "30s"), (60, "1m"), (300, "5m"), (0, "Manual")],
                            selection: coordinator.settings.aiRefreshInterval,
                            onSelect: { coordinator.settings.aiRefreshInterval = $0 }
                        )
                    }

                    HStack {
                        Text("Low Budget Alert Threshold")
                            .font(.system(size: 12.5))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        Picker("", selection: $coordinator.settings.aiAlertThresholdPercent) {
                            Text("10%").tag(10)
                            Text("15%").tag(15)
                            Text("20%").tag(20)
                            Text("30%").tag(30)
                        }
                        .frame(width: 90)
                    }

                    HStack {
                        Button("Refresh Now") {
                            coordinator.refreshAIUsageNow()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        Spacer()
                        Text("CLIs contact their own services · 0 credential reads")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(PulseTheme.accentGreen)
                    }
                }
                .disabled(!coordinator.settings.aiTrackingEnabled)
                .opacity(coordinator.settings.aiTrackingEnabled ? 1.0 : 0.45)
            }
        }
    }

    private var generalAndSecurityCard: some View {
        PulseCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("General & Security Posture")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(PulseTheme.textPrimary)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Launch PulseBar at Login")
                            .font(.system(size: 12.5))
                            .foregroundStyle(PulseTheme.textPrimary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { launchAtLogin },
                            set: { newValue in
                                let res = LaunchAtLoginService.setEnabled(newValue)
                                launchAtLogin = res.enabled
                                launchAtLoginStatus = res.message
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(PulseTheme.accentBlue)
                    }
                    if !launchAtLoginStatus.isEmpty {
                        HStack(spacing: 8) {
                            Text(launchAtLoginStatus)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(launchAtLogin ? PulseTheme.accentGreen : PulseTheme.accentAmber)
                            if launchAtLoginStatus.contains("Login Items") && !launchAtLogin {
                                Button("Open Login Items…") {
                                    LaunchAtLoginService.openLoginItemsSettings()
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(PulseTheme.accentBlue)
                            }
                        }
                    }
                }

                Divider().overlay(PulseTheme.border)

                VStack(alignment: .leading, spacing: 4) {
                    securityBullet("0 External Dependencies — pure macOS Darwin, Mach, IOKit & AppKit/SwiftUI")
                    securityBullet("0 Outbound Connections — Ollama is strictly opt-in & loopback 127.0.0.1 only")
                    securityBullet("0 Shell Subprocesses — no top/ps/ioreg command execution surface")
                    securityBullet("0600 Local Storage — settings & energy ledger protected against symlink/other-user reads")
                    securityBullet("Zero-Retention UI — Popover view hierarchy & 32×32 icon cache purged on close")
                }

                if let onOpenPermissions {
                    Divider().overlay(PulseTheme.border)
                    HStack {
                        Text("Optional macOS Permissions (Calendar, Location, Accessibility)")
                            .font(.system(size: 12))
                            .foregroundStyle(PulseTheme.textSecondary)
                        Spacer()
                        Button("Manage Permissions…") {
                            onOpenPermissions()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private var menuBarLivePreview: some View {
        let s = coordinator.settings
        let snap = coordinator.snapshot

        return HStack {
            Text("Preview")
                .font(.system(size: 11))
                .foregroundStyle(PulseTheme.textMuted)
            Spacer()
            if s.menuBarVisualTheme != .classic,
               let rendered = MenuBarRenderer.renderImage(
                   snapshot: snap,
                   settings: s,
                   inputLanguage: MenuBarRenderer.currentInputSourceLanguage(),
                   now: Date()
               ) {
                Image(nsImage: rendered)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color(red: 0.23, green: 0.30, blue: 0.40)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(PulseTheme.border, lineWidth: 1))
            } else {
                Text("Classic Text Mode")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(PulseTheme.textPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.45)))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(PulseTheme.border, lineWidth: 1))
            }
        }
    }

    private func menuBarToggleChip(_ title: String, isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn.wrappedValue ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11.5))
                    .foregroundStyle(isOn.wrappedValue ? PulseTheme.accentBlue : PulseTheme.textMuted)
                Text(title)
                    .font(.system(size: 11.5, weight: isOn.wrappedValue ? .semibold : .regular))
                    .foregroundStyle(isOn.wrappedValue ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(isOn.wrappedValue ? PulseTheme.accentBlue.opacity(0.16) : PulseTheme.surfaceLow))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(isOn.wrappedValue ? PulseTheme.accentBlue.opacity(0.45) : PulseTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @LocalState private var draggingItem: MenuBarItemKind? = nil

    private var menuBarOrderSection: some View {
        let enabledOrder = coordinator.settings.orderedMenuBarItems.filter { isMenuBarItemEnabled($0) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Item Order (Drag to Reorder · Left → Right)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(PulseTheme.textSecondary)
                Spacer()
                Button("Reset Order") {
                    coordinator.settings.menuBarItemOrder = MenuBarItemKind.allCases
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(PulseTheme.accentBlue)
            }

            if enabledOrder.isEmpty {
                Text("Enable at least one metric above to customize its order.")
                    .font(.system(size: 11))
                    .foregroundStyle(PulseTheme.textMuted)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], spacing: 6) {
                    ForEach(Array(enabledOrder.enumerated()), id: \.element.id) { idx, kind in
                        let isDragging = (draggingItem == kind)
                        HStack(spacing: 6) {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(PulseTheme.textMuted)
                            Text("\(idx + 1). \(kind.label)")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(PulseTheme.textPrimary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isDragging ? PulseTheme.accentBlue.opacity(0.24) : PulseTheme.surfaceLow)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .strokeBorder(isDragging ? PulseTheme.accentBlue : PulseTheme.border, lineWidth: isDragging ? 1.4 : 1)
                        )
                        .opacity(isDragging ? 0.65 : 1.0)
                        .contentShape(Rectangle())
                        .onDrag {
                            draggingItem = kind
                            return NSItemProvider(object: kind.rawValue as NSString)
                        }
                        .onDrop(
                            of: [UTType.text],
                            delegate: MenuBarOrderDropDelegate(
                                targetItem: kind,
                                draggingItem: $draggingItem,
                                onReorder: { source, target in
                                    moveMenuBarItemByDrop(from: source, to: target)
                                }
                            )
                        )
                    }
                }
            }
        }
    }

    private func isMenuBarItemEnabled(_ kind: MenuBarItemKind) -> Bool {
        let s = coordinator.settings
        switch kind {
        case .cpu: return s.menuBarShowCPU
        case .gpu: return s.menuBarShowGPU
        case .temp: return s.menuBarShowTemp
        case .ram: return s.menuBarShowRAM
        case .net: return s.menuBarShowNet
        case .wifi: return s.menuBarShowWiFi
        case .power: return s.menuBarShowPower
        case .battery: return s.menuBarShowBattery
        case .language: return s.menuBarShowLanguage
        case .dateTime: return s.menuBarShowDateTime
        }
    }

    private func moveMenuBarItemByDrop(from source: MenuBarItemKind, to target: MenuBarItemKind) {
        guard source != target else { return }
        var fullOrder = coordinator.settings.orderedMenuBarItems
        guard let fromIdx = fullOrder.firstIndex(of: source),
              let toIdx = fullOrder.firstIndex(of: target) else { return }
        withAnimation(.easeInOut(duration: 0.14)) {
            let moved = fullOrder.remove(at: fromIdx)
            fullOrder.insert(moved, at: toIdx)
            coordinator.settings.menuBarItemOrder = fullOrder
        }
    }

    private func commitRateInput() {
        let normalized = rateInputText.replacingOccurrences(of: ",", with: ".")
        let val = Double(normalized) ?? coordinator.settings.electricityRatePerKWh
        let clamped = SafeArithmetic.clampFinite(val, min: 0, max: 1000, fallback: 4.18)
        coordinator.settings.electricityRatePerKWh = clamped
        rateInputText = String(format: "%.2f", clamped)
    }

    private func securityBullet(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 11))
                .foregroundStyle(PulseTheme.accentGreen)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(PulseTheme.textSecondary)
        }
    }

    private func segmentedSecondsPicker(
        options: [(Double, String)],
        selection: Double,
        onSelect: @escaping (Double) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.0) { value, title in
                let active = abs(selection - value) < 0.01
                Button {
                    onSelect(value)
                } label: {
                    Text(title)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(active ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(
                            RoundedRectangle(cornerRadius: 4.5)
                                .fill(active ? PulseTheme.accentBlue.opacity(0.24) : .clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4.5)
                                .strokeBorder(active ? PulseTheme.accentBlue.opacity(0.45) : .clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.surfaceLow))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(PulseTheme.border, lineWidth: 1))
    }

    private func moduleOverrideRow(
        title: String,
        options: [(Double?, String)],
        current: Double?,
        onChange: @escaping (Double?) -> Void
    ) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 12.5))
                .foregroundStyle(PulseTheme.textPrimary)
            Spacer()
            optionalSecondsMenu(options: options, current: current, onChange: onChange)
        }
    }

    private func optionalSecondsMenu(
        options: [(Double?, String)],
        current: Double?,
        onChange: @escaping (Double?) -> Void
    ) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, pair in
                let isSelected = (pair.0 == nil && current == nil) || (pair.0 != nil && current != nil && abs(pair.0! - current!) < 0.01)
                Button {
                    onChange(pair.0)
                } label: {
                    Text(pair.1)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(isSelected ? PulseTheme.textPrimary : PulseTheme.textSecondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(isSelected ? PulseTheme.accentBlue.opacity(0.22) : PulseTheme.surfaceLow)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 4)
                                .strokeBorder(isSelected ? PulseTheme.accentBlue.opacity(0.45) : PulseTheme.border, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct MenuBarOrderDropDelegate: DropDelegate {
    let targetItem: MenuBarItemKind
    @Binding var draggingItem: MenuBarItemKind?
    let onReorder: (MenuBarItemKind, MenuBarItemKind) -> Void

    func dropEntered(info: DropInfo) {
        guard let source = draggingItem, source != targetItem else { return }
        onReorder(source, targetItem)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingItem = nil
        return true
    }

    func dropExited(info: DropInfo) {
        // Keep draggingItem active until drop finishes or cancels
    }
}
