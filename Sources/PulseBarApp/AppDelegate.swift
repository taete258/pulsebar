import AppKit
import SwiftUI
import Combine
import Carbon.HIToolbox
import PulseBarCore

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let coordinator = TelemetryCoordinator()
    private var statusItem: NSStatusItem!
    private var lastHitRects: [(target: MenuBarRenderer.HitTarget, rect: NSRect)] = []
    private var activeQuickTarget: MenuBarRenderer.HitTarget? = nil
    private let popover = NSPopover()
    private let quickPopover = NSPopover()

    private var dashboardWindow: NSWindow?
    private var customizerWindow: NSWindow?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    private var cancellables = Set<AnyCancellable>()
    private var currentInputLanguage: String = MenuBarRenderer.currentInputSourceLanguage()
    private var macOSPowerMode: BatteryPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled ? .saver : .auto
    private var lastRenderSignature: String = ""

    public func applicationDidFinishLaunching(_ notification: Notification) {
        // Single-instance guard: prevent duplicate copies (e.g. /Applications + dist/) from doubling RAM.
        if let bundleID = Bundle.main.bundleIdentifier {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != currentPID }
            if !others.isEmpty {
                NSApp.terminate(nil)
                return
            }
        }

        NSApp.setActivationPolicy(.accessory)
        setupMainMenuShortcuts()
        setupStatusItem()
        setupPopover()
        observeCoordinator()
        observeSleepWake()
        observeInputSourceChange()
        observePowerModeChange()

        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in PermissionManager.shared.refreshStatuses() }
        }

        if !coordinator.settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.openOnboardingWindow()
            }
        }
    }

    public func applicationWillTerminate(_ notification: Notification) {
        guard statusItem != nil else { return } // Duplicate instance: the running copy owns the ledger
        coordinator.persistEnergyBeforeQuit()
    }

    // MARK: - Single Unified Menu Bar Status Item

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageLeading
        button.target = self
        button.action = #selector(handleStatusItemClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusBarButton(snapshot: coordinator.snapshot, settings: coordinator.settings)
    }

    private func setupPopover() {
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        quickPopover.behavior = .transient
        quickPopover.animates = true
        quickPopover.delegate = self
    }

    private func observeCoordinator() {
        coordinator.$snapshot
            .combineLatest(coordinator.$settings)
            .receive(on: RunLoop.main)
            .sink { [weak self] snap, settings in
                self?.updateStatusBarButton(snapshot: snap, settings: settings)
            }
            .store(in: &cancellables)
    }

    private func updateStatusBarButton(snapshot: SystemSnapshot, settings: AppSettings) {
        let now = Date()
        guard let button = statusItem?.button else { return }
        if settings.menuBarShowLanguage {
            currentInputLanguage = MenuBarRenderer.currentInputSourceLanguage()
        }

        if settings.menuBarVisualTheme != .classic {
            let signature = Self.menuBarSignature(
                snapshot: snapshot,
                settings: settings,
                inputLanguage: currentInputLanguage,
                now: now,
                activePowerMode: macOSPowerMode
            )
            if signature == lastRenderSignature, button.image != nil {
                return
            }
            lastRenderSignature = signature

            let rendered: MenuBarRenderer.RenderedBar? = autoreleasepool {
                MenuBarRenderer.renderInteractive(
                    snapshot: snapshot,
                    settings: settings,
                    inputLanguage: currentInputLanguage,
                    now: now,
                    includeSplitControls: true,
                    activePowerMode: macOSPowerMode
                )
            }
            if let rendered {
                button.image = rendered.image
                lastHitRects = rendered.hitRects
            } else {
                button.image = Self.statusSymbolImage(pointSize: CGFloat(settings.menuBarDensity.iconPointSize))
                lastHitRects = []
            }
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            return
        }

        lastRenderSignature = ""

        lastHitRects = []
        let includeSplitInMain = true

        let density = settings.menuBarDensity
        let fontSize = CGFloat(SafeArithmetic.clampFinite(settings.menuBarFontSize, min: 8.5, max: 16.0, fallback: density.fontSize))
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
        let dimFont = NSFont.monospacedDigitSystemFont(ofSize: max(8.0, fontSize - 1.0), weight: .regular)
        let spacing = CGFloat(settings.menuBarItemSpacing)

        let anyTextEnabled = settings.menuBarShowCPU
            || settings.menuBarShowGPU
            || settings.menuBarShowTemp
            || settings.menuBarShowRAM
            || settings.menuBarShowNet
            || settings.menuBarShowPower
            || (includeSplitInMain && (settings.menuBarShowWiFi || settings.menuBarShowBattery || settings.menuBarShowLanguage || settings.menuBarShowDateTime))

        if settings.menuBarShowSparkline {
            button.image = Self.renderMiniSparkline(samples: snapshot.cpuHistory, compact: density == .ultraCompact)
        } else if settings.menuBarShowIcon || !anyTextEnabled {
            button.image = Self.statusSymbolImage(pointSize: max(9.5, fontSize + 0.5))
        } else {
            button.image = nil
        }

        var parts: [(label: String?, value: String)] = []
        for kind in settings.orderedMenuBarItems {
            switch kind {
            case .cpu:
                guard settings.menuBarShowCPU else { continue }
                let cpuPct = Int(snapshot.cpu.totalPercent.rounded())
                parts.append((settings.menuBarShowLabels ? "C" : nil, "\(cpuPct)%"))
            case .gpu:
                guard settings.menuBarShowGPU else { continue }
                let gpuPct = Int(snapshot.gpu.utilizationPercent.rounded())
                parts.append((settings.menuBarShowLabels ? "G" : nil, "\(gpuPct)%"))
            case .temp:
                guard settings.menuBarShowTemp else { continue }
                let temp = settings.temperatureUnit.format(snapshot.cpu.temperatureC)
                parts.append((nil, temp))
            case .ram:
                guard settings.menuBarShowRAM else { continue }
                let ramPct = Int(snapshot.memory.usedPercent.rounded())
                parts.append((settings.menuBarShowLabels ? "R" : nil, "\(ramPct)%"))
            case .net:
                guard settings.menuBarShowNet else { continue }
                let down = Self.compactSpeed(snapshot.network.downloadBytesPerSec)
                let up = Self.compactSpeed(snapshot.network.uploadBytesPerSec)
                parts.append((nil, "↓\(down)↑\(up)"))
            case .wifi:
                guard includeSplitInMain && settings.menuBarShowWiFi else { continue }
                let rssi = snapshot.network.rssiDBm
                if rssi != 0 {
                    parts.append((settings.menuBarShowLabels ? "W" : nil, "\(MenuBarRenderer.wifiSignalPercent(rssiDBm: rssi))%"))
                } else {
                    parts.append((settings.menuBarShowLabels ? "W" : nil, snapshot.network.localIPv4 != "—" ? "ON" : "OFF"))
                }
            case .power:
                guard settings.menuBarShowPower else { continue }
                parts.append((nil, String(format: "%.0fW", snapshot.power.currentUseWatts)))
            case .battery:
                guard includeSplitInMain && settings.menuBarShowBattery else { continue }
                let text = snapshot.power.hasBattery ? "\(snapshot.power.batteryPercent)%" : "AC"
                parts.append((settings.menuBarShowLabels ? "B" : nil, text))
            case .language:
                guard includeSplitInMain && settings.menuBarShowLanguage else { continue }
                parts.append((nil, currentInputLanguage))
            case .dateTime:
                guard includeSplitInMain && settings.menuBarShowDateTime else { continue }
                parts.append((nil, MenuBarRenderer.formatDateTime(now)))
            }
        }

        if parts.isEmpty {
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
            return
        }

        button.imagePosition = button.image != nil ? .imageLeading : .noImage
        let title = NSMutableAttributedString()
        let baseOffset: CGFloat = density == .ultraCompact ? 0.5 : 0.0

        if button.image != nil {
            title.append(NSAttributedString(string: " ", attributes: [.font: font, .kern: max(0, spacing - 2.0)]))
        }

        let sepToken = settings.menuBarSeparator.token
        for (idx, part) in parts.enumerated() {
            if idx > 0 {
                let spacerAttr: [NSAttributedString.Key: Any] = [
                    .font: dimFont,
                    .foregroundColor: NSColor.labelColor.withAlphaComponent(0.42),
                    .kern: max(0, spacing * 0.55)
                ]
                let sepStr = sepToken.isEmpty ? " " : " \(sepToken) "
                title.append(NSAttributedString(string: sepStr, attributes: spacerAttr))
            }
            if let label = part.label {
                title.append(NSAttributedString(string: "\(label)", attributes: [
                    .font: dimFont,
                    .foregroundColor: NSColor.labelColor.withAlphaComponent(0.62),
                    .baselineOffset: baseOffset,
                    .kern: -0.2
                ]))
                title.append(NSAttributedString(string: " ", attributes: [
                    .font: dimFont,
                    .kern: -1.5
                ]))
            }
            title.append(NSAttributedString(string: part.value, attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
                .baselineOffset: baseOffset,
                .kern: density == .ultraCompact ? -0.35 : -0.15
            ]))
        }

        button.attributedTitle = title
    }

    private static func compactSpeed(_ bytesPerSec: Double) -> String {
        let safe = max(0, bytesPerSec.isFinite ? bytesPerSec : 0)
        if safe >= 1_000_000 {
            return String(format: "%.1fM", safe / 1_000_000.0)
        }
        if safe >= 1_000 {
            return String(format: "%.0fK", safe / 1_000.0)
        }
        return "0K"
    }

    private static func statusSymbolImage(pointSize: CGFloat = 12) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .semibold)
        let img = NSImage(systemSymbolName: "waveform.path.ecg", accessibilityDescription: "PulseBar")?
            .withSymbolConfiguration(config)
        img?.isTemplate = true
        return img
    }

    private static func renderMiniSparkline(samples: [Float], compact: Bool = false) -> NSImage {
        let size = compact ? NSSize(width: 18, height: 12) : NSSize(width: 24, height: 14)
        let img = NSImage(size: size, flipped: false) { rect in
            NSColor.labelColor.withAlphaComponent(0.25).setStroke()
            let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 1), xRadius: 2, yRadius: 2)
            border.lineWidth = 0.8
            border.stroke()

            guard samples.count >= 2 else { return true }
            let recent = Array(samples.suffix(16))
            let path = NSBezierPath()
            let stepX = (rect.width - 3) / CGFloat(max(1, recent.count - 1))
            for (idx, val) in recent.enumerated() {
                let norm = CGFloat(min(100, max(0, val)) / 100.0)
                let x = 1.5 + CGFloat(idx) * stepX
                let y = 2.0 + norm * (rect.height - 4.0)
                if idx == 0 {
                    path.move(to: NSPoint(x: x, y: y))
                } else {
                    path.line(to: NSPoint(x: x, y: y))
                }
            }
            NSColor.labelColor.setStroke()
            path.lineWidth = 1.3
            path.stroke()
            return true
        }
        img.isTemplate = true
        return img
    }

    // MARK: - Click & Zero-Retention Popover Lifecycle

    @objc private func handleStatusItemClick(_ sender: NSStatusBarButton) {
        let currentEvent = NSApp.currentEvent
        let isRightClick = (currentEvent?.type == .rightMouseUp)
        let isOptionClick = (currentEvent?.modifierFlags.contains(.option) == true)

        if coordinator.settings.splitMenuBarControls && !lastHitRects.isEmpty {
            let imageRect = Self.renderedImageRect(in: sender)
            let windowPoint: NSPoint
            if let win = sender.window {
                windowPoint = win.convertPoint(fromScreen: NSEvent.mouseLocation)
            } else {
                windowPoint = currentEvent?.locationInWindow ?? .zero
            }
            let localPoint = sender.convert(windowPoint, from: nil)
            let imgX = localPoint.x - imageRect.minX

            let hit = lastHitRects.first(where: { imgX >= $0.rect.minX && imgX <= $0.rect.maxX })
                ?? lastHitRects.min(by: { abs($0.rect.midX - imgX) < abs($1.rect.midX - imgX) })

            if let hit {
                let anchorRect = NSRect(
                    x: imageRect.minX + hit.rect.minX,
                    y: sender.bounds.minY,
                    width: hit.rect.width,
                    height: sender.bounds.height
                )
                switch hit.target {
                case .wifi:
                    if isRightClick {
                        showContextMenu()
                        return
                    }
                    showQuickPopover(target: .wifi, relativeTo: sender, rect: anchorRect) { [weak self] in
                        guard let self else { return AnyView(EmptyView()) }
                        return AnyView(WiFiControlPopoverView(
                            coordinator: self.coordinator,
                            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                            onQuit: { NSApp.terminate(nil) }
                        ))
                    }
                    return
                case .language:
                    if isRightClick {
                        showContextMenu()
                        return
                    }
                    if isOptionClick {
                        InputLanguageService.cycleToNextSource()
                        currentInputLanguage = MenuBarRenderer.currentInputSourceLanguage()
                        updateStatusBarButton(snapshot: coordinator.snapshot, settings: coordinator.settings)
                    } else {
                        showQuickPopover(target: .language, relativeTo: sender, rect: anchorRect) { [weak self] in
                            AnyView(LanguageControlPopoverView(
                                onSelected: { self?.quickPopover.performClose(nil) },
                                onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                                onQuit: { NSApp.terminate(nil) }
                            ))
                        }
                    }
                    return
                case .battery:
                    if isRightClick {
                        showContextMenu()
                        return
                    }
                    showQuickPopover(target: .battery, relativeTo: sender, rect: anchorRect) { [weak self] in
                        guard let self else { return AnyView(EmptyView()) }
                        return AnyView(BatteryControlPopoverView(
                            coordinator: self.coordinator,
                            onPowerModeUpdated: { [weak self] mode in
                                guard let self else { return }
                                self.macOSPowerMode = mode
                                self.updateStatusBarButton(snapshot: self.coordinator.snapshot, settings: self.coordinator.settings)
                            },
                            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                            onQuit: { NSApp.terminate(nil) }
                        ))
                    }
                    return
                case .dateTime:
                    if isRightClick {
                        showContextMenu()
                        return
                    }
                    if coordinator.settings.dateClickOpensNotificationCenter {
                        if NotificationCenterService.openNativeNotificationCenter() {
                            return
                        }
                    }
                    showQuickPopover(target: .dateTime, relativeTo: sender, rect: anchorRect) { [weak self] in
                        AnyView(DateCalendarPopoverView(
                            onOpenNotificationCenter: {
                                self?.quickPopover.performClose(nil)
                                if !NotificationCenterService.openNativeNotificationCenter() {
                                    self?.openOnboardingWindow()
                                }
                            },
                            onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                            onQuit: { NSApp.terminate(nil) }
                        ))
                    }
                    return
                case .main:
                    break
                }
            }
        }

        if isRightClick {
            showContextMenu()
            return
        }
        togglePopover(sender)
    }

    private static func renderedImageRect(in button: NSStatusBarButton) -> NSRect {
        if let cell = button.cell as? NSButtonCell {
            let rect = cell.imageRect(forBounds: button.bounds)
            if rect.width > 0 && rect.height > 0 {
                return rect
            }
        }
        if let imgSize = button.image?.size, imgSize.width > 0 {
            let x = max(0, (button.bounds.width - imgSize.width) / 2.0)
            let y = max(0, (button.bounds.height - imgSize.height) / 2.0)
            return NSRect(x: x, y: y, width: imgSize.width, height: imgSize.height)
        }
        return button.bounds
    }

    private func togglePopover(_ sender: NSStatusBarButton) {
        if quickPopover.isShown {
            quickPopover.performClose(nil)
        }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            // Lazily instantiate SwiftUI hosting tree only while open!
            let root = PopoverRootView(
                coordinator: coordinator,
                onOpenDashboard: { [weak self] in self?.openDashboardWindow() },
                onOpenCustomizer: { [weak self] in self?.openCustomizerWindow() },
                onOpenSettings: { [weak self] in self?.openSettingsWindow() },
                onQuit: { NSApp.terminate(nil) }
            )
            popover.contentViewController = NSHostingController(rootView: root)
            coordinator.setPopoverOpen(true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // MARK: - Split Clickable Menu Bar Controls (Unified Tight Hit-Testing)

    private func showQuickPopover(
        target: MenuBarRenderer.HitTarget,
        relativeTo sender: NSStatusBarButton,
        rect: NSRect? = nil,
        content: () -> AnyView
    ) {
        if popover.isShown { popover.performClose(nil) }
        if quickPopover.isShown {
            if activeQuickTarget == target {
                quickPopover.performClose(sender)
                return
            }
            // Switch directly to the newly clicked control without dropping the popover
            activeQuickTarget = target
            quickPopover.contentViewController = NSHostingController(rootView: content())
            if let rect {
                quickPopover.positioningRect = rect
            }
            quickPopover.contentViewController?.view.window?.makeKey()
            return
        }
        activeQuickTarget = target
        quickPopover.contentViewController = NSHostingController(rootView: content())
        quickPopover.show(relativeTo: rect ?? sender.bounds, of: sender, preferredEdge: .minY)
        quickPopover.contentViewController?.view.window?.makeKey()
    }

    public func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover else { return }
        closed.contentViewController = nil
        if closed === popover {
            coordinator.setPopoverOpen(false)
        } else if closed === quickPopover {
            activeQuickTarget = nil
        }
        purgeIconsIfIdle()
    }

    private func showContextMenu() {
        let menu = NSMenu()
        menu.addItem(withTitle: "Open Dashboard", action: #selector(openDashboardMenuAction), keyEquivalent: "e")
        menu.addItem(withTitle: "Customize Widgets…", action: #selector(openCustomizerMenuAction), keyEquivalent: "")
        menu.addItem(withTitle: "Settings…", action: #selector(openSettingsMenuAction), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit PulseBar", action: #selector(quitMenuAction), keyEquivalent: "q")
        for item in menu.items {
            item.target = self
        }
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func openDashboardMenuAction() { openDashboardWindow() }
    @objc private func openCustomizerMenuAction() { openCustomizerWindow() }
    @objc private func openSettingsMenuAction() { openSettingsWindow() }
    @objc private func quitMenuAction() { NSApp.terminate(nil) }

    // MARK: - Auxiliary Windows (Also deallocated on close!)

    public func openDashboardWindow() {
        if popover.isShown { popover.performClose(nil) }
        if let existing = dashboardWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = makeManagedWindow(
            title: "PulseBar Dashboard",
            size: NSSize(width: 1080, height: 700),
            rootView: FullDashboardView(coordinator: coordinator)
        )
        dashboardWindow = win
        coordinator.setDashboardOpen(true)
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func openCustomizerWindow() {
        if popover.isShown { popover.performClose(nil) }
        if let existing = customizerWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = makeManagedWindow(
            title: "PulseBar — Customize Widgets",
            size: NSSize(width: 860, height: 500),
            rootView: WidgetCustomizerView(coordinator: coordinator)
        )
        customizerWindow = win
        updateAuxWindowState()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    public func openOnboardingWindow() {
        if popover.isShown { popover.performClose(nil) }
        if quickPopover.isShown { quickPopover.performClose(nil) }
        if let existing = onboardingWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = makeManagedWindow(
            title: "PulseBar — Permissions Setup",
            size: NSSize(width: 520, height: 470),
            rootView: PermissionOnboardingView(coordinator: coordinator) { [weak self] in
                self?.onboardingWindow?.close()
            }
        )
        onboardingWindow = win
        win.level = .floating
        updateAuxWindowState()
        NSApp.activate(ignoringOtherApps: true)
        win.orderFrontRegardless()
        win.makeKeyAndOrderFront(nil)
    }

    public func openSettingsWindow() {
        if popover.isShown { popover.performClose(nil) }
        if quickPopover.isShown { quickPopover.performClose(nil) }
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let win = makeManagedWindow(
            title: "PulseBar Settings",
            size: NSSize(width: 860, height: 640),
            rootView: SettingsWindowView(
                coordinator: coordinator,
                onOpenPermissions: { [weak self] in self?.openOnboardingWindow() }
            )
        )
        settingsWindow = win
        updateAuxWindowState()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeManagedWindow<V: View>(title: String, size: NSSize, rootView: V) -> NSWindow {
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        win.title = title
        win.appearance = NSAppearance(named: .darkAqua)
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentViewController = NSHostingController(rootView: rootView)
        win.center()
        return win
    }

    public func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow else { return }
        closing.contentViewController = nil
        if closing === dashboardWindow {
            dashboardWindow = nil
            coordinator.setDashboardOpen(false)
        } else if closing === customizerWindow {
            customizerWindow = nil
            updateAuxWindowState()
        } else if closing === settingsWindow {
            settingsWindow = nil
            updateAuxWindowState()
        } else if closing === onboardingWindow {
            onboardingWindow = nil
            updateAuxWindowState()
        }
        purgeIconsIfIdle()
    }

    private func updateAuxWindowState() {
        coordinator.setAuxiliaryWindowOpen(customizerWindow != nil || settingsWindow != nil || onboardingWindow != nil)
    }

    private static func menuBarSignature(
        snapshot: SystemSnapshot,
        settings: AppSettings,
        inputLanguage: String,
        now: Date,
        activePowerMode: BatteryPowerMode
    ) -> String {
        var parts: [String] = [
            settings.menuBarVisualTheme.rawValue,
            settings.menuBarDensity.rawValue,
            String(format: "%.1f", settings.menuBarFontSize),
            String(format: "%.1f", settings.menuBarItemSpacing),
            settings.menuBarSeparator.rawValue,
            settings.menuBarFixedSlotWidth ? "F" : "V",
            settings.menuBarShowIcon ? "I" : "-",
            settings.menuBarShowSparkline ? "S:\(snapshot.cpuHistory.count):\(Int((snapshot.cpuHistory.last ?? 0).rounded()))" : "-",
            settings.orderedMenuBarItems.map(\.rawValue).joined(separator: ",")
        ]
        if settings.menuBarShowCPU { parts.append("c:\(Int(snapshot.cpu.totalPercent.rounded()))") }
        if settings.menuBarShowGPU { parts.append("g:\(Int(snapshot.gpu.utilizationPercent.rounded()))") }
        if settings.menuBarShowTemp { parts.append("t:\(settings.temperatureUnit.format(snapshot.cpu.temperatureC))") }
        if settings.menuBarShowRAM { parts.append("r:\(Int(snapshot.memory.usedPercent.rounded()))") }
        if settings.menuBarShowNet {
            parts.append("n:\(compactSpeed(snapshot.network.downloadBytesPerSec))/\(compactSpeed(snapshot.network.uploadBytesPerSec))")
        }
        if settings.menuBarShowWiFi { parts.append("w:\(snapshot.network.rssiDBm):\(snapshot.network.localIPv4 != "—" ? 1 : 0)") }
        if settings.menuBarShowPower { parts.append("p:\(Int(snapshot.power.currentUseWatts.rounded()))") }
        if settings.menuBarShowBattery {
            parts.append("b:\(snapshot.power.hasBattery ? 1 : 0):\(snapshot.power.batteryPercent):\(snapshot.power.isCharging ? 1 : 0):\(snapshot.power.isExternalPowerConnected ? 1 : 0):\(activePowerMode.rawValue)")
        }
        if settings.menuBarShowLanguage { parts.append("l:\(inputLanguage)") }
        if settings.menuBarShowDateTime { parts.append("d:\(MenuBarRenderer.formatDateTime(now))") }
        return parts.joined(separator: "|")
    }

    private func purgeIconsIfIdle() {
        if !coordinator.isAnySurfaceVisible {
            AppIconCache.shared.purgeAll()
            MenuBarRenderer.purgeSymbolCache()
        }
    }

    // MARK: - Sleep / Wake Power Hygiene & Keyboard Shortcuts

    private var inputLanguagePollTimer: Timer? = nil
    private var isSleeping: Bool = false

    private func observeSleepWake() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = true
                self?.coordinator.setSystemSleeping(true)
            }
        }
        wsCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = true
                self?.coordinator.setSystemSleeping(true)
            }
        }
        wsCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = false
                self?.coordinator.setSystemSleeping(false)
                self?.syncInputLanguageAndRedraw()
                self?.refreshMacOSPowerModeAsync()
            }
        }
        wsCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isSleeping = false
                self?.coordinator.setSystemSleeping(false)
                self?.syncInputLanguageAndRedraw()
                self?.refreshMacOSPowerModeAsync()
            }
        }
    }

    private func observePowerModeChange() {
        NotificationCenter.default.addObserver(
            forName: .NSProcessInfoPowerStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // Instant zero-latency update for Low Power Mode toggle
                self.macOSPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled ? .saver : .auto
                self.updateStatusBarButton(snapshot: self.coordinator.snapshot, settings: self.coordinator.settings)
                // Confirm full 0/1/2 state (including High Power Mode on Apple Silicon Max) off main thread
                self.refreshMacOSPowerModeAsync()
            }
        }
        refreshMacOSPowerModeAsync()
    }

    private func refreshMacOSPowerModeAsync() {
        Task.detached(priority: .utility) { [weak self] in
            let detected = PowerModeService.currentSystemPowerMode()
                ?? (ProcessInfo.processInfo.isLowPowerModeEnabled ? .saver : .auto)
            await MainActor.run {
                guard let self else { return }
                if self.macOSPowerMode != detected {
                    self.macOSPowerMode = detected
                    self.updateStatusBarButton(snapshot: self.coordinator.snapshot, settings: self.coordinator.settings)
                }
            }
        }
    }

    private func observeInputSourceChange() {
        let name = Notification.Name(rawValue: kTISNotifySelectedKeyboardInputSourceChanged as String)
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleInputSourceDidChange(_:)),
            name: name,
            object: nil,
            suspensionBehavior: .deliverImmediately
        )

        // Switching apps can change the active per-app input source without waiting on telemetry.
        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(
            self,
            selector: #selector(handleInputSourceDidChange(_:)),
            name: NSWorkspace.didActivateApplicationNotification,
            object: nil
        )
        wsCenter.addObserver(
            self,
            selector: #selector(handleInputSourceDidChange(_:)),
            name: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil
        )

        // Also register directly on CFNotificationCenter with deliverImmediately for Globe/CapsLock switches.
        let cfCenter = CFNotificationCenterGetDistributedCenter()
        CFNotificationCenterAddObserver(
            cfCenter,
            Unmanaged.passUnretained(self).toOpaque(),
            { _, observer, _, _, _ in
                guard let observer else { return }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(observer).takeUnretainedValue()
                Task { @MainActor in
                    delegate.syncInputLanguageAndRedraw()
                }
            },
            kTISNotifySelectedKeyboardInputSourceChanged,
            nil,
            .deliverImmediately
        )

        // Ultra-lightweight fallback timer (0.35s, in-memory Carbon lookup only when Language is enabled)
        // to catch Caps Lock / Globe switches that macOS occasionally delays in distributed notifications.
        inputLanguagePollTimer?.invalidate()
        inputLanguagePollTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isSleeping, self.coordinator.settings.menuBarShowLanguage else { return }
                let latest = MenuBarRenderer.currentInputSourceLanguage()
                if latest != self.currentInputLanguage {
                    self.currentInputLanguage = latest
                    self.updateStatusBarButton(snapshot: self.coordinator.snapshot, settings: self.coordinator.settings)
                }
            }
        }
        inputLanguagePollTimer?.tolerance = 0.08
    }

    @objc private func handleInputSourceDidChange(_ notification: Notification) {
        syncInputLanguageAndRedraw()
    }

    private func syncInputLanguageAndRedraw() {
        guard coordinator.settings.menuBarShowLanguage else { return }
        let latest = MenuBarRenderer.currentInputSourceLanguage()
        if latest != currentInputLanguage {
            currentInputLanguage = latest
            updateStatusBarButton(snapshot: coordinator.snapshot, settings: coordinator.settings)
        }
        // Re-check once after 80ms in case macOS committed the source right after firing the notification
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.coordinator.settings.menuBarShowLanguage else { return }
            let confirmed = MenuBarRenderer.currentInputSourceLanguage()
            if confirmed != self.currentInputLanguage {
                self.currentInputLanguage = confirmed
                self.updateStatusBarButton(snapshot: self.coordinator.snapshot, settings: self.coordinator.settings)
            }
        }
    }

    private func setupMainMenuShortcuts() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)

        let appMenu = NSMenu()
        let dashItem = NSMenuItem(title: "Open Dashboard", action: #selector(openDashboardMenuAction), keyEquivalent: "e")
        dashItem.target = self
        appMenu.addItem(dashItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettingsMenuAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)

        appMenu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit PulseBar", action: #selector(quitMenuAction), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)

        appMenuItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }
}
