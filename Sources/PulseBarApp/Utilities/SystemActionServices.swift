import AppKit
import Carbon.HIToolbox
import CoreWLAN
import CoreLocation
import EventKit
import Security
import ApplicationServices
import ServiceManagement
import LocalAuthentication
import PulseBarCore

// MARK: - Input Language Service (Pure Carbon, Zero Polling, Zero Permissions)

struct InputSourceInfo: Identifiable, Equatable, Sendable {
    let id: String
    let code: String
    let localizedName: String
    let isSelected: Bool
}

@MainActor
enum InputLanguageService {
    static func availableSources() -> [InputSourceInfo] {
        let filter: [CFString: Any] = [
            kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable: true
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }

        let currentID = currentSourceID()
        var results: [InputSourceInfo] = []
        for src in list {
            guard let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else { continue }
            let id = Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String

            let name: String
            if let namePtr = TISGetInputSourceProperty(src, kTISPropertyLocalizedName) {
                name = Unmanaged<CFString>.fromOpaque(namePtr).takeUnretainedValue() as String
            } else {
                name = id
            }

            let code = languageCode(for: src, fallbackName: name)
            results.append(InputSourceInfo(
                id: id,
                code: code,
                localizedName: name,
                isSelected: id == currentID
            ))
        }
        return results
    }

    static func currentSourceID() -> String {
        guard let src = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let idPtr = TISGetInputSourceProperty(src, kTISPropertyInputSourceID) else {
            return ""
        }
        return Unmanaged<CFString>.fromOpaque(idPtr).takeUnretainedValue() as String
    }

    static func selectSource(id: String) {
        let filter: [CFString: Any] = [kTISPropertyInputSourceID: id]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource],
              let target = list.first else {
            return
        }
        TISSelectInputSource(target)
    }

    static func cycleToNextSource() {
        let all = availableSources()
        guard all.count >= 2 else { return }
        if let idx = all.firstIndex(where: { $0.isSelected }) {
            let next = all[(idx + 1) % all.count]
            selectSource(id: next.id)
        } else {
            selectSource(id: all[0].id)
        }
    }

    private static func languageCode(for source: TISInputSource, fallbackName: String) -> String {
        if let langsPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages),
           let langs = Unmanaged<CFArray>.fromOpaque(langsPtr).takeUnretainedValue() as? [String],
           let first = langs.first, !first.isEmpty {
            let base = first.split(separator: "-").first.map(String.init) ?? first
            return String(base.prefix(2)).uppercased()
        }
        let letters = fallbackName.filter { $0.isLetter }
        return letters.isEmpty ? "EN" : String(letters.prefix(2)).uppercased()
    }
}

// MARK: - Wi-Fi Control Service (CoreWLAN + Keychain with Auto-Clear Clipboard)

struct ScannedWiFiNetwork: Identifiable, Equatable, Sendable {
    let id: String
    let ssid: String
    let rssi: Int
    let signalPercent: Int
    let bandLabel: String
    let isSecured: Bool
    let isCurrent: Bool
}

enum WiFiControlService {
    nonisolated(unsafe) private static var clipboardClearTask: DispatchWorkItem?

    static func currentSSID() -> String? {
        guard let iface = CWWiFiClient.shared().interface() else { return nil }
        return iface.ssid()
    }

    static func isPowerOn() -> Bool {
        CWWiFiClient.shared().interface()?.powerOn() ?? false
    }

    static func setPower(on: Bool) -> Bool {
        guard let iface = CWWiFiClient.shared().interface() else { return false }
        do {
            try iface.setPower(on)
            return true
        } catch {
            return false
        }
    }

