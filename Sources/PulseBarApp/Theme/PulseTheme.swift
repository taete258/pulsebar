import AppKit
import SwiftUI
import PulseBarCore

/// CommandLineTools-compatible SwiftUI `DynamicProperty` state wrapper (avoids requiring Xcode's external `SwiftUIMacros` plugin).
@MainActor
@propertyWrapper
public struct LocalState<Value>: DynamicProperty {
    private final class StorageBox: ObservableObject {
        @Published var value: Value
        init(_ value: Value) { self.value = value }
    }

    @StateObject private var box: StorageBox

    public init(wrappedValue: Value) {
        self._box = StateObject(wrappedValue: StorageBox(wrappedValue))
    }

    public var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    public var projectedValue: Binding<Value> {
        Binding(get: { box.value }, set: { box.value = $0 })
    }
}

/// Colors and formatting shared by every view. Colors follow the light or dark appearance of the view they are drawn in.
public enum PulseTheme {
    private static func color(light: UInt32, dark: UInt32) -> Color {
        func rgb(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let (light, dark) = (rgb(light), rgb(dark))
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light })
    }

    public static let surfaceLowest = color(light: 0xE2E5EA, dark: 0x101215)
    public static let surfaceLow = color(light: 0xECEEF1, dark: 0x15171B)
    public static let surface = color(light: 0xFFFFFF, dark: 0x212429)
    public static let surfaceHigh = color(light: 0xF1F3F5, dark: 0x2B2F36)
    public static let surfaceHighest = color(light: 0xE3E6EA, dark: 0x363A41)

    public static let border = color(light: 0xD3D7DD, dark: 0x33373D)
    public static let textPrimary = color(light: 0x16181C, dark: 0xF1F2F4)
    public static let textSecondary = color(light: 0x434952, dark: 0xC4C9D2)
    public static let textMuted = color(light: 0x5B616B, dark: 0xA9AFB9)

    public static let accentBlue = color(light: 0x1F6FE0, dark: 0x4F9BFF)
    public static let accentCyan = color(light: 0x0A7FA8, dark: 0x5CCDF5)
    public static let accentGreen = color(light: 0x1A8549, dark: 0x3FD08A)
    public static let accentAmber = color(light: 0x9A5B00, dark: 0xFFB057)
    public static let accentPurple = color(light: 0x8A45D6, dark: 0xB98AFF)
    public static let accentPink = color(light: 0xC9559F, dark: 0xF08FCB)
    public static let accentIndigo = color(light: 0x4B50C8, dark: 0x7A80F0)
    public static let accentClay = color(light: 0xC8603A, dark: 0xE8875F)
    public static let accentRed = color(light: 0xC42B22, dark: 0xFF7A70)

    public static func coreLevelColor(_ name: String) -> Color {
        switch name {
        case "Super": return accentPurple
        case "Efficiency": return accentCyan
        default: return accentBlue
        }
    }

    public static func formatGB(_ bytes: UInt64, decimals: Int = 1) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        return String(format: "%.\(decimals)f GB", gb)
    }

    public static func formatShortBytes(_ bytes: UInt64) -> String {
        let gb = Double(bytes) / 1_073_741_824.0
        if gb >= 1.0 {
            return String(format: "%.1fG", gb)
        }
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.0fM", mb)
    }

    public static func formatMemory(_ bytes: UInt64) -> String {
        bytes >= 1_073_741_824 ? formatGB(bytes) : "\(bytes / 1_048_576) MB"
    }

    public static func formatUptime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let mins = (total % 3_600) / 60
        if days > 0 {
            return "Uptime \(days)d \(hours)h \(mins)m"
        }
        return "Uptime \(hours)h \(mins)m"
    }

    public static func formatChargeWatts(_ watts: Double) -> String {
        if abs(watts) < 0.05 {
            return "0.0 W"
        }
        return watts > 0 ? String(format: "+%.1f W", watts) : String(format: "%.1f W", watts)
    }

    public static func formatShortChargeWatts(_ watts: Double) -> String {
        if abs(watts) < 0.05 {
            return "0.0W"
        }
        return watts > 0 ? String(format: "+%.1fW", watts) : String(format: "%.1fW", watts)
    }

    public static func formatMoney(_ amount: Double, symbol: String) -> String {
        let safe = max(0, amount.isFinite ? amount : 0)
        return String(format: "%@%.2f", symbol, safe)
    }
}
