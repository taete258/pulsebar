import SwiftUI
import PulseBarCore

public struct PulseCard<Content: View>: View {
    private let isInteractive: Bool
    private let action: (() -> Void)?
    private let fillsHeight: Bool
    private let content: Content

    @LocalState private var isHovering = false

    public init(
        action: (() -> Void)? = nil,
        fillsHeight: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.isInteractive = (action != nil)
        self.action = action
        self.fillsHeight = fillsHeight
        self.content = content()
    }

    public var body: some View {
        Group {
            if let action {
                Button(action: action) {
                    cardBody
                }
                .buttonStyle(.plain)
            } else {
                cardBody
            }
        }
        .onHover { hovering in
            if isInteractive {
                isHovering = hovering
            }
        }
    }

    private var cardBody: some View {
        content
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: fillsHeight ? .infinity : nil, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(PulseTheme.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        isHovering ? PulseTheme.accentBlue.opacity(0.65) : .clear,
                        lineWidth: 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

public struct ProcessIconRow: View {
    public let entry: ProcessEntry
    public let trailingText: String

    public init(entry: ProcessEntry, trailingText: String) {
        self.entry = entry
        self.trailingText = trailingText
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: AppIconCache.shared.icon(for: entry))
                .resizable()
                .interpolation(.high)
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))

            Text(entry.name)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(PulseTheme.textPrimary)
                .lineLimit(1)

            Spacer(minLength: 6)

            Text(trailingText)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textSecondary)
        }
        .padding(.vertical, 3)
    }
}

public struct StatusPill: View {
    public let text: String
    public let color: Color
    public let showDot: Bool

    public init(_ text: String, color: Color = PulseTheme.accentGreen, showDot: Bool = true) {
        self.text = text
        self.color = color
        self.showDot = showDot
    }

    public var body: some View {
        HStack(spacing: 5) {
            if showDot {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
            }
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(color.opacity(0.15)))
        .overlay(Capsule().strokeBorder(color.opacity(0.32), lineWidth: 1))
    }
}