    static func scanNearby() -> [ScannedWiFiNetwork] {
        guard let iface = CWWiFiClient.shared().interface(), iface.powerOn() else {
            return []
        }
        let current = iface.ssid()
        guard let networks = try? iface.scanForNetworks(withName: nil) else {
            return []
        }

        // Deduplicate by SSID, keeping strongest signal
        var bestBySSID: [String: CWNetwork] = [:]
        for net in networks {
            guard let ssid = net.ssid, !ssid.isEmpty else { continue }
            if let existing = bestBySSID[ssid] {
                if net.rssiValue > existing.rssiValue {
                    bestBySSID[ssid] = net
                }
            } else {
                bestBySSID[ssid] = net
            }
        }

        return bestBySSID.values
            .map { net -> ScannedWiFiNetwork in
                let ssid = StringSanitizer.sanitize(net.ssid ?? "", maxLength: 64, fallback: "Wi-Fi")
                let band: String
                if let ch = net.wlanChannel {
                    switch ch.channelBand {
                    case .band6GHz: band = "6 GHz"
                    case .band5GHz: band = "5 GHz"
                    case .band2GHz: band = "2.4 GHz"
                    default: band = ""
                    }
                } else {
                    band = ""
                }
                let q = min(100, max(0, (net.rssiValue + 100) * 2))
                return ScannedWiFiNetwork(
                    id: ssid,
                    ssid: ssid,
                    rssi: net.rssiValue,
                    signalPercent: q,
                    bandLabel: band,
                    isSecured: net.supportsSecurity(.wpa2Personal) || net.supportsSecurity(.wpa3Personal) || net.supportsSecurity(.wpaPersonal),
                    isCurrent: ssid == current
                )
            }
            .sorted { lhs, rhs in
                if lhs.isCurrent != rhs.isCurrent { return lhs.isCurrent }
                return lhs.rssi > rhs.rssi
            }
            .prefix(8)
            .map { $0 }
    }

    static func connect(ssid: String) -> Bool {
        guard let iface = CWWiFiClient.shared().interface(), iface.powerOn() else {
            return false
        }
        guard let matches = try? iface.scanForNetworks(withName: ssid),
              let target = matches.first else {
            return false
        }
        // Try saved password from Keychain (nil) first; macOS handles open/known networks seamlessly
        do {
            try iface.associate(to: target, password: nil)
            return true
        } catch {
            return false
        }
    }

    /// Reads the saved Wi-Fi password from macOS Keychain using Security.framework (zero shell!).
    /// Triggers standard macOS Touch ID / password consent prompt. Clears clipboard after 30s.
    @MainActor
    static func copyPasswordFromKeychain(ssid: String) -> (success: Bool, message: String) {
        let trimmed = ssid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, "SSID unavailable (enable Location)")
        }

        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "AirPort",
            kSecAttrAccount: trimmed,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess,
              let data = result as? Data,
              let password = String(data: data, encoding: .utf8),
              !password.isEmpty else {
            if status == errSecUserCanceled || status == errSecAuthFailed {
                return (false, "Auth canceled")
            }
            return (false, "Password not found in Keychain")
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(password, forType: .string)
        let savedChangeCount = pb.changeCount

        // Security hygiene: automatically clear copied Wi-Fi password after 30 seconds
        clipboardClearTask?.cancel()
        let task = DispatchWorkItem {
            DispatchQueue.main.async {
                if NSPasteboard.general.changeCount == savedChangeCount {
                    NSPasteboard.general.clearContents()
                }
            }
        }
        clipboardClearTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 30.0, execute: task)

        return (true, "Copied · clears in 30s")
    }

    static func openNetworkSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Calendar Service (EventKit, Read-Only, Local Only)

struct CalendarEventSummary: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let startTime: Date
    let endTime: Date
    let isAllDay: Bool
    let colorHex: UInt32
}

@MainActor
enum CalendarService {
    private static let store = EKEventStore()

    static func isAuthorized() -> Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            return status == .fullAccess
        } else {
            return status == .authorized
        }
    }

    static func authorizationStatusLabel() -> String {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            switch status {
            case .fullAccess: return "Allowed"
            case .writeOnly: return "Write Only"
            case .denied: return "Denied"
            case .restricted: return "Restricted"
            case .notDetermined: return "Not Set"
            @unknown default: return "Unknown"
            }
        } else {
            return status == .authorized ? "Allowed" : "Not Set"
        }
    }

    static func requestAccess(completion: @escaping @Sendable (Bool) -> Void) {
        if #available(macOS 14.0, *) {
            store.requestFullAccessToEvents { granted, _ in
                completion(granted)
            }
        } else {
            store.requestAccess(to: .event) { granted, _ in
                completion(granted)
            }
        }
    }

    static func fetchEvents(for day: Date = Date()) -> [CalendarEventSummary] {
        guard isAuthorized() else { return [] }
        let cal = Calendar.current
        let start = cal.startOfDay(for: day)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return [] }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(6)

        return events.map { ev in
            let title = StringSanitizer.sanitize(ev.title ?? "Untitled", maxLength: 60, fallback: "Event")
            var hex: UInt32 = 0x3B82F6
            if let cgColor = ev.calendar?.cgColor,
               let nsColor = NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB) {
                let r = UInt32((nsColor.redComponent * 255).rounded())
                let g = UInt32((nsColor.greenComponent * 255).rounded())
                let b = UInt32((nsColor.blueComponent * 255).rounded())
                hex = (r << 16) | (g << 8) | b
            }
            return CalendarEventSummary(
                id: ev.eventIdentifier ?? UUID().uuidString,
                title: title,
                startTime: ev.startDate,
                endTime: ev.endDate,
                isAllDay: ev.isAllDay,
                colorHex: hex
            )
        }
    }

    static func openCalendarApp() {
        let calURL = URL(fileURLWithPath: "/System/Applications/Calendar.app")
        NSWorkspace.shared.openApplication(at: calURL, configuration: NSWorkspace.OpenConfiguration())
    }
}

