import SwiftUI
import AppKit
import PulseBarCore

// MARK: - Shared Quick Popover Footer (Settings + Quit)

struct QuickPopoverFooter: View {
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button(action: onOpenSettings) {
                HStack(spacing: 4) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 11, weight: .medium))
                    Text("Settings ⌘,")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(PulseTheme.textPrimary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PulseTheme.surfaceHigh))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(PulseTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            Button(action: onQuit) {
                Image(systemName: "power")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PulseTheme.textSecondary)
                    .frame(width: 24, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PulseTheme.surfaceHigh))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(PulseTheme.border, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .help("Quit PulseBar")
        }
        .padding(.top, 6)
        .overlay(alignment: .top) {
            Rectangle().fill(PulseTheme.border).frame(height: 1)
        }
    }
}

// MARK: - Wi-Fi Control Center Popover

struct WiFiControlPopoverView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    var onOpenSettings: () -> Void = {}
    var onQuit: () -> Void = {}
    @LocalState private var isPowerOn: Bool = WiFiControlService.isPowerOn()
    @LocalState private var currentSSID: String = WiFiControlService.currentSSID() ?? ""
    @LocalState private var networks: [ScannedWiFiNetwork] = []
    @LocalState private var isScanning: Bool = false
    @LocalState private var statusFeedback: String? = nil

    var body: some View {
        let net = coordinator.snapshot.network
        let displaySSID = currentSSID.isEmpty ? (net.localIPv4 != "—" ? "Connected (Hidden SSID)" : "Wi-Fi") : currentSSID
        let quality = MenuBarRenderer.wifiSignalPercent(rssiDBm: net.rssiDBm)

        VStack(alignment: .leading, spacing: 12) {
            // Header row with circular toggle + Copy PW
            HStack(spacing: 10) {
                Button {
                    let target = !isPowerOn
                    if WiFiControlService.setPower(on: target) {
                        isPowerOn = target
                        if target { rescan() } else { networks = [] }
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(isPowerOn ? PulseTheme.accentBlue : PulseTheme.surfaceHigh)
                            .frame(width: 36, height: 36)
                        Image(systemName: isPowerOn ? "wifi" : "wifi.slash")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(isPowerOn ? Color.white : PulseTheme.textSecondary)
                    }
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 2) {
                    Text(isPowerOn ? displaySSID : "Wi-Fi Off")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                        .lineLimit(1)
                    Text(isPowerOn ? "\(net.localIPv4) · \(quality)%" : "Click icon to turn on")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(PulseTheme.textSecondary)
                }

                Spacer(minLength: 4)

                Button {
                    let res = WiFiControlService.copyPasswordFromKeychain(ssid: currentSSID)
                    statusFeedback = res.message
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                        statusFeedback = nil
                    }
                } label: {
                    Text("Copy PW")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(PulseTheme.surfaceHigh))
                        .overlay(Capsule().strokeBorder(PulseTheme.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(!isPowerOn || currentSSID.isEmpty)
                .opacity((isPowerOn && !currentSSID.isEmpty) ? 1.0 : 0.45)
            }

            if let feedback = statusFeedback {
                Text(feedback)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(PulseTheme.accentGreen)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.accentGreen.opacity(0.12)))
            }

            Divider().overlay(PulseTheme.border)

            // Nearby networks
            HStack {
                Text("Nearby Networks")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(PulseTheme.textSecondary)
                Spacer()
                Button {
                    rescan()
                } label: {
                    Image(systemName: isScanning ? "hourglass" : "arrow.clockwise")
                        .font(.system(size: 11))
                        .foregroundStyle(PulseTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            if networks.isEmpty {
                Text(isScanning ? "Scanning…" : (isPowerOn ? "Enable Location permission in Settings to list SSIDs." : "Wi-Fi is turned off."))
                    .font(.system(size: 11.5))
                    .foregroundStyle(PulseTheme.textMuted)
                    .padding(.vertical, 6)
            } else {
                VStack(spacing: 4) {
                    ForEach(networks) { item in
                        Button {
                            let ssid = item.ssid
                            statusFeedback = "Switching to \(ssid)…"
                            DispatchQueue.global(qos: .userInitiated).async {
                                let ok = WiFiControlService.connect(ssid: ssid)
                                DispatchQueue.main.async {
                                    currentSSID = WiFiControlService.currentSSID() ?? (ok ? ssid : currentSSID)
                                    statusFeedback = ok ? "Connected to \(ssid)" : "Failed — open Wi-Fi Settings"
                                    rescan()
                                }
                            }
                        } label: {
                            HStack(spacing: 9) {
                                ZStack {
                                    Circle()
                                        .fill(item.isCurrent ? PulseTheme.accentBlue : PulseTheme.surfaceHigh)
                                        .frame(width: 24, height: 24)
                                    Image(systemName: item.isSecured ? "lock.fill" : "wifi")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(item.isCurrent ? Color.white : PulseTheme.textSecondary)
                                }
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.ssid)
                                        .font(.system(size: 12, weight: item.isCurrent ? .semibold : .regular))
                                        .foregroundStyle(PulseTheme.textPrimary)
                                        .lineLimit(1)
                                    if !item.bandLabel.isEmpty {
                                        Text(item.bandLabel)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(PulseTheme.textMuted)
                                    }
                                }
                                Spacer()
                                Text("\(item.signalPercent)%")
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(item.isCurrent ? PulseTheme.accentGreen : PulseTheme.textSecondary)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(item.isCurrent ? PulseTheme.surfaceHigh : Color.clear))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Divider().overlay(PulseTheme.border)

            Button {
                WiFiControlService.openNetworkSettings()
            } label: {
                HStack {
                    Text("Wi-Fi Settings…")
                        .font(.system(size: 12))
                        .foregroundStyle(PulseTheme.textSecondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5))
                        .foregroundStyle(PulseTheme.textMuted)
                }
            }
            .buttonStyle(.plain)

            QuickPopoverFooter(onOpenSettings: onOpenSettings, onQuit: onQuit)
        }
        .padding(14)
        .frame(width: 316)
        .background(PulseTheme.surfaceLowest)
        .preferredColorScheme(.dark)
        .onAppear {
            isPowerOn = WiFiControlService.isPowerOn()
            currentSSID = WiFiControlService.currentSSID() ?? ""
            if isPowerOn { rescan() }
        }
    }

    private func rescan() {
        isScanning = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = WiFiControlService.scanNearby()
            let ssid = WiFiControlService.currentSSID() ?? ""
            DispatchQueue.main.async {
                networks = found
                if !ssid.isEmpty { currentSSID = ssid }
                isScanning = false
            }
        }
    }
}

// MARK: - Language Control Center Popover

struct LanguageControlPopoverView: View {
    var onSelected: () -> Void
    var onOpenSettings: () -> Void = {}
    var onQuit: () -> Void = {}
    @LocalState private var sources: [InputSourceInfo] = InputLanguageService.availableSources()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Keyboard Input")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(PulseTheme.textSecondary)
                .padding(.horizontal, 4)

            ForEach(sources) { src in
                Button {
                    InputLanguageService.selectSource(id: src.id)
                    sources = InputLanguageService.availableSources()
                    onSelected()
                } label: {
                    HStack(spacing: 10) {
                        Text(src.code)
                            .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(src.isSelected ? Color.white : PulseTheme.textPrimary)
                            .frame(width: 30, height: 26)
                            .background(RoundedRectangle(cornerRadius: 6).fill(src.isSelected ? Color.black.opacity(0.25) : PulseTheme.surfaceHigh))
                        Text(src.localizedName)
                            .font(.system(size: 12.5, weight: src.isSelected ? .semibold : .regular))
                            .foregroundStyle(src.isSelected ? Color.white : PulseTheme.textPrimary)
                            .lineLimit(1)
                        Spacer()
                        if src.isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11.5, weight: .bold))
                                .foregroundStyle(Color.white)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(src.isSelected ? PulseTheme.accentBlue : Color.clear))
                }
                .buttonStyle(.plain)
            }

            QuickPopoverFooter(onOpenSettings: onOpenSettings, onQuit: onQuit)
        }
        .padding(12)
        .frame(width: 248)
        .background(PulseTheme.surfaceLowest)
        .preferredColorScheme(.dark)
        .onAppear {
            sources = InputLanguageService.availableSources()
        }
    }
}

