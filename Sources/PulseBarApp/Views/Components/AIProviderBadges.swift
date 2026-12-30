import SwiftUI
import AppKit
import PulseBarCore

public enum AIProviderKind: String, Sendable {
    case claude
    case agy
    case ollama

    var candidateAppPaths: [String] {
        let homeApps = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
        switch self {
        case .agy:
            return [
                "/Applications/Antigravity.app",
                "\(homeApps)/Antigravity.app"
            ]
        case .claude:
            return [
                "/Applications/Claude.app",
                "\(homeApps)/Claude.app"
            ]
        case .ollama:
            return [
                "/Applications/Ollama.app",
                "\(homeApps)/Ollama.app"
            ]
        }
    }
}

/// Resolves real installed macOS `.app` icons first (zero bundled bloat), with crisp vector fallbacks.
public struct AIProviderLogo: View {
    public let kind: AIProviderKind
    public var size: CGFloat = 20

    public init(_ kind: AIProviderKind, size: CGFloat = 20) {
        self.kind = kind
        self.size = size
    }

    public var body: some View {
        if let realIcon = AppIconCache.shared.icon(forBundlePath: resolvedBundlePath()) {
            Image(nsImage: realIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
        } else {
            fallbackBadge
        }
    }

    private func resolvedBundlePath() -> String? {
        let fm = FileManager.default
        return kind.candidateAppPaths.first { fm.fileExists(atPath: $0) }
    }

    private var fallbackBadge: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(backgroundGradient)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 1)
                )

            switch kind {
            case .claude:
                Image(systemName: "sun.max.fill")
                    .font(.system(size: size * 0.56, weight: .bold))
                    .foregroundStyle(Color(red: 1.0, green: 0.94, blue: 0.90))
            case .agy:
                Image(systemName: "triangle.fill")
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(Color.white)
                    .offset(y: -size * 0.03)
            case .ollama:
                Image(systemName: "cpu.fill")
                    .font(.system(size: size * 0.52, weight: .semibold))
                    .foregroundStyle(Color(red: 0.86, green: 1.0, blue: 0.93))
            }
        }
        .frame(width: size, height: size)
    }

    private var backgroundGradient: LinearGradient {
        switch kind {
        case .claude:
            return LinearGradient(
                colors: [Color(red: 0.88, green: 0.49, blue: 0.34), Color(red: 0.72, green: 0.33, blue: 0.20)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .agy:
            return LinearGradient(
                colors: [Color(red: 0.31, green: 0.56, blue: 0.97), Color(red: 0.60, green: 0.36, blue: 0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .ollama:
            return LinearGradient(
                colors: [Color(red: 0.12, green: 0.46, blue: 0.38), Color(red: 0.08, green: 0.28, blue: 0.24)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var borderColor: Color {
        switch kind {
        case .claude: return Color(red: 0.98, green: 0.68, blue: 0.55).opacity(0.45)
        case .agy: return Color(red: 0.68, green: 0.72, blue: 1.0).opacity(0.45)
        case .ollama: return PulseTheme.accentGreen.opacity(0.45)
        }
    }
}

public enum AIResetFormatter {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM, HH:mm"
        return f
    }()

    public static func format(_ date: Date?) -> String {
        guard let date else { return "—" }
        return formatter.string(from: date)
    }

    public static func formatShortCount(_ count: Int) -> String {
        if count >= 1_000_000 { return String(format: "%.1fM", Double(count) / 1_000_000.0) }
        if count >= 1_000 { return String(format: "%.1fK", Double(count) / 1_000.0) }
        return "\(count)"
    }
}

public struct QuotaLimitBarView: View {
    public let title: String
    public let window: QuotaWindowStats
    public let tint: Color
    public var compact: Bool = false

    public init(title: String, window: QuotaWindowStats, tint: Color, compact: Bool = false) {
        self.title = title
        self.window = window
        self.tint = tint
        self.compact = compact
    }

    public var body: some View {
        let isExact = (window.exactRemainingPercent != nil)
        let displayPercent = isExact ? window.remainingPercent : window.usedPercent
        let barColor: Color = {
            if isExact {
                if displayPercent <= 15 { return PulseTheme.accentRed }
                if displayPercent <= 35 { return PulseTheme.accentAmber }
                return tint
            }
            if displayPercent >= 90 { return PulseTheme.accentRed }
            if displayPercent >= 75 { return PulseTheme.accentAmber }
            return tint
        }()

        VStack(alignment: .leading, spacing: compact ? 2.5 : 3.5) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.system(size: compact ? 10.5 : 11, weight: .medium))
                    .foregroundStyle(PulseTheme.textSecondary)
                Spacer(minLength: 4)
                if isExact {
                    Text("\(Int(displayPercent.rounded()))% left")
                        .font(.system(size: compact ? 10.5 : 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(barColor)
                } else {
                    Text("\(AIResetFormatter.formatShortCount(window.used))/\(AIResetFormatter.formatShortCount(window.limit))")
                        .font(.system(size: compact ? 10 : 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(PulseTheme.textMuted)
                    Text("\(Int(displayPercent.rounded()))%")
                        .font(.system(size: compact ? 10.5 : 11, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(barColor)
                }
            }

            GeometryReader { geo in
                let w = geo.size.width * CGFloat(min(100, max(0, displayPercent)) / 100.0)
                ZStack(alignment: .leading) {
                    Capsule().fill(PulseTheme.surfaceHighest)
                    Capsule().fill(barColor).frame(width: w)
                }
            }
            .frame(height: compact ? 4.5 : 6)

            HStack(spacing: 4) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: compact ? 8.5 : 9))
                    .foregroundStyle(PulseTheme.textMuted)
                Text(window.resetAt != nil ? "Reset \(AIResetFormatter.format(window.resetAt))" : "No active reset")
                    .font(.system(size: compact ? 9.5 : 10, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textMuted)
                    .lineLimit(1)
            }
        }
    }
}