// MARK: - Notification Center Trigger (Opens Real macOS Notification Center)

@MainActor
enum NotificationCenterService {
    static func isAccessibilityTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    static func promptAccessibilityPermission() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options: [CFString: Bool] = [key: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Triggers the native macOS Notification Center by clicking the ControlCenter Clock item.
    /// Returns true if triggered; false if Accessibility permission is not yet granted.
    static func openNativeNotificationCenter() -> Bool {
        guard isAccessibilityTrusted() else { return false }

        let scriptSource = """
        tell application "System Events"
            tell process "ControlCenter"
                try
                    click (first menu bar item of menu bar 1 whose description is "Clock")
                on error
                    try
                        click (first menu bar item of menu bar 1 whose description is "Date")
                    on error
                        try
                            click (first menu bar item of menu bar 1 whose description is "นาฬิกา")
                        on error
                            click (first menu bar item of menu bar 1 whose description contains "Clock" or description contains "Date" or description contains "Time")
                        end try
                    end try
                end try
            end tell
        end tell
        """
        var errInfo: NSDictionary?
        if let script = NSAppleScript(source: scriptSource) {
            script.executeAndReturnError(&errInfo)
            return errInfo == nil
        }
        return false
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Power Mode Helper (Touch ID + Strictly Scoped pmset Sudoers Rule)

enum PowerModeService {
    private static let sudoersPath = "/etc/sudoers.d/pulsebar-pmset"
    private static let sudoersTempPath = "/etc/sudoers.d/.pulsebar-pmset.tmp"
    private static let pmsetPath = "/usr/bin/pmset"
    private static let sudoPath = "/usr/bin/sudo"
    private static let visudoPath = "/usr/sbin/visudo"
    private static let keyLock = NSLock()
    nonisolated(unsafe) private static var cachedPowerModeKey: String? = nil

    static func openBatterySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Battery-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    static func isTouchIDAvailable() -> Bool {
        let context = LAContext()
        var err: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    /// Detects whether this Mac uses `powermode` (0/1/2 on Apple Silicon) or `lowpowermode` (0/1).
    /// Cached once per launch to eliminate repeated subprocess latency.
    static func detectPowerModeKey() -> String {
        keyLock.lock()
        if let cached = cachedPowerModeKey {
            keyLock.unlock()
            return cached
        }
        keyLock.unlock()

        let detected: String
        if let output = runReadOnlyProcess(executable: pmsetPath, arguments: ["-g"]),
           output.range(of: #"(?m)^\s*powermode\s+"#, options: .regularExpression) != nil {
            detected = "powermode"
        } else {
            detected = "lowpowermode"
        }

        keyLock.lock()
        cachedPowerModeKey = detected
        keyLock.unlock()
        return detected
    }

    static func powerModeValue(for mode: BatteryPowerMode, key: String) -> String {
        if key == "powermode" {
            switch mode {
            case .auto: return "0"
            case .saver: return "1"
            case .high: return "2"
            }
        }
        switch mode {
        case .saver: return "1"
        case .auto, .high: return "0"
        }
    }

    static func currentSystemPowerMode() -> BatteryPowerMode? {
        guard let output = runReadOnlyProcess(executable: pmsetPath, arguments: ["-g"]) else {
            return nil
        }
        let key = detectPowerModeKey()
        let pattern = "(?m)^\\s*\(key)\\s+([0-2])\\s*$"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: output, range: NSRange(output.startIndex..., in: output)),
              let range = Range(match.range(at: 1), in: output) else {
            return nil
        }
        let val = String(output[range])
        if key == "powermode" {
            switch val {
            case "1": return .saver
            case "2": return .high
            default: return .auto
            }
        }
        return val == "1" ? .saver : .auto
    }

    /// Checks whether the strictly scoped NOPASSWD rule for `pmset` is already active.
    static func hasTouchIDSudoRule() -> Bool {
        let key = detectPowerModeKey()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: sudoPath)
        proc.arguments = ["-n", "-l", pmsetPath, "-a", key, "0"]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    private static func sudoersRuleLine(username: String, key: String) -> String {
        let allowedCommands: String
        if key == "powermode" {
            allowedCommands = "\(pmsetPath) -a powermode 0, \(pmsetPath) -a powermode 1, \(pmsetPath) -a powermode 2"
        } else {
            allowedCommands = "\(pmsetPath) -a lowpowermode 0, \(pmsetPath) -a lowpowermode 1"
        }
        return "\(username) ALL=(root) NOPASSWD: \(allowedCommands)"
    }

    /// Exact shell command for users who prefer reviewing and running the 1-time rule in Terminal.
    static func manualSetupTerminalCommand() -> String? {
        let user = NSUserName()
        guard user.range(of: #"^[a-zA-Z0-9._-]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        let key = detectPowerModeKey()
        let rule = sudoersRuleLine(username: user, key: key)
        return "sudo sh -c \"printf '%s\\n' '\(rule)' > \(sudoersTempPath) && \(visudoPath) -cf \(sudoersTempPath) && /usr/sbin/chown root:wheel \(sudoersTempPath) && /bin/chmod 0440 \(sudoersTempPath) && /bin/mv -f \(sudoersTempPath) \(sudoersPath) || (/bin/rm -f \(sudoersTempPath); exit 1)\""
    }

    /// One-time setup: installs a strictly scoped sudoers rule (NO wildcards, NO shell)
    /// allowing only `/usr/bin/pmset -a <key> <0|1|2>` for the current user,
    /// gated inside PulseBar by Touch ID (`LAContext`) on every apply.
    @MainActor
    static func installTouchIDSudoRule(alsoApply mode: BatteryPowerMode? = nil) -> (success: Bool, message: String) {
        let user = NSUserName()
        guard user.range(of: #"^[a-zA-Z0-9._-]+$"#, options: .regularExpression) != nil else {
            return (false, "Invalid username for sudoers rule")
        }
        let key = detectPowerModeKey()
        let rule = sudoersRuleLine(username: user, key: key)
        // Dot-prefixed staging file inside root-owned /etc/sudoers.d/ avoids both
        // world-writable /tmp races and BSD `install /dev/stdin` pipe rejection.
        var shellCmd = "printf '%s\\n' '\(rule)' > \(sudoersTempPath) && \(visudoPath) -cf \(sudoersTempPath) && /usr/sbin/chown root:wheel \(sudoersTempPath) && /bin/chmod 0440 \(sudoersTempPath) && /bin/mv -f \(sudoersTempPath) \(sudoersPath)"
        if let mode {
            let val = powerModeValue(for: mode, key: key)
            shellCmd += " && \(pmsetPath) -a \(key) \(val)"
        }
        shellCmd += " || (/bin/rm -f \(sudoersTempPath); exit 1)"
        let escaped = shellCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let scriptSrc = "do shell script \"\(escaped)\" with administrator privileges"

        var err: NSDictionary?
        guard let script = NSAppleScript(source: scriptSrc) else {
            return (false, "Failed to prepare setup script")
        }
        script.executeAndReturnError(&err)
        if let err {
            let num = err[NSAppleScript.errorNumber] as? Int
            if num == -128 {
                return (false, "Setup canceled")
            }
            let brief = (err[NSAppleScript.errorBriefMessage] as? String) ?? "Admin setup failed"
            return (false, String(brief.prefix(64)))
        }
        if let mode {
            return (true, "Touch ID enabled · Applied \(mode.rawValue)")
        }
        return (true, "Touch ID enabled")
    }

    @MainActor
    static func removeTouchIDSudoRule() -> Bool {
        let scriptSrc = "do shell script \"/bin/rm -f \(sudoersPath)\" with administrator privileges"
        var err: NSDictionary?
        if let script = NSAppleScript(source: scriptSrc) {
            script.executeAndReturnError(&err)
            return err == nil
        }
        return false
    }

    /// Prompts Touch ID (`LAContext`) and then applies `pmset -a <powermode|lowpowermode> <val>`
    /// via the already-installed scoped sudoers rule (zero password prompt).
    @MainActor
    static func applySystemPowerModeWithTouchID(_ mode: BatteryPowerMode) async -> (success: Bool, message: String) {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var authErr: NSError?
        let policy: LAPolicy = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &authErr)
            ? .deviceOwnerAuthenticationWithBiometrics
            : .deviceOwnerAuthentication

        guard context.canEvaluatePolicy(policy, error: &authErr) else {
            let ok = applySystemPowerModeWithAdminPrompt(mode)
            return (ok, ok ? "Applied \(mode.rawValue) mode" : "Canceled / requires admin")
        }

        do {
            let reason = "Apply \(mode.rawValue) power mode to macOS"
            let authenticated = try await context.evaluatePolicy(policy, localizedReason: reason)
            guard authenticated else {
                return (false, "Authentication failed")
            }
        } catch let laError as LAError {
            if laError.code == .userCancel || laError.code == .systemCancel || laError.code == .appCancel {
                return (false, "Touch ID canceled")
            }
            return (false, "Touch ID unavailable")
        } catch {
            return (false, "Touch ID failed")
        }

        let key = detectPowerModeKey()
        let val = powerModeValue(for: mode, key: key)
        let ok = await Task.detached(priority: .userInitiated) {
            runSudoPmsetNoPassword(key: key, value: val)
        }.value
        if ok {
            return (true, "Applied \(mode.rawValue) via Touch ID")
        }
        return (false, "Touch ID rule missing — run setup")
    }

    private static func runSudoPmsetNoPassword(key: String, value: String) -> Bool {
        guard (key == "powermode" && ["0", "1", "2"].contains(value))
                || (key == "lowpowermode" && ["0", "1"].contains(value)) else {
            return false
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: sudoPath)
        proc.arguments = ["-n", pmsetPath, "-a", key, value]
        proc.standardOutput = Pipe()
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            return proc.terminationStatus == 0
        } catch {
            return false
        }
    }

    @MainActor
    static func applySystemPowerModeWithAdminPrompt(_ mode: BatteryPowerMode) -> Bool {
        let key = detectPowerModeKey()
        let val = powerModeValue(for: mode, key: key)
        let command = "\(pmsetPath) -a \(key) \(val)"
        let scriptSrc = "do shell script \"\(command)\" with administrator privileges"
        var err: NSDictionary?
        if let script = NSAppleScript(source: scriptSrc) {
            script.executeAndReturnError(&err)
            return err == nil
        }
        return false
    }

    private static func runReadOnlyProcess(executable: String, arguments: [String]) -> String? {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = arguments
        proc.standardOutput = pipe
        proc.standardError = Pipe()
        do {
            try proc.run()
            proc.waitUntilExit()
            guard proc.terminationStatus == 0 else { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return String(data: data, encoding: .utf8)
        } catch {
            return nil
        }
    }
}

// MARK: - Launch at Login Service (SMAppService + Ad-Hoc Safe LaunchAgent Fallback)

@MainActor
enum LaunchAtLoginService {
    private static let agentLabel = "com.personal.pulsebar"

    private static var agentPlistURL: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(agentLabel).plist", isDirectory: false)
    }

    static func status() -> (enabled: Bool, label: String) {
        if SMAppService.mainApp.status == .enabled {
            return (true, "Enabled via macOS Login Items")
        }
        if hasLaunchAgentPlist() {
            return (true, "Enabled via LaunchAgent")
        }
        if SMAppService.mainApp.status == .requiresApproval {
            return (false, "Approve PulseBar in System Settings → Login Items")
        }
        return (false, "")
    }

    static func isEnabled() -> Bool {
        status().enabled
    }

    static func setEnabled(_ enabled: Bool) -> (enabled: Bool, message: String) {
        if enabled {
            // Try native SMAppService first
            do {
                try SMAppService.mainApp.register()
                if SMAppService.mainApp.status == .enabled {
                    removeLaunchAgentPlist()
                    return (true, "Enabled via macOS Login Items")
                }
                if SMAppService.mainApp.status == .requiresApproval {
                    return (false, "Approve PulseBar in Login Items Settings")
                }
            } catch {
                // Ad-hoc signed personal builds commonly fail SMAppService; fall back to user LaunchAgent
            }

            if writeLaunchAgentPlist() {
                return (true, "Enabled via LaunchAgent")
            }
            return (false, "Could not enable Launch at Login")
        } else {
            try? SMAppService.mainApp.unregister()
            removeLaunchAgentPlist()
            return (false, "Disabled")
        }
    }

    static func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private static func hasLaunchAgentPlist() -> Bool {
        guard let url = agentPlistURL else { return false }
        let values = try? url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        return values?.isSymbolicLink != true && values?.isRegularFile == true
    }

    private static func writeLaunchAgentPlist() -> Bool {
        guard let plistURL = agentPlistURL else { return false }
        let dir = plistURL.deletingLastPathComponent()

        if let values = try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            return false
        }
        if !FileManager.default.fileExists(atPath: dir.path) {
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
            } catch {
                return false
            }
        }
        if let values = try? plistURL.resourceValues(forKeys: [.isSymbolicLinkKey]), values.isSymbolicLink == true {
            return false
        }

        let execPath = Bundle.main.executableURL?.path ?? "/Applications/PulseBar.app/Contents/MacOS/PulseBar"
        guard FileManager.default.isExecutableFile(atPath: execPath) else { return false }

        let plist: [String: Any] = [
            "Label": agentLabel,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) else {
            return false
        }
        do {
            try data.write(to: plistURL, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: plistURL.path)
            return true
        } catch {
            return false
        }
    }