// MARK: - Battery Control Center Popover

struct BatteryControlPopoverView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    var onPowerModeUpdated: ((BatteryPowerMode) -> Void)? = nil
    var onOpenSettings: () -> Void = {}
    var onQuit: () -> Void = {}
    @LocalState private var systemModeStatus: String? = nil
    @LocalState private var isApplying: Bool = false
    @LocalState private var statusLoaded: Bool = false
    @LocalState private var touchIDRuleReady: Bool = false
    @LocalState private var touchIDSupported: Bool = false
    @LocalState private var macOSCurrentMode: BatteryPowerMode? = nil

    var body: some View {
        let pwr = coordinator.snapshot.power
        let isPluggedFull = pwr.hasBattery && pwr.isExternalPowerConnected && !pwr.isCharging && pwr.batteryPercent >= 99
        let statusText: String = {
            if !pwr.hasBattery { return "AC Power" }
            if pwr.isCharging { return "Charging" }
            if isPluggedFull { return "Plugged In" }
            return "On Battery"
        }()
        let statusColor: Color = {
            if !pwr.hasBattery || isPluggedFull { return PulseTheme.accentCyan }
            if pwr.isCharging { return PulseTheme.accentGreen }
            if pwr.batteryPercent <= 15 { return PulseTheme.accentRed }
            if pwr.batteryPercent < 40 { return PulseTheme.accentAmber }
            return PulseTheme.accentGreen
        }()
        let chargeFlowText = String(format: "%+.1f W", pwr.currentChargeWatts)

        VStack(alignment: .leading, spacing: 12) {
            // Hero readout + charging badge
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(pwr.hasBattery ? "\(pwr.batteryPercent)%" : "AC")
                            .font(.system(size: 26, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(PulseTheme.textPrimary)
                        StatusPill(statusText, color: statusColor)
                        if macOSCurrentMode == .saver {
                            StatusPill("Low Power", color: PulseTheme.accentAmber, showDot: false)
                        } else if macOSCurrentMode == .high {
                            StatusPill("High Power", color: PulseTheme.accentRed, showDot: false)
                        }
                    }
                    Text(pwr.adapterWatts > 0 ? "Adapter \(pwr.adapterWatts)W · \(pwr.thermalStateLabel)" : pwr.thermalStateLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(PulseTheme.textSecondary)
                }
                Spacer()
                if pwr.hasBattery {
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(chargeFlowText)
                            .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(statusColor)
                        Text("Charge")
                            .font(.system(size: 10.5))
                            .foregroundStyle(PulseTheme.textMuted)
                    }
                }
            }

            // Fill bar
            if pwr.hasBattery {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(PulseTheme.surfaceHigh)
                        RoundedRectangle(cornerRadius: 4)
                            .fill(statusColor)
                            .frame(width: max(4, geo.size.width * CGFloat(min(100, max(0, pwr.batteryPercent))) / 100.0))
                    }
                }
                .frame(height: 8)
            }

            // Compact stat boxes
            HStack(spacing: 6) {
                statBox(label: "System", value: String(format: "%.1f W", pwr.currentUseWatts))
                statBox(label: "Health", value: pwr.hasBattery ? "\(pwr.batteryHealthPercent)%" : "—")
                statBox(label: "Cycles", value: pwr.hasBattery ? "\(pwr.cycleCount)" : "—")
            }

            // Power Mode Switcher (Auto / High / Saver)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(BatteryPowerMode.allCases, id: \.self) { mode in
                        let active = coordinator.settings.batteryPowerMode == mode
                        let isMacOSActive = (macOSCurrentMode == mode)
                        let modeColor: Color = mode == .saver ? PulseTheme.accentAmber : (mode == .high ? PulseTheme.accentRed : PulseTheme.accentBlue)
                        Button {
                            guard !isApplying else { return }
                            if touchIDSupported && touchIDRuleReady {
                                if macOSCurrentMode == mode {
                                    coordinator.settings.batteryPowerMode = mode
                                    systemModeStatus = "Already on \(mode.rawValue)"
                                    return
                                }
                                triggerTouchIDApply(for: mode)
                            } else {
                                coordinator.settings.batteryPowerMode = mode
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if isMacOSActive {
                                    Circle()
                                        .fill(active ? (mode == .saver ? Color.black.opacity(0.8) : Color.white) : modeColor)
                                        .frame(width: 5, height: 5)
                                }
                                Text(mode.rawValue)
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .foregroundStyle(active ? (mode == .saver ? Color.black : Color.white) : PulseTheme.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 7).fill(active ? modeColor : Color.clear))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(isApplying)
                    }
                }
                .padding(3)
                .background(RoundedRectangle(cornerRadius: 9).fill(PulseTheme.surfaceHigh))

                HStack(spacing: 6) {
                    Text(modeDescription(coordinator.settings.batteryPowerMode))
                        .font(.system(size: 10.5))
                        .foregroundStyle(PulseTheme.textMuted)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let cur = macOSCurrentMode {
                        Text("macOS: \(cur.rawValue)")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(PulseTheme.textSecondary)
                            .fixedSize()
                    }
                }
            }

            if let msg = systemModeStatus {
                Text(msg)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(PulseTheme.accentCyan)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if statusLoaded && touchIDSupported && !touchIDRuleReady {
                HStack(spacing: 6) {
                    Text("Admin password once to enable Touch ID.")
                        .font(.system(size: 10))
                        .foregroundStyle(PulseTheme.textMuted)
                    Spacer()
                    Button("Copy Cmd") {
                        if let cmd = PowerModeService.manualSetupTerminalCommand() {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(cmd, forType: .string)
                            systemModeStatus = "Copied Terminal setup command"
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(PulseTheme.accentCyan)
                }
            }

            Divider().overlay(PulseTheme.border)

            HStack(spacing: 10) {
                Button {
                    guard !isApplying else { return }
                    let targetMode = coordinator.settings.batteryPowerMode
                    if touchIDSupported && !touchIDRuleReady {
                        // Direct 1-time admin setup (no redundant Touch ID + password back-to-back)
                        isApplying = true
                        systemModeStatus = "One-time Touch ID setup…"
                        let res = PowerModeService.installTouchIDSudoRule(alsoApply: targetMode)
                        isApplying = false
                        systemModeStatus = res.message
                        refreshSystemStatusAsync()
                        return
                    }
                    triggerTouchIDApply(for: targetMode)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: (touchIDSupported && touchIDRuleReady) ? "touchid" : "lock.shield")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(applyButtonTitle)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(isApplying ? PulseTheme.textMuted : PulseTheme.accentBlue)
                }
                .buttonStyle(.plain)
                .disabled(isApplying)

                Spacer()

                if touchIDRuleReady {
                    Button {
                        if PowerModeService.removeTouchIDSudoRule() {
                            touchIDRuleReady = false
                            systemModeStatus = "Touch ID rule removed"
                        }
                    } label: {
                        Text("Reset")
                            .font(.system(size: 11))
                            .foregroundStyle(PulseTheme.textMuted)
                    }
                    .buttonStyle(.plain)
                    .help("Remove Touch ID sudoers rule for pmset")
                }

                Button {
                    PowerModeService.openBatterySettings()
                } label: {
                    Text("macOS Battery…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(PulseTheme.textSecondary)
                }
                .buttonStyle(.plain)
            }

            QuickPopoverFooter(onOpenSettings: onOpenSettings, onQuit: onQuit)
        }
        .padding(14)
        .frame(width: 316)
        .background(PulseTheme.surfaceLowest)
        .preferredColorScheme(.dark)
        .onAppear {
            refreshSystemStatusAsync()
        }
    }

    private func triggerTouchIDApply(for targetMode: BatteryPowerMode) {
        guard !isApplying else { return }
        isApplying = true
        systemModeStatus = touchIDSupported ? "Waiting for Touch ID…" : "Applying…"
        Task { @MainActor in
            let res = await PowerModeService.applySystemPowerModeWithTouchID(targetMode)
            isApplying = false
            systemModeStatus = res.message
            if res.success {
                coordinator.settings.batteryPowerMode = targetMode
                macOSCurrentMode = targetMode
                onPowerModeUpdated?(targetMode)
            }
            refreshSystemStatusAsync()
        }
    }

    private var applyButtonTitle: String {
        if !statusLoaded { return "Apply to macOS" }
        if touchIDSupported && touchIDRuleReady {
            if coordinator.settings.batteryPowerMode == macOSCurrentMode {
                return "Synced · Touch ID"
            }
            return "Apply with Touch ID"
        }
        if touchIDSupported && !touchIDRuleReady { return "Enable Touch ID & Apply…" }
        return "Apply to macOS…"
    }

    private func refreshSystemStatusAsync() {
        Task.detached(priority: .utility) {
            let tid = PowerModeService.isTouchIDAvailable()
            let rule = PowerModeService.hasTouchIDSudoRule()
            let mode = PowerModeService.currentSystemPowerMode()
            await MainActor.run {
                touchIDSupported = tid
                touchIDRuleReady = rule
                macOSCurrentMode = mode
                statusLoaded = true
                if let mode {
                    onPowerModeUpdated?(mode)
                }
            }
        }
    }

    private func statBox(label: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(PulseTheme.textMuted)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textPrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.surfaceHigh))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(PulseTheme.border, lineWidth: 1))
    }

    private func modeDescription(_ mode: BatteryPowerMode) -> String {
        switch mode {
        case .auto: return "Adjusts polling by AC / battery"
        case .high: return "Full refresh rate on battery"
        case .saver: return "2× slower polling to save power"
        }
    }
}

