import SwiftUI
import PulseBarCore

public struct PopoverRootView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    let onOpenDashboard: () -> Void
    let onOpenCustomizer: () -> Void
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    public var body: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 8) {
                    if let module = coordinator.activeDetailModule {
                        DetailContainerView(
                            coordinator: coordinator,
                            selectedModule: module,
                            onBack: { coordinator.activeDetailModule = nil },
                            onSelectModule: { coordinator.activeDetailModule = $0 },
                            onOpenDashboard: onOpenDashboard
                        )
                    } else {
                        HealthHeader(snapshot: coordinator.snapshot)
                            .padding(.horizontal, 4)
                        if coordinator.settings.popoverViewMode == .bentoGrid {
                            BentoOverviewView(
                                coordinator: coordinator,
                                onSelectModule: { coordinator.activeDetailModule = $0 }
                            )
                        } else {
                            CompactListOverviewView(
                                coordinator: coordinator,
                                onSelectModule: { coordinator.activeDetailModule = $0 }
                            )
                        }
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)

            popoverFooter
        }
        .padding(12)
        .frame(width: 440)
        .background(PulseTheme.surfaceLow)
    }

    private var popoverFooter: some View {
        HStack(spacing: 2) {
            footerButton("Open Dashboard", action: onOpenDashboard) {
                HStack(spacing: 7) {
                    Text("Open Dashboard")
                    Text("⌘E").foregroundStyle(PulseTheme.textMuted)
                }
            }
            Spacer(minLength: 4)
            footerButton("Customize", action: onOpenCustomizer) { Text("Customize") }
            footerButton("Settings (⌘,)", action: onOpenSettings) { Image(systemName: "gearshape").foregroundStyle(PulseTheme.textMuted) }
            footerButton("Quit PulseBar", action: onQuit) { Image(systemName: "power").foregroundStyle(PulseTheme.textMuted) }
        }
        .padding(.top, 4)
        .overlay(alignment: .top) {
            Rectangle().fill(PulseTheme.border).frame(height: 1)
        }
    }

    private func footerButton<Label: View>(_ help: String, action: @escaping () -> Void, @ViewBuilder label: () -> Label) -> some View {
        Button(action: action) {
            label()
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(PulseTheme.textPrimary)
                .padding(.horizontal, 8)
                .frame(minWidth: 32, minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Sizes a scrolling view to its content, up to a limit. A plain max height would let the popover collapse the scroll view.
struct CappedHeightLayout: Layout {
    let maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.first?.sizeThatFits(.unspecified) ?? .zero
        return CGSize(width: ideal.width, height: min(ideal.height, maxHeight))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
