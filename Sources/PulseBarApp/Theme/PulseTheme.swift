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

/// Exact dark-mode macOS Sequoia color & geometry tokens translated from Stitch `DESIGN.md`.
public enum PulseTheme {
    public static let background = Color(red: 0x10 / 255.0, green: 0x13 / 255.0, blue: 0x1B / 255.0)
    public static let surfaceLowest = Color(red: 0x0B / 255.0, green: 0x0E / 255.0, blue: 0x15 / 255.0)
    public static let surfaceLow = Color(red: 0x18 / 255.0, green: 0x1C / 255.0, blue: 0x23 / 255.0)
    public static let surface = Color(red: 0x1C / 255.0, green: 0x20 / 255.0, blue: 0x27 / 255.0)
    public static let surfaceHigh = Color(red: 0x26 / 255.0, green: 0x2A / 255.0, blue: 0x32 / 255.0)
    public static let surfaceHighest = Color(red: 0x31 / 255.0, green: 0x35 / 255.0, blue: 0x3D / 255.0)

    public static let border = Color(red: 0x41 / 255.0, green: 0x47 / 255.0, blue: 0x54 / 255.0).opacity(0.55)
    public static let textPrimary = Color(red: 0xE0 / 255.0, green: 0xE2 / 255.0, blue: 0xED / 255.0)
    public static let textSecondary = Color(red: 0xC0 / 255.0, green: 0xC6 / 255.0, blue: 0xD6 / 255.0)
    public static let textMuted = Color(red: 0x8B / 255.0, green: 0x91 / 255.0, blue: 0xA0 / 255.0)

    public static let accentBlue = Color(red: 0x0D / 255.0, green: 0x86 / 255.0, blue: 0xFF / 255.0)
    public static let accentCyan = Color(red: 0x64 / 255.0, green: 0xD2 / 255.0, blue: 0xFF / 255.0)
    public static let accentGreen = Color(red: 0x30 / 255.0, green: 0xD1 / 255.0, blue: 0x58 / 255.0)
    public static let accentAmber = Color(red: 0xFF / 255.0, green: 0x9F / 255.0, blue: 0x0A / 255.0)
    public static let accentPurple = Color(red: 0xBF / 255.0, green: 0x5A / 255.0, blue: 0xF2 / 255.0)
    public static let accentRed = Color(red: 0xFF / 255.0, green: 0x45 / 255.0, blue: 0x3A / 255.0)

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