// MARK: - Date & Time / EventKit Calendar / Notification Center Popover

struct DateCalendarPopoverView: View {
    var onOpenNotificationCenter: () -> Void
    var onOpenSettings: () -> Void = {}
    var onQuit: () -> Void = {}
    @LocalState private var events: [CalendarEventSummary] = []
    @LocalState private var calendarAuthorized: Bool = CalendarService.isAuthorized()
    @LocalState private var now: Date = Date()

    private static let timeFmt: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let weekdayFmt: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "EEEE"
        return df
    }()

    private static let dateFmt: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "d MMMM"
        return df
    }()

    private static let dayNumFmt: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "d"
        return df
    }()

    private static let shortDayFmt: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "EEEEE"
        return df
    }()

    var body: some View {
        let cal = Calendar.current
        let weekDays = (-3...3).compactMap { cal.date(byAdding: .day, value: $0, to: now) }

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.weekdayFmt.string(from: now))
                        .font(.system(size: 11.5))
                        .foregroundStyle(PulseTheme.textSecondary)
                    Text(Self.dateFmt.string(from: now))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(PulseTheme.textPrimary)
                }
                Spacer()
                Text(Self.timeFmt.string(from: now))
                    .font(.system(size: 24, weight: .bold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textPrimary)
            }

            // Compact 7-day strip
            HStack(spacing: 4) {
                ForEach(weekDays, id: \.self) { day in
                    let isToday = cal.isDateInToday(day)
                    VStack(spacing: 3) {
                        Text(Self.shortDayFmt.string(from: day))
                            .font(.system(size: 10))
                            .foregroundStyle(PulseTheme.textMuted)
                        Text(Self.dayNumFmt.string(from: day))
                            .font(.system(size: 11.5, weight: isToday ? .bold : .medium, design: .monospaced))
                            .foregroundStyle(isToday ? Color.white : PulseTheme.textPrimary)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(isToday ? PulseTheme.accentBlue : Color.clear))
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 10).fill(PulseTheme.surfaceHigh.opacity(0.6)))

            Divider().overlay(PulseTheme.border)

            // Today's Events (EventKit)
            HStack {
                Text("Today's Events")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(PulseTheme.textSecondary)
                Spacer()
                if calendarAuthorized {
                    Button("Calendar App") {
                        CalendarService.openCalendarApp()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(PulseTheme.accentBlue)
                }
            }

            if !calendarAuthorized {
                HStack {
                    Text("Allow Calendar access to show today's events.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(PulseTheme.textMuted)
                    Spacer()
                    Button("Allow") {
                        CalendarService.requestAccess { granted in
                            Task { @MainActor in
                                calendarAuthorized = granted
                                if granted { events = CalendarService.fetchEvents(for: now) }
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if events.isEmpty {
                Text("No events scheduled today.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(PulseTheme.textMuted)
                    .padding(.vertical, 4)
            } else {
                VStack(spacing: 5) {
                    ForEach(events) { ev in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(colorFromHex(ev.colorHex))
                                .frame(width: 3, height: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ev.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(PulseTheme.textPrimary)
                                    .lineLimit(1)
                                Text(ev.isAllDay ? "All Day" : "\(Self.timeFmt.string(from: ev.startTime)) – \(Self.timeFmt.string(from: ev.endTime))")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(PulseTheme.textSecondary)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.surfaceHigh))
                    }
                }
            }

            Button {
                onOpenNotificationCenter()
            } label: {
                Text("Open Notification Center")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9).fill(PulseTheme.accentBlue))
            }
            .buttonStyle(.plain)

            QuickPopoverFooter(onOpenSettings: onOpenSettings, onQuit: onQuit)
        }
        .padding(14)
        .frame(width: 292)
        .background(PulseTheme.surfaceLowest)
        .preferredColorScheme(.dark)
        .onAppear {
            now = Date()
            calendarAuthorized = CalendarService.isAuthorized()
            if calendarAuthorized {
                events = CalendarService.fetchEvents(for: now)
            }
        }
    }

    private func colorFromHex(_ hex: UInt32) -> Color {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}
