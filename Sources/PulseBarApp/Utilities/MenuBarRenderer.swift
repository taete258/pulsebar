import AppKit
import Carbon.HIToolbox
import PulseBarCore

/// Renders the single unified PulseBar menu bar item into a crisp Retina NSImage.
/// Supports zero-jitter fixed-width slots so changing digits (e.g. 9% -> 100%) never shifts the bar.
@MainActor
enum MenuBarRenderer {
    private static let colorGreen = NSColor(srgbRed: 0.20, green: 0.83, blue: 0.60, alpha: 1.0) // #34D399
    private static let colorAmber = NSColor(srgbRed: 0.98, green: 0.75, blue: 0.14, alpha: 1.0) // #FBBF24
    private static let colorRed   = NSColor(srgbRed: 0.97, green: 0.44, blue: 0.44, alpha: 1.0) // #F87171
    private static let colorCyan  = NSColor(srgbRed: 0.22, green: 0.74, blue: 0.97, alpha: 1.0) // #38BDF8
    private static let colorUp    = NSColor(srgbRed: 0.29, green: 0.87, blue: 0.50, alpha: 1.0) // #4ADE80
    private static let colorMuted = NSColor(srgbRed: 0.60, green: 0.65, blue: 0.72, alpha: 1.0) // #99A6B8