    private static func removeLaunchAgentPlist() {
        guard let plistURL = agentPlistURL else { return }
        if FileManager.default.fileExists(atPath: plistURL.path) {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }
}

// MARK: - Permission Manager (First-Launch Onboarding & Live Status)

@MainActor
final class PermissionManager: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    static let shared = PermissionManager()

    @Published private(set) var calendarAuthorized: Bool = false
    @Published private(set) var locationAuthorized: Bool = false
    @Published private(set) var accessibilityTrusted: Bool = false
    @Published private(set) var launchAtLoginEnabled: Bool = false

    private let locationManager = CLLocationManager()

    override private init() {
        super.init()
        locationManager.delegate = self
        refreshStatuses()
    }

    func refreshStatuses() {
        calendarAuthorized = CalendarService.isAuthorized()
        let locStatus = locationManager.authorizationStatus
        locationAuthorized = (locStatus == .authorizedAlways || locStatus == .authorized)
        accessibilityTrusted = NotificationCenterService.isAccessibilityTrusted()
        launchAtLoginEnabled = LaunchAtLoginService.isEnabled()
    }

    func requestCalendarAccess() {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status == .denied || status == .restricted {
            openCalendarsSettings()
            return
        }
        CalendarService.requestAccess { [weak self] granted in
            Task { @MainActor in
                self?.refreshStatuses()
                if !granted {
                    self?.openCalendarsSettings()
                }
            }
        }
    }

    func requestLocationAccess() {
        let locStatus = locationManager.authorizationStatus
        if locStatus == .denied || locStatus == .restricted {
            openLocationSettings()
            return
        }
        locationManager.requestWhenInUseAuthorization()
        // Fallback: ad-hoc CLI/LSUIElement bundles on macOS sometimes suppress the native prompt
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            self?.refreshStatuses()
            if self?.locationAuthorized == false {
                self?.openLocationSettings()
            }
        }
    }

    func requestAccessibilityAccess() {
        NotificationCenterService.promptAccessibilityPermission()
        NotificationCenterService.openAccessibilitySettings()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.refreshStatuses()
        }
    }

    func openCalendarsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
            NSWorkspace.shared.open(url)
        }
    }

    func openLocationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices") {
            NSWorkspace.shared.open(url)
        }
    }

    func openAccessibilitySettings() {
        NotificationCenterService.openAccessibilitySettings()
    }

    func toggleLaunchAtLogin(_ enabled: Bool) {
        _ = LaunchAtLoginService.setEnabled(enabled)
        refreshStatuses()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        refreshStatuses()
    }
}
