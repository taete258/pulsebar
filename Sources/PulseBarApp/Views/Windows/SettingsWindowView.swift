import SwiftUI
import UniformTypeIdentifiers
import PulseBarCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "General"
    case menuBar = "Menu bar"
    case popover = "Popover"
    case refresh = "Refresh rate"
    case electricity = "Electricity"
    case ai = "AI usage"

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .popover: return "rectangle.grid.2x2"
        case .refresh: return "timer"
        case .electricity: return "bolt"
        case .ai: return "asterisk"
        }
    }

    var color: Color {
        switch self {
        case .general: return PulseTheme.textMuted
        case .menuBar: return PulseTheme.accentBlue
        case .popover: return PulseTheme.accentPurple
        case .refresh: return PulseTheme.accentCyan
        case .electricity: return PulseTheme.accentAmber
        case .ai: return PulseTheme.accentClay
        }
    }
}

struct SettingsWindowView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    var onOpenPermissions: () -> Void
    @LocalState private var tab: SettingsTab
    @LocalState private var rateInputText = ""
    @LocalState private var launchAtLogin = false
    @LocalState private var launchAtLoginStatus = ""
    @LocalState private var isConfirmingReset = false
    @LocalState private var draggedMenuBarItem: MenuBarItemKind?
    @LocalState private var draggedWidget: WidgetKind?

    init(coordinator: TelemetryCoordinator, tab: SettingsTab = .general, onOpenPermissions: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onOpenPermissions = onOpenPermissions
        _tab = LocalState(wrappedValue: tab)
    }

    private var settings: Binding<AppSettings> { $coordinator.settings }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(alignment: .leading, spacing: 0) {
                Text(tab.rawValue)
                    .font(.system(size: 20, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 24)
                    .padding(.top, 20)
                switch tab {
                case .general: generalTab
                case .menuBar: menuBarTab
                case .popover: popoverTab
                case .refresh: refreshTab
                case .electricity: electricityTab
                case .ai: aiTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .tint(PulseTheme.accentBlue)
        .frame(minWidth: 860, minHeight: 560)
        .background(PulseTheme.surfaceLow)
        .onAppear {
            rateInputText = String(format: "%.2f", coordinator.settings.electricityRatePerKWh)
            refreshLaunchAtLogin()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLaunchAtLogin()
        }
    }

    private var sidebar: some View {
        VStack(spacing: 2) {
            ForEach(SettingsTab.allCases) { item in
                Button { tab = item } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.symbol).foregroundStyle(item.color).frame(width: 18)
                        Text(item.rawValue).fontWeight(tab == item ? .semibold : .regular)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13))
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(RoundedRectangle(cornerRadius: 8).fill(tab == item ? PulseTheme.surface : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 20)
        .frame(width: 188)
        .background(PulseTheme.surfaceLowest)
    }

    // MARK: - General

    private var generalTab: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        let result = LaunchAtLoginService.setEnabled(newValue)
                        launchAtLogin = result.enabled
                        launchAtLoginStatus = result.message
                    }
                )) {
                    Text("Open PulseBar at login")
                    // Says why it is off when macOS needs approval or refused
                    if !launchAtLogin && !launchAtLoginStatus.isEmpty {
                        Text(launchAtLoginStatus)
                    }
                }
                if !launchAtLogin && launchAtLoginStatus.contains("Login Items") {
                    Button("Open Login Items…") { LaunchAtLoginService.openLoginItemsSettings() }
                }
            }
            Section {
                segments("Appearance", selection: settings.appearance, [(nil, "System"), (.light, "Light"), (.dark, "Dark")])
            }
            Section("Units") {
                segments("Temperature", selection: settings.temperatureUnit, TemperatureUnitPreference.allCases.map { ($0, $0.rawValue) })
                segments("Network and disk speed", selection: settings.throughputUnit, ThroughputUnitPreference.allCases.map { ($0, $0.rawValue) })
            }
            Section("Permissions") {
                LabeledContent {
                    Button("Manage", action: onOpenPermissions)
                } label: {
                    Text("Location")
                    Text("Optional. macOS needs it to show Wi-Fi names")
                }
            }
            Section("About") {
                LabeledContent(
                    "PulseBar \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")",
                    value: "\(coordinator.snapshot.chipName), \(coordinator.snapshot.osVersionString)"
                )
            }
        }
    }

    private func refreshLaunchAtLogin() {
        let status = LaunchAtLoginService.status()
        launchAtLogin = status.enabled
        launchAtLoginStatus = status.label
    }

    // MARK: - Menu bar

    private enum LeadingItem { case none, icon, graph }

    private var leadingItem: Binding<LeadingItem> {
        Binding(
            get: {
                let s = coordinator.settings
                return s.menuBarShowSparkline ? .graph : (s.menuBarShowIcon ? .icon : .none)
            },
            set: {
                var s = coordinator.settings
                s.menuBarShowSparkline = $0 == .graph
                s.menuBarShowIcon = $0 == .icon
                coordinator.settings = s
            }
        )
    }

    private var menuBarTab: some View {
        let theme = coordinator.settings.menuBarVisualTheme
        return VStack(spacing: 0) {
            menuBarPreview
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(RoundedRectangle(cornerRadius: 10).fill(PulseTheme.surface))
                .padding(.horizontal, 20)
                .padding(.top, 14)
            HStack(alignment: .top, spacing: 0) {
                Form {
                    Section("Show, drag to reorder") {
                        ForEach(coordinator.settings.orderedMenuBarItems) { kind in
                            Toggle(isOn: menuBarItemBinding(kind)) {
                                dragLabel(kind.label)
                            }
                            .reorderable(kind, dragged: $draggedMenuBarItem) { moveMenuBarItem($0, to: $1) } step: { stepMenuBarItem(kind, by: $0) }
                        }
                    }
                }
                .frame(width: 290)
                Form {
                    Section("Look") {
                        segments("Style", selection: settings.menuBarVisualTheme, [(.coloredIcons, "Icons"), (.pillChips, "Pills"), (.classic, "Classic")])
                        segments("In front", selection: leadingItem, [(.none, "None"), (.icon, "Icon"), (.graph, "Graph")])
                        slider("Text size", value: settings.menuBarFontSize, in: 8.5...16, step: 0.5)
                        slider("Spacing", value: settings.menuBarItemSpacing, in: 1...14, step: 1)
                        if theme != .pillChips {
                            segments("Separator", selection: settings.menuBarSeparator, MenuBarSeparator.allCases.map { ($0, $0.rawValue) })
                        }
                        if theme == .classic {
                            toggle("Short labels", "C for CPU, R for memory", settings.menuBarShowLabels)
                        }
                        toggle("Keep widths steady", "Items don’t shift as digits change", settings.menuBarFixedSlotWidth)
                        toggle("Separate click areas", "Wi-Fi, language, battery and date", settings.splitMenuBarControls)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var menuBarPreview: some View {
        if coordinator.settings.menuBarVisualTheme != .classic,
           let image = MenuBarRenderer.renderImage(
               snapshot: coordinator.snapshot, settings: coordinator.settings,
               inputLanguage: MenuBarRenderer.currentInputSourceLanguage(), now: Date()
           ) {
            Image(nsImage: image)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                // The rendered items are drawn for a dark menu bar
                .background(RoundedRectangle(cornerRadius: 6).fill(Color(red: 0.23, green: 0.30, blue: 0.40)))
                .accessibilityLabel("Menu bar preview")
        } else {
            Text("Classic style shows plain text in your menu bar").font(.system(size: 12)).foregroundStyle(PulseTheme.textMuted)
        }
    }

    private func menuBarItemBinding(_ kind: MenuBarItemKind) -> Binding<Bool> {
        switch kind {
        case .cpu: return settings.menuBarShowCPU
        case .gpu: return settings.menuBarShowGPU
        case .temp: return settings.menuBarShowTemp
        case .ram: return settings.menuBarShowRAM
        case .net: return settings.menuBarShowNet
        case .wifi: return settings.menuBarShowWiFi
        case .power: return settings.menuBarShowPower
        case .battery: return settings.menuBarShowBattery
        case .language: return settings.menuBarShowLanguage
        case .dateTime: return settings.menuBarShowDateTime
        }
    }

    private func moveMenuBarItem(_ source: MenuBarItemKind, to target: MenuBarItemKind) {
        var order = coordinator.settings.orderedMenuBarItems
        guard let from = order.firstIndex(of: source), let to = order.firstIndex(of: target) else { return }
        order.insert(order.remove(at: from), at: to)
        coordinator.settings.menuBarItemOrder = order
    }

    private func stepMenuBarItem(_ kind: MenuBarItemKind, by step: Int) {
        let order = coordinator.settings.orderedMenuBarItems
        guard let target = order.firstIndex(of: kind).map({ $0 + step }), order.indices.contains(target) else { return }
        moveMenuBarItem(kind, to: order[target])
    }

    // MARK: - Popover

    private var popoverTab: some View {
        let isGrid = coordinator.settings.popoverViewMode == .bentoGrid
        return HStack(alignment: .top, spacing: 0) {
            Form {
                Section {
                    segments("Layout", selection: settings.popoverViewMode, [(.bentoGrid, "Grid"), (.compactList, "List")])
                }
                Section {
                    ForEach(coordinator.settings.widgets) { item in
                        HStack(spacing: 10) {
                            dragLabel(item.kind.displayTitle)
                            Spacer(minLength: 4)
                            Button(item.columnSpan == 2 ? "Full width" : "Half width") {
                                updateWidget(item.kind) { $0.columnSpan = $0.columnSpan == 2 ? 1 : 2 }
                            }
                            .help("Switch between half and full width")
                            Toggle(item.kind.displayTitle, isOn: Binding(
                                get: { item.isEnabled },
                                set: { isOn in updateWidget(item.kind) { $0.isEnabled = isOn } }
                            ))
                            .labelsHidden()
                        }
                        .reorderable(item.kind, dragged: $draggedWidget) { moveWidget($0, to: $1) } step: { stepWidget(item.kind, by: $0) }
                    }
                    Button("Reset sections") { coordinator.settings.widgets = .defaultLayout }
                } header: {
                    Text("Sections, drag to reorder")
                } footer: {
                    if !isGrid { Text("The list always shows every section in the same order.") }
                }
                .disabled(!isGrid)
            }
            if isGrid {
                popoverPreview.frame(width: 230).padding(.top, 22).padding(.trailing, 20)
            }
        }
    }

    private var popoverPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Preview").font(.system(size: 13, weight: .semibold))
            VStack(spacing: 6) {
                ForEach(coordinator.settings.widgets.packedRows, id: \.first?.id) { row in
                    HStack(spacing: 6) {
                        ForEach(row) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.kind.displayTitle).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                                Capsule().fill(Self.color(for: item.kind)).frame(height: 5)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 7).fill(PulseTheme.surface))
                        }
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(PulseTheme.surfaceLowest))
        }
        .accessibilityHidden(true)
    }

    private static func color(for kind: WidgetKind) -> Color {
        switch kind {
        case .cpu, .processes: return PulseTheme.accentBlue
        case .gpu: return PulseTheme.accentCyan
        case .memory: return PulseTheme.accentPurple
        case .network, .power: return PulseTheme.accentGreen
        case .disk: return PulseTheme.textMuted
        case .ai: return PulseTheme.accentClay
        }
    }

    private func updateWidget(_ kind: WidgetKind, _ change: (inout WidgetLayoutItem) -> Void) {
        var list = coordinator.settings.widgets
        guard let index = list.firstIndex(where: { $0.kind == kind }) else { return }
        change(&list[index])
        coordinator.settings.widgets = list
    }

    private func moveWidget(_ source: WidgetKind, to target: WidgetKind) {
        var list = coordinator.settings.widgets
        guard let from = list.firstIndex(where: { $0.kind == source }), let to = list.firstIndex(where: { $0.kind == target }) else { return }
        list.insert(list.remove(at: from), at: to)
        coordinator.settings.widgets = list
    }

    private func stepWidget(_ kind: WidgetKind, by step: Int) {
        let list = coordinator.settings.widgets
        guard let target = list.firstIndex(where: { $0.kind == kind }).map({ $0 + step }), list.indices.contains(target) else { return }
        moveWidget(kind, to: list[target].kind)
    }

    // MARK: - Refresh rate

    private var refreshTab: some View {
        Form {
            Section {
                segments("While PulseBar is open", selection: settings.activeInterval, [(0.5, "0.5 s"), (1, "1 s"), (2, "2 s"), (5, "5 s")])
                segments("In the background", "Only updates the menu bar", selection: settings.idleInterval, [(2, "2 s"), (3, "3 s"), (5, "5 s"), (10, "10 s"), (0, "Paused")])
                toggle("Slow down on battery", "Half as often on battery or in Low Power Mode", settings.batterySaverEnabled)
            }
            Section("By section") {
                intervalMenu("CPU, GPU and memory", settings.cpuGpuRamCustomInterval, [0.5, 1, 2, 5])
                intervalMenu("Network and disk speed", settings.netDiskIOCustomInterval, [0.5, 1, 2, 5])
                intervalMenu("Temperature and fans", settings.smcThermalCustomInterval, [1, 2, 5, 10])
                intervalMenu("Busiest apps", settings.topProcessesCustomInterval, [1, 2, 3, 5])
                toggle("Check apps only while PulseBar is open", nil, settings.topProcessesOnlyWhenVisible)
                Picker("Battery health and disk space", selection: settings.batteryDiskCapacityInterval) {
                    ForEach([10.0, 30, 60], id: \.self) { Text("\(Int($0)) s").tag($0) }
                }
            }
            Section {
                Button("Reset to defaults") { coordinator.resetIntervalsToDefault() }
            }
        }
    }

    private func intervalMenu(_ title: String, _ selection: Binding<Double?>, _ options: [Double]) -> some View {
        Picker(title, selection: selection) {
            Text("Same as above").tag(Double?.none)
            ForEach(options, id: \.self) { Text("\($0.formatted()) s").tag(Double?.some($0)) }
        }
    }

    // MARK: - Electricity

    private var electricityTab: some View {
        let cost = coordinator.snapshot.electricityCost
        let symbol = coordinator.settings.electricityCurrency.symbol
        return Form {
            Section {
                toggle("Track electricity cost", nil, settings.electricityCostEnabled)
            }
            Group {
                Section {
                    HStack(spacing: 0) {
                        total("Today", PulseTheme.formatMoney(cost.todayCost, symbol: symbol), String(format: "%.3f kWh", cost.todayKWh))
                        total("This month", PulseTheme.formatMoney(cost.monthCost, symbol: symbol), String(format: "%.2f kWh", cost.monthKWh))
                    }
                }
                Section {
                    LabeledContent("Price") {
                        HStack(spacing: 8) {
                            Picker("Currency", selection: settings.electricityCurrency) {
                                ForEach(ElectricityCurrency.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                            .labelsHidden()
                            .fixedSize()
                            TextField("Price per kilowatt-hour", text: $rateInputText)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 74)
                                .onSubmit { commitRateInput() }
                                .onChange(of: rateInputText) { _, newValue in
                                    if let rate = Self.parseRate(newValue) {
                                        coordinator.settings.electricityRatePerKWh = rate
                                    }
                                }
                            Text("per kWh")
                        }
                    }
                    segments("Update cost every", "Also updates when you open PulseBar", selection: settings.electricityUpdateInterval, [(3600, "1 hour"), (86_400, "1 day")])
                    LabeledContent {
                        Button("Reset counter") { isConfirmingReset = true }
                    } label: {
                        Text("Start counting again")
                        Text("Clears today and this month")
                    }
                }
            }
            .disabled(!coordinator.settings.electricityCostEnabled)
        }
        .confirmationDialog("Clear the electricity counted today and this month?", isPresented: $isConfirmingReset) {
            Button("Reset counter", role: .destructive) { coordinator.resetEnergyCounter() }
        } message: {
            Text("This can’t be undone.")
        }
    }

    private func total(_ name: String, _ money: String, _ energy: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).foregroundStyle(PulseTheme.textMuted)
            Text(money).font(.system(size: 24, weight: .semibold)).monospacedDigit()
            Text(energy).font(.system(size: 12)).monospacedDigit().foregroundStyle(PulseTheme.textMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private static func parseRate(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { (0...1000).contains($0) ? $0 : nil }
    }

    private func commitRateInput() {
        let rate = Self.parseRate(rateInputText) ?? coordinator.settings.electricityRatePerKWh
        coordinator.settings.electricityRatePerKWh = rate
        rateInputText = String(format: "%.2f", rate)
    }

    // MARK: - AI usage

    private var aiTab: some View {
        let ai = coordinator.snapshot.aiUsage
        return Form {
            Section {
                toggle("Show AI usage", "PulseBar never reads your passwords or keys", settings.aiTrackingEnabled)
            }
            Group {
                Section("Sources") {
                    source("Claude Code", "Quota from the Claude CLI, tokens from local logs", settings.aiClaudeCodeEnabled,
                           status: ai.claude.isLiveQuota ? "\(Int(min(ai.claude.fiveHourWindow.remainingPercent, ai.claude.weeklyWindow.remainingPercent).rounded()))% left" : (ai.claude.isAvailable ? "Found" : "Not found"))
                    source("AGY CLI", "Reads its local activity files", settings.aiAGYCLIEnabled,
                           status: ai.agy.isAvailable ? "Found" : "Not found")
                    source("Ollama", "Models running on this Mac", settings.aiOllamaEnabled,
                           status: ai.ollama.isReachable ? "Running" : "Not running")
                    LabeledContent("Ollama port") {
                        TextField("Ollama port", value: Binding(
                            get: { coordinator.settings.aiOllamaPort },
                            set: { coordinator.settings.aiOllamaPort = min(65_535, max(1_024, $0)) }
                        ), format: .number.grouping(.never))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 74)
                    }
                }
                Section {
                    segments("Refresh local usage", "Claude quota refreshes at most every 15 minutes", selection: settings.aiRefreshInterval, [(10, "10 s"), (30, "30 s"), (60, "1 min"), (300, "5 min"), (0, "Manual")])
                    Picker("Warn when quota is below", selection: settings.aiAlertThresholdPercent) {
                        ForEach([10, 15, 20, 30], id: \.self) { Text("\($0)%").tag($0) }
                    }
                    LabeledContent {
                        Button("Refresh") { coordinator.refreshAIUsageNow() }
                    } label: {
                        Text("Check now")
                        Text("Claude and AGY contact their own services")
                    }
                }
            }
            .disabled(!coordinator.settings.aiTrackingEnabled)
        }
    }

    private func source(_ name: String, _ note: String, _ isOn: Binding<Bool>, status: String) -> some View {
        Toggle(isOn: isOn) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                    Text(note).font(.system(size: 11)).foregroundStyle(PulseTheme.textMuted)
                }
                Spacer()
                if isOn.wrappedValue && coordinator.settings.aiTrackingEnabled {
                    Text(status).font(.system(size: 12)).foregroundStyle(PulseTheme.textMuted)
                }
            }
        }
    }

    // MARK: - Rows

    private func toggle(_ title: String, _ note: String?, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
            if let note { Text(note) }
        }
    }

    private func segments<Value: Hashable>(_ title: String, _ note: String? = nil, selection: Binding<Value>, _ options: [(Value, String)]) -> some View {
        Picker(selection: selection) {
            ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
        } label: {
            Text(title)
            if let note { Text(note) }
        }
        .pickerStyle(.segmented)
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        LabeledContent(title) {
            HStack {
                // Rounding here instead of `step:` avoids a tick mark for every value
                Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = ($0 / step).rounded() * step }), in: range) { Text(title) }
                    .labelsHidden()
                Text("\(value.wrappedValue.formatted()) pt").monospacedDigit().frame(width: 48, alignment: .trailing)
            }
        }
    }

    private func dragLabel(_ title: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(PulseTheme.textMuted).accessibilityHidden(true)
            Text(title).lineLimit(1)
        }
    }
}

private extension View {
    /// Drag onto another row to take its place, or use the Move up and Move down actions without a mouse drag.
    func reorderable<Item: Equatable>(_ item: Item, dragged: Binding<Item?>, move: @escaping (Item, Item) -> Void, step: @escaping (Int) -> Void) -> some View {
        contentShape(Rectangle())
            .onDrag {
                dragged.wrappedValue = item
                return NSItemProvider(object: "PulseBar" as NSString)
            }
            .onDrop(of: [UTType.text], delegate: ReorderDropDelegate(target: item, dragged: dragged, move: move))
            .contextMenu {
                Button("Move up") { step(-1) }
                Button("Move down") { step(1) }
            }
            .accessibilityAction(named: "Move up") { step(-1) }
            .accessibilityAction(named: "Move down") { step(1) }
    }
}

private struct ReorderDropDelegate<Item: Equatable>: DropDelegate {
    let target: Item
    @Binding var dragged: Item?
    let move: (Item, Item) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragged, dragged != target else { return }
        withAnimation(.easeInOut(duration: 0.14)) { move(dragged, target) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragged = nil
        return true
    }
}