    private static let dateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "d MMM HH:mm"
        return df
    }()

    static func currentInputSourceLanguage() -> String {
        guard let sourceRef = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            return "EN"
        }
        if let langsPtr = TISGetInputSourceProperty(sourceRef, kTISPropertyInputSourceLanguages) {
            let langs = Unmanaged<CFArray>.fromOpaque(langsPtr).takeUnretainedValue() as? [String]
            if let first = langs?.first, !first.isEmpty {
                let code = first.split(separator: "-").first.map(String.init) ?? first
                return String(code.prefix(2)).uppercased()
            }
        }
        if let namePtr = TISGetInputSourceProperty(sourceRef, kTISPropertyLocalizedName) {
            let name = Unmanaged<CFString>.fromOpaque(namePtr).takeUnretainedValue() as String
            let letters = name.filter { $0.isLetter }
            if !letters.isEmpty {
                return String(letters.prefix(2)).uppercased()
            }
        }
        return "EN"
    }

    static func formatDateTime(_ date: Date) -> String {
        dateTimeFormatter.string(from: date)
    }

    static func wifiSignalPercent(rssiDBm: Int) -> Int {
        guard rssiDBm != 0 else { return 0 }
        return min(100, max(0, (rssiDBm + 100) * 2))
    }

    private struct SlotSpec {
        let iconName: String
        let iconColor: NSColor
        let text: String
        let reserveTemplate: String
        let pillColor: NSColor
        let isNetPair: Bool
        let upText: String
        let upReserveTemplate: String
        var batteryPower: PowerMetrics? = nil
        var hitTarget: HitTarget = .main
    }

    enum HitTarget: Equatable {
        case main
        case wifi
        case language
        case battery
        case dateTime
    }

    struct RenderedBar {
        let image: NSImage
        let hitRects: [(target: HitTarget, rect: NSRect)]
    }

    static func renderImage(
        snapshot: SystemSnapshot,
        settings: AppSettings,
        inputLanguage: String = "EN",
        now: Date = Date(),
        includeSplitControls: Bool = true,
        activePowerMode: BatteryPowerMode = .auto
    ) -> NSImage? {
        renderInteractive(
            snapshot: snapshot,
            settings: settings,
            inputLanguage: inputLanguage,
            now: now,
            includeSplitControls: includeSplitControls,
            activePowerMode: activePowerMode
        )?.image
    }

    /// Renders all enabled metrics & quick controls into ONE tightly-packed Retina image
    /// and returns exact hit-test rects for each clickable region (eliminating macOS's huge
    /// per-NSStatusItem horizontal gaps!).
    static func renderInteractive(
        snapshot: SystemSnapshot,
        settings: AppSettings,
        inputLanguage: String = "EN",
        now: Date = Date(),
        includeSplitControls: Bool = true,
        activePowerMode: BatteryPowerMode = .auto
    ) -> RenderedBar? {
        let density = settings.menuBarDensity
        let fontSize = CGFloat(SafeArithmetic.clampFinite(settings.menuBarFontSize, min: 8.5, max: 16.0, fallback: density.fontSize))
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        let sepFont = NSFont.systemFont(ofSize: max(8.0, fontSize - 1.0), weight: .light)
        let iconPt = max(8.5, fontSize + 0.5)
        let gap = CGFloat(settings.menuBarItemSpacing)
        let fixed = settings.menuBarFixedSlotWidth
        let isPill = (settings.menuBarVisualTheme == .pillChips)

        let slots = buildSlots(
            snapshot: snapshot,
            settings: settings,
            inputLanguage: inputLanguage,
            now: now,
            includeSplitControls: includeSplitControls,
            activePowerMode: activePowerMode
        )
        guard !slots.isEmpty else { return nil }

        let barHeight: CGFloat = max(22.0, ceil(fontSize + 9.0))
        let pillHeight: CGFloat = min(barHeight - 2.0, max(15.0, fontSize + 5.5))
        let pillPadX: CGFloat = isPill ? (fontSize <= 10.0 ? 3.5 : 4.5) : 0
        let iconTextGap: CGFloat = 2.0
        let sepToken = settings.menuBarSeparator.token
        let showLeadingIcon = settings.menuBarShowIcon && !settings.menuBarShowSparkline

        let textAttrs: [NSAttributedString.Key: Any] = [.font: font]
        let sepAttrs: [NSAttributedString.Key: Any] = [
            .font: sepFont,
            .foregroundColor: NSColor.white.withAlphaComponent(0.32)
        ]

        func measure(_ s: String, attrs: [NSAttributedString.Key: Any]) -> CGFloat {
            ceil((s as NSString).size(withAttributes: attrs).width)
        }

        // Compute exact slot widths (using reserveTemplate when fixed-width is enabled!)
        var slotWidths: [CGFloat] = []
        var totalWidth: CGFloat = 0

        if settings.menuBarShowSparkline {
            totalWidth += (density == .ultraCompact ? 18.0 : 22.0) + max(2.5, gap * 0.7)
        } else if showLeadingIcon {
            totalWidth += (iconPt + 1.0) + max(2.5, gap * 0.7)
        }

        let sepWidth: CGFloat = (!isPill && !sepToken.isEmpty) ? (measure(sepToken, attrs: sepAttrs) + max(3.0, gap * 0.8)) : 0
        let slotGap: CGFloat = isPill ? max(2.0, gap * 0.55) : (sepToken.isEmpty ? max(3.0, gap * 0.75) : 0)

        for (idx, slot) in slots.enumerated() {
            if idx > 0 {
                totalWidth += isPill ? slotGap : (sepToken.isEmpty ? slotGap : sepWidth)
            }
            var w: CGFloat = pillPadX * 2
            if slot.isNetPair {
                let dW = measure(fixed ? slot.reserveTemplate : slot.text, attrs: textAttrs)
                let uW = measure(fixed ? slot.upReserveTemplate : slot.upText, attrs: textAttrs)
                w += 9.5 + 1.0 + dW + 3.0 + 9.5 + 1.0 + uW
            } else if slot.batteryPower != nil {
                let tW = measure(fixed ? slot.reserveTemplate : slot.text, attrs: textAttrs)
                let battW = max(18.0, iconPt * 1.85)
                w += battW + iconTextGap + 1.0 + tW
            } else {
                let tW = measure(fixed ? slot.reserveTemplate : slot.text, attrs: textAttrs)
                w += iconPt + iconTextGap + tW
            }
            slotWidths.append(w)
            totalWidth += w
        }

        var hitRects: [(target: HitTarget, rect: NSRect)] = []
        let imageSize = NSSize(width: ceil(totalWidth + 2.0), height: barHeight)

        // Precompute hit rects matching the exact draw coordinates
        var hx: CGFloat = 1.0
        if settings.menuBarShowSparkline {
            let sw: CGFloat = density == .ultraCompact ? 18.0 : 22.0
            hitRects.append((.main, NSRect(x: hx, y: 0, width: sw + max(2.5, gap * 0.7), height: barHeight)))
            hx += sw + max(2.5, gap * 0.7)
        } else if showLeadingIcon {
            hitRects.append((.main, NSRect(x: hx, y: 0, width: (iconPt + 1.0) + max(2.5, gap * 0.7), height: barHeight)))
            hx += (iconPt + 1.0) + max(2.5, gap * 0.7)
        }
        for (idx, slot) in slots.enumerated() {
            if idx > 0 {
                hx += isPill ? slotGap : (sepToken.isEmpty ? slotGap : sepWidth)
            }
            let w = slotWidths[idx]
            hitRects.append((slot.hitTarget, NSRect(x: hx - 1.0, y: 0, width: w + 2.0, height: barHeight)))
            hx += w
        }

        let img = NSImage(size: imageSize, flipped: false) { _ in
            var x: CGFloat = 1.0
            let centerY = barHeight / 2.0

            // Optional leading PulseBar symbol or mini sparkline
            if settings.menuBarShowSparkline {
                let sw: CGFloat = density == .ultraCompact ? 18.0 : 22.0
                let sh: CGFloat = density == .ultraCompact ? 11.0 : 13.0
                let rect = NSRect(x: x, y: centerY - sh / 2.0, width: sw, height: sh)
                drawMiniSparkline(samples: snapshot.cpuHistory, in: rect)
                x += sw + max(2.5, gap * 0.7)
            } else if showLeadingIcon {
                if let sym = tintedSymbol("waveform.path.ecg", pointSize: iconPt, color: NSColor.white.withAlphaComponent(0.92)) {
                    let sSize = sym.size
                    sym.draw(in: NSRect(x: x, y: centerY - sSize.height / 2.0, width: sSize.width, height: sSize.height))
                }
                x += (iconPt + 1.0) + max(2.5, gap * 0.7)
            }

            for (idx, slot) in slots.enumerated() {
                if idx > 0 {
                    if isPill {
                        x += slotGap
                    } else if sepToken.isEmpty {
                        x += slotGap
                    } else {
                        let sSize = (sepToken as NSString).size(withAttributes: sepAttrs)
                        (sepToken as NSString).draw(
                            at: NSPoint(x: x + (sepWidth - sSize.width) / 2.0, y: centerY - sSize.height / 2.0 - 0.5),
                            withAttributes: sepAttrs
                        )
                        x += sepWidth
                    }
                }

                let w = slotWidths[idx]
                if isPill {
                    let pillRect = NSRect(x: x, y: centerY - pillHeight / 2.0, width: w, height: pillHeight)
                    let path = NSBezierPath(roundedRect: pillRect, xRadius: 4.5, yRadius: 4.5)
                    NSColor(srgbRed: 0.04, green: 0.07, blue: 0.12, alpha: 0.62).setFill()
                    path.fill()
                    slot.pillColor.withAlphaComponent(0.38).setFill()
                    path.fill()
                    slot.pillColor.withAlphaComponent(0.68).setStroke()
                    path.lineWidth = 0.85
                    path.stroke()
                }

                let drawAttrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor.white
                ]

                var innerX = x + pillPadX
                if slot.isNetPair {
                    let dW = measure(fixed ? slot.reserveTemplate : slot.text, attrs: textAttrs)
                    let uW = measure(fixed ? slot.upReserveTemplate : slot.upText, attrs: textAttrs)

                    if let downSym = tintedSymbol("arrow.down", pointSize: iconPt - 1.5, weight: .bold, color: colorCyan) {
                        let s = downSym.size
                        downSym.draw(in: NSRect(x: innerX, y: centerY - s.height / 2.0, width: s.width, height: s.height))
                    }
                    innerX += 9.5 + 1.0
                    drawRightAligned(slot.text, inWidth: dW, atX: innerX, centerY: centerY, attrs: drawAttrs)
                    innerX += dW + 3.0

                    if let upSym = tintedSymbol("arrow.up", pointSize: iconPt - 1.5, weight: .bold, color: colorUp) {
                        let s = upSym.size
                        upSym.draw(in: NSRect(x: innerX, y: centerY - s.height / 2.0, width: s.width, height: s.height))
                    }
                    innerX += 9.5 + 1.0
                    drawRightAligned(slot.upText, inWidth: uW, atX: innerX, centerY: centerY, attrs: drawAttrs)
                } else if let pwr = slot.batteryPower {
                    let tW = measure(fixed ? slot.reserveTemplate : slot.text, attrs: textAttrs)
                    let battW = max(18.0, iconPt * 1.85)
                    let battH = max(9.5, iconPt * 0.92)
                    let battRect = NSRect(x: innerX, y: centerY - battH / 2.0, width: battW, height: battH)
                    drawVectorBattery(power: pwr, in: battRect)
                    innerX += battW + iconTextGap + 1.0
                    drawRightAligned(slot.text, inWidth: tW, atX: innerX, centerY: centerY, attrs: drawAttrs)
                } else {
                    let tW = measure(fixed ? slot.reserveTemplate : slot.text, attrs: textAttrs)
                    if let sym = tintedSymbol(slot.iconName, pointSize: iconPt, color: slot.iconColor) {
                        let s = sym.size
                        sym.draw(in: NSRect(x: innerX + (iconPt - s.width) / 2.0, y: centerY - s.height / 2.0, width: s.width, height: s.height))
                    }
                    innerX += iconPt + iconTextGap
                    drawRightAligned(slot.text, inWidth: tW, atX: innerX, centerY: centerY, attrs: drawAttrs)
                }

                x += w
            }
            return true
        }
        img.isTemplate = false
        return RenderedBar(image: img, hitRects: hitRects)
    }

    // MARK: - Split Control Standalone Renderers

    static func renderSingleSlot(_ slotType: SplitSlotType, snapshot: SystemSnapshot, settings: AppSettings, inputLanguage: String, now: Date) -> NSImage? {
        let density = settings.menuBarDensity
        let fontSize = CGFloat(SafeArithmetic.clampFinite(settings.menuBarFontSize, min: 8.5, max: 16.0, fallback: density.fontSize))
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
        let iconPt = max(9.0, fontSize + 0.5)
        let fixed = settings.menuBarFixedSlotWidth
        let isPill = (settings.menuBarVisualTheme == .pillChips)
        let barHeight: CGFloat = max(22.0, ceil(fontSize + 9.0))
        let pillHeight: CGFloat = min(barHeight - 2.0, max(15.0, fontSize + 5.5))
        let pillPadX: CGFloat = isPill ? (fontSize <= 10.0 ? 4.5 : 6.0) : 2.0
        let iconTextGap: CGFloat = 2.5

        let slot: SlotSpec
        switch slotType {
        case .wifi: slot = makeWiFiSlot(snapshot: snapshot)
        case .language: slot = makeLanguageSlot(inputLanguage: inputLanguage)
        case .battery: slot = makeBatterySlot(power: snapshot.power)
        case .dateTime: slot = makeDateTimeSlot(now: now)
        }

        let textAttrs: [NSAttributedString.Key: Any] = [.font: font]
        let tW = ceil(((fixed ? slot.reserveTemplate : slot.text) as NSString).size(withAttributes: textAttrs).width)
        let iconW = slot.batteryPower != nil ? max(18.0, iconPt * 1.85) + 1.0 : iconPt
        let totalW = pillPadX * 2 + iconW + iconTextGap + tW

        let img = NSImage(size: NSSize(width: ceil(totalW + 2.0), height: barHeight), flipped: false) { _ in
            let centerY = barHeight / 2.0
            let startX: CGFloat = 1.0
            if isPill {
                let pillRect = NSRect(x: startX, y: centerY - pillHeight / 2.0, width: totalW, height: pillHeight)
                let path = NSBezierPath(roundedRect: pillRect, xRadius: 4.5, yRadius: 4.5)
                NSColor(srgbRed: 0.04, green: 0.07, blue: 0.12, alpha: 0.62).setFill()
                path.fill()
                slot.pillColor.withAlphaComponent(0.38).setFill()
                path.fill()
                slot.pillColor.withAlphaComponent(0.68).setStroke()
                path.lineWidth = 0.85
                path.stroke()
            }

            var innerX = startX + pillPadX
            if let pwr = slot.batteryPower {
                let battW = max(18.0, iconPt * 1.85)
                let battH = max(9.5, iconPt * 0.92)
                drawVectorBattery(power: pwr, in: NSRect(x: innerX, y: centerY - battH / 2.0, width: battW, height: battH))
                innerX += battW + 1.0 + iconTextGap
            } else {
                if let sym = tintedSymbol(slot.iconName, pointSize: iconPt, color: slot.iconColor) {
                    let s = sym.size
                    sym.draw(in: NSRect(x: innerX + (iconPt - s.width) / 2.0, y: centerY - s.height / 2.0, width: s.width, height: s.height))
                }
                innerX += iconPt + iconTextGap
            }

            let drawAttrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.white
            ]
            drawRightAligned(slot.text, inWidth: tW, atX: innerX, centerY: centerY, attrs: drawAttrs)
            return true
        }
        img.isTemplate = false
        return img
    }

    enum SplitSlotType {
        case wifi
        case language
        case battery
        case dateTime
    }

    private static func makeWiFiSlot(snapshot: SystemSnapshot) -> SlotSpec {
        let rssi = snapshot.network.rssiDBm
        let connected = snapshot.network.localIPv4 != "—"
        let iconName: String
        let col: NSColor
        let text: String
        if rssi != 0 {
            let quality = wifiSignalPercent(rssiDBm: rssi)
            iconName = rssi < -78 ? "wifi.exclamationmark" : "wifi"
            col = rssi > -65 ? colorGreen : (rssi >= -78 ? colorAmber : colorRed)
            text = "\(quality)%"
        } else if connected {
            iconName = "wifi"
            col = colorGreen
            text = "ON"
        } else {
            iconName = "wifi.slash"
            col = colorMuted
            text = "OFF"
        }
        return SlotSpec(
            iconName: iconName,
            iconColor: col,
            text: text,
            reserveTemplate: "100%",
            pillColor: col,
            isNetPair: false,
            upText: "",
            upReserveTemplate: "",
            hitTarget: .wifi
        )
    }

    private static func makeBatterySlot(power: PowerMetrics, activePowerMode: BatteryPowerMode = .auto) -> SlotSpec {
        let modePillColor: NSColor? = {
            switch activePowerMode {
            case .saver: return colorAmber
            case .high: return colorRed
            case .auto: return nil
            }
        }()

        if power.hasBattery {
            let pct = power.batteryPercent
            let isPluggedFull = power.isExternalPowerConnected && !power.isCharging && pct >= 99
            let iconCol: NSColor = isPluggedFull
                ? colorCyan
                : (power.isCharging ? colorGreen : (pct <= 15 ? colorRed : (pct < 40 ? colorAmber : colorGreen)))
            return SlotSpec(
                iconName: "battery.100percent",
                iconColor: iconCol,
                text: "\(pct)%",
                reserveTemplate: "100%",
                pillColor: modePillColor ?? iconCol,
                isNetPair: false,
                upText: "",
                upReserveTemplate: "",
                batteryPower: power,
                hitTarget: .battery
            )
        } else {
            return SlotSpec(
                iconName: "powerplug.fill",
                iconColor: colorCyan,
                text: "AC",
                reserveTemplate: "100%",
                pillColor: modePillColor ?? colorCyan,
                isNetPair: false,
                upText: "",
                upReserveTemplate: "",
                batteryPower: power,
                hitTarget: .battery
            )
        }
    }

    private static func makeLanguageSlot(inputLanguage: String) -> SlotSpec {
        let lang = inputLanguage.isEmpty ? "EN" : inputLanguage
        return SlotSpec(
            iconName: "globe",
            iconColor: colorCyan,
            text: lang,
            reserveTemplate: "WW",
            pillColor: colorCyan,
            isNetPair: false,
            upText: "",
            upReserveTemplate: "",
            hitTarget: .language
        )
    }

    private static func makeDateTimeSlot(now: Date) -> SlotSpec {
        SlotSpec(
            iconName: "clock",
            iconColor: NSColor.white.withAlphaComponent(0.90),
            text: formatDateTime(now),
            reserveTemplate: "28 Dec 23:59",
            pillColor: colorCyan,
            isNetPair: false,
            upText: "",
            upReserveTemplate: "",
            hitTarget: .dateTime
        )
    }

    /// Draws a crisp proportional vector battery icon with exact fill level (0–100%),
    /// color tier, charging lightning bolt, plugged-in indicator, or desktop AC plug.
    static func drawVectorBattery(power: PowerMetrics, in rect: NSRect) {
        if !power.hasBattery {
            if let plug = tintedSymbol("powerplug.fill", pointSize: rect.height * 0.95, color: colorCyan) {
                let s = plug.size
                plug.draw(in: NSRect(x: rect.midX - s.width / 2.0, y: rect.midY - s.height / 2.0, width: s.width, height: s.height))
            }
            return
        }

        let pct = min(100, max(0, power.batteryPercent))
        let isPluggedFull = power.isExternalPowerConnected && !power.isCharging && pct >= 99
        let fillColor: NSColor = isPluggedFull
            ? colorCyan
            : (power.isCharging ? colorGreen : (pct <= 15 ? colorRed : (pct < 40 ? colorAmber : colorGreen)))

        let capW: CGFloat = 1.8
        let capGap: CGFloat = 0.8
        let bodyRect = NSRect(x: rect.minX + 0.5, y: rect.minY + 0.5, width: rect.width - capW - capGap - 1.0, height: rect.height - 1.0)
        let bodyPath = NSBezierPath(roundedRect: bodyRect, xRadius: 2.3, yRadius: 2.3)

        NSColor.white.withAlphaComponent(0.72).setStroke()
        bodyPath.lineWidth = 1.05
        bodyPath.stroke()

        // Positive terminal cap
        let capH = bodyRect.height * 0.42
        let capRect = NSRect(x: bodyRect.maxX + capGap, y: bodyRect.midY - capH / 2.0, width: capW - 0.3, height: capH)
        let capPath = NSBezierPath(roundedRect: capRect, xRadius: 0.9, yRadius: 0.9)
        NSColor.white.withAlphaComponent(0.55).setFill()
        capPath.fill()

        // Proportional fill bar
        let pad: CGFloat = 1.7
        let maxFillW = max(1.0, bodyRect.width - pad * 2.0)
        let fillW = max(pct > 0 ? 1.5 : 0.0, maxFillW * CGFloat(pct) / 100.0)
        if fillW > 0 {
            let fillRect = NSRect(x: bodyRect.minX + pad, y: bodyRect.minY + pad, width: fillW, height: bodyRect.height - pad * 2.0)
            let fillPath = NSBezierPath(roundedRect: fillRect, xRadius: 1.1, yRadius: 1.1)
            fillColor.setFill()
            fillPath.fill()
        }

        // Overlay lightning bolt when charging, or subtle dot when plugged in at 100%
        if power.isCharging {
            let bolt = NSBezierPath()
            let cx = bodyRect.midX
            let cy = bodyRect.midY
            let bw = bodyRect.width * 0.20
            let bh = bodyRect.height * 0.72
            bolt.move(to: NSPoint(x: cx + bw * 0.25, y: cy + bh * 0.55))
            bolt.line(to: NSPoint(x: cx - bw * 0.95, y: cy - bh * 0.05))
            bolt.line(to: NSPoint(x: cx + bw * 0.05, y: cy - bh * 0.05))
            bolt.line(to: NSPoint(x: cx - bw * 0.25, y: cy - bh * 0.55))
            bolt.line(to: NSPoint(x: cx + bw * 0.95, y: cy + bh * 0.05))
            bolt.line(to: NSPoint(x: cx - bw * 0.05, y: cy + bh * 0.05))
            bolt.close()
            NSColor(srgbRed: 0.04, green: 0.07, blue: 0.13, alpha: 1.0).setFill()
            bolt.fill()
            NSColor.white.withAlphaComponent(0.95).setStroke()
            bolt.lineWidth = 0.55
            bolt.stroke()
        } else if isPluggedFull {
            let dotR: CGFloat = 1.6
            let dotRect = NSRect(x: bodyRect.midX - dotR, y: bodyRect.midY - dotR, width: dotR * 2, height: dotR * 2)
            let dot = NSBezierPath(ovalIn: dotRect)
            NSColor(srgbRed: 0.04, green: 0.07, blue: 0.13, alpha: 1.0).setFill()
            dot.fill()
            NSColor.white.withAlphaComponent(0.85).setStroke()
            dot.lineWidth = 0.65
            dot.stroke()
        }
    }

    private static func buildSlots(
        snapshot: SystemSnapshot,
        settings: AppSettings,
        inputLanguage: String,
        now: Date,
        includeSplitControls: Bool,
        activePowerMode: BatteryPowerMode = .auto
    ) -> [SlotSpec] {
        var list: [SlotSpec] = []
        for kind in settings.orderedMenuBarItems {
            switch kind {
            case .cpu:
                guard settings.menuBarShowCPU else { continue }
                let pct = Int(snapshot.cpu.totalPercent.rounded())
                let col = levelColor(percent: Double(pct))
                list.append(SlotSpec(
                    iconName: "cpu",
                    iconColor: col,
                    text: "\(pct)%",
                    reserveTemplate: "100%",
                    pillColor: col,
                    isNetPair: false,
                    upText: "",
                    upReserveTemplate: ""
                ))
            case .gpu:
                guard settings.menuBarShowGPU else { continue }
                let pct = Int(snapshot.gpu.utilizationPercent.rounded())
                let col = levelColor(percent: Double(pct))
                list.append(SlotSpec(
                    iconName: "display",
                    iconColor: col,
                    text: "\(pct)%",
                    reserveTemplate: "100%",
                    pillColor: col,
                    isNetPair: false,
                    upText: "",
                    upReserveTemplate: ""
                ))
            case .temp:
                guard settings.menuBarShowTemp else { continue }
                let col = tempColor(celsius: snapshot.cpu.temperatureC)
                let txt = settings.temperatureUnit.format(snapshot.cpu.temperatureC)
                list.append(SlotSpec(
                    iconName: "thermometer.medium",
                    iconColor: col,
                    text: txt,
                    reserveTemplate: "99°C",
                    pillColor: col,
                    isNetPair: false,
                    upText: "",
                    upReserveTemplate: ""
                ))
            case .ram:
                guard settings.menuBarShowRAM else { continue }
                let pct = Int(snapshot.memory.usedPercent.rounded())
                let col = levelColor(percent: Double(pct))
                list.append(SlotSpec(
                    iconName: "memorychip",
                    iconColor: col,
                    text: "\(pct)%",
                    reserveTemplate: "100%",
                    pillColor: col,
                    isNetPair: false,
                    upText: "",
                    upReserveTemplate: ""
                ))
            case .net:
                guard settings.menuBarShowNet else { continue }
                let down = compactSpeed(snapshot.network.downloadBytesPerSec)
                let up = compactSpeed(snapshot.network.uploadBytesPerSec)
                list.append(SlotSpec(
                    iconName: "arrow.down",
                    iconColor: colorCyan,
                    text: down,
                    reserveTemplate: "999K",
                    pillColor: colorCyan,
                    isNetPair: true,
                    upText: up,
                    upReserveTemplate: "999K"
                ))
            case .wifi:
                guard includeSplitControls && settings.menuBarShowWiFi else { continue }
                list.append(makeWiFiSlot(snapshot: snapshot))
            case .power:
                guard settings.menuBarShowPower else { continue }
                let w = snapshot.power.currentUseWatts
                let col = powerColor(watts: w)
                list.append(SlotSpec(
                    iconName: "bolt.fill",
                    iconColor: col,
                    text: String(format: "%.0fW", w),
                    reserveTemplate: "99W",
                    pillColor: col,
                    isNetPair: false,
                    upText: "",
                    upReserveTemplate: ""
                ))
            case .battery:
                guard includeSplitControls && settings.menuBarShowBattery else { continue }
                list.append(makeBatterySlot(power: snapshot.power, activePowerMode: activePowerMode))
            case .language:
                guard includeSplitControls && settings.menuBarShowLanguage else { continue }
                list.append(makeLanguageSlot(inputLanguage: inputLanguage))
            case .dateTime:
                guard includeSplitControls && settings.menuBarShowDateTime else { continue }
                list.append(makeDateTimeSlot(now: now))
            }
        }
        return list
    }

    private static func drawRightAligned(_ text: String, inWidth width: CGFloat, atX x: CGFloat, centerY: CGFloat, attrs: [NSAttributedString.Key: Any]) {
        let size = (text as NSString).size(withAttributes: attrs)
        let drawX = x + max(0, width - size.width)
        let drawY = centerY - size.height / 2.0
        (text as NSString).draw(at: NSPoint(x: drawX, y: drawY), withAttributes: attrs)
    }

    private static var symbolCache: [String: NSImage] = [:]
    private static let maxCachedSymbols = 48

    static func purgeSymbolCache() {
        symbolCache.removeAll(keepingCapacity: false)
    }

    private static func tintedSymbol(_ name: String, pointSize: CGFloat, weight: NSFont.Weight = .semibold, color: NSColor) -> NSImage? {
        let roundedPt = (pointSize * 2.0).rounded() / 2.0
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        (color.usingColorSpace(.sRGB) ?? color).getRed(&r, green: &g, blue: &b, alpha: &a)
        let key = "\(name)|\(roundedPt)|\(weight.rawValue)|\(Int(r * 255)):\(Int(g * 255)):\(Int(b * 255)):\(Int(a * 255))"
        if let cached = symbolCache[key] {
            return cached
        }
        let cfg = NSImage.SymbolConfiguration(pointSize: roundedPt, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        guard let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else {
            return nil
        }
        img.isTemplate = false
        if symbolCache.count >= maxCachedSymbols {
            symbolCache.removeAll(keepingCapacity: false)
        }
        symbolCache[key] = img
        return img
    }

    private static func drawMiniSparkline(samples: [Float], in rect: NSRect) {
        NSColor.white.withAlphaComponent(0.30).setStroke()
        let border = NSBezierPath(roundedRect: rect.insetBy(dx: 0.4, dy: 0.4), xRadius: 2, yRadius: 2)
        border.lineWidth = 0.7
        border.stroke()
        guard samples.count >= 2 else { return }
        let recent = Array(samples.suffix(14))
        let path = NSBezierPath()
        let stepX = (rect.width - 2.5) / CGFloat(max(1, recent.count - 1))
        for (idx, val) in recent.enumerated() {
            let norm = CGFloat(min(100, max(0, val)) / 100.0)
            let px = rect.minX + 1.25 + CGFloat(idx) * stepX
            let py = rect.minY + 1.5 + norm * (rect.height - 3.0)
            if idx == 0 { path.move(to: NSPoint(x: px, y: py)) } else { path.line(to: NSPoint(x: px, y: py)) }
        }
        colorCyan.setStroke()
        path.lineWidth = 1.2
        path.stroke()
    }

    private static func levelColor(percent: Double) -> NSColor {
        if percent >= 80 { return colorRed }
        if percent >= 50 { return colorAmber }
        return colorGreen
    }

    private static func powerColor(watts: Double) -> NSColor {
        if watts >= 55 { return colorRed }
        if watts >= 30 { return colorAmber }
        return colorCyan
    }

    private static func tempColor(celsius: Double) -> NSColor {
        if celsius >= 80 { return colorRed }
        if celsius >= 55 { return colorAmber }
        return colorCyan
    }

    private static func compactSpeed(_ bytesPerSec: Double) -> String {
        let safe = max(0, bytesPerSec.isFinite ? bytesPerSec : 0)
        if safe >= 100_000_000 { return String(format: "%.0fM", safe / 1_000_000.0) }
        if safe >= 1_000_000 { return String(format: "%.1fM", safe / 1_000_000.0) }
        if safe >= 1_000 { return String(format: "%.0fK", safe / 1_000.0) }
        return "0K"
    }
}
