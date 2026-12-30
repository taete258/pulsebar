import SwiftUI
import PulseBarCore

public struct PopoverRootView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    let onOpenDashboard: () -> Void
    let onOpenCustomizer: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    public var body: some View {
        VStack(spacing: 10) {
            if let module = coordinator.activeDetailModule {
                DetailContainerView(
                    coordinator: coordinator,
                    selectedModule: module,
                    onBack: { coordinator.activeDetailModule = nil },
                    onSelectModule: { coordinator.activeDetailModule = $0 },
                    onOpenDashboard: onOpenDashboard
                )
            } else {
                popoverHeader
                if coordinator.settings.popoverViewMode == .bentoGrid {
                    BentoOverviewView(
                        coordinator: coordinator,
                        onSelectModule: { coordinator.activeDetailModule = $0 },
                        onOpenDashboard: onOpenDashboard
                    )
                } else {
                    CompactListOverviewView(
                        coordinator: coordinator,
                        onSelectModule: { coordinator.activeDetailModule = $0 }
                    )
                }
            }

            popoverFooter
        }
        .padding(12)
        .frame(width: 440)
        .background(PulseTheme.surfaceLow)
        .preferredColorScheme(.dark)
    }

    private var popoverHeader: some View {
        let snap = coordinator.snapshot
        let thermalColor: Color = {
            switch snap.power.thermalStateLabel {
            case "Normal": return PulseTheme.accentGreen
            case "Warm": return PulseTheme.accentAmber
            default: return PulseTheme.accentRed
            }
        }()

        return HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(snap.chipName)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(PulseTheme.textPrimary)
                        .lineLimit(1)
                    StatusPill(snap.power.thermalStateLabel, color: thermalColor)
                }
                Text("\(PulseTheme.formatUptime(snap.uptimeSeconds)) · \(snap.osVersionString)")
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(PulseTheme.textSecondary)
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                headerIconButton(symbol: "slider.horizontal.3", help: "Customize Widgets", action: onOpenCustomizer)
                headerIconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Open Full Dashboard (⌘E)", action: onOpenDashboard)
            }
        }
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            Rectangle().fill(PulseTheme.border).frame(height: 1)
        }
    }

    private var popoverFooter: some View {
        HStack(spacing: 6) {
            Button(action: onOpenDashboard) {
                Text("Open Dashboard ⌘E")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Color.black.opacity(0.9))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PulseTheme.accentBlue))
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            footerSecondaryButton("Customize", action: onOpenCustomizer)
            footerSecondaryButton("Settings ⌘,", action: onOpenSettings)
            headerIconButton(symbol: "power", help: "Quit PulseBar", action: onQuit)
        }
        .padding(.top, 6)
        .overlay(alignment: .top) {
            Rectangle().fill(PulseTheme.border).frame(height: 1)
        }
    }

    private func headerIconButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(PulseTheme.textSecondary)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PulseTheme.surfaceHigh))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(PulseTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func footerSecondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(PulseTheme.textPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(PulseTheme.surfaceHigh))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(PulseTheme.border, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}
