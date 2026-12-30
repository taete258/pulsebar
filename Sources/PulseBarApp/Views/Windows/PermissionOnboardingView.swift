import SwiftUI
import PulseBarCore

public struct PermissionOnboardingView: View {
    @ObservedObject var coordinator: TelemetryCoordinator
    @ObservedObject private var permissions = PermissionManager.shared
    var onDismiss: () -> Void

    public init(coordinator: TelemetryCoordinator, onDismiss: @escaping () -> Void) {
        self.coordinator = coordinator
        self.onDismiss = onDismiss
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(PulseTheme.accentBlue.opacity(0.2))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(PulseTheme.accentBlue.opacity(0.45), lineWidth: 1))
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(PulseTheme.accentBlue)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 3) {
                    Text("Welcome to PulseBar")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(PulseTheme.textPrimary)
                    Text("All permissions below are optional and stay 100% local on your Mac.")
                        .font(.system(size: 12))
                        .foregroundStyle(PulseTheme.textSecondary)
                }
            }

            Divider().overlay(PulseTheme.border)

            VStack(spacing: 10) {
                permissionRow(
                    icon: "calendar",
                    color: PulseTheme.accentBlue,
                    title: "Calendars (EventKit)",
                    subtitle: "Show today's events in the Date & Time popover.",
                    granted: permissions.calendarAuthorized,
                    buttonTitle: "Allow"
                ) {
                    permissions.requestCalendarAccess()
                }

                permissionRow(
                    icon: "wifi",
                    color: PulseTheme.accentGreen,
                    title: "Location Services (Wi-Fi SSID)",
                    subtitle: "Required by macOS to read current & nearby Wi-Fi names.",
                    granted: permissions.locationAuthorized,
                    buttonTitle: "Allow"
                ) {
                    permissions.requestLocationAccess()
                }

                permissionRow(
                    icon: "bell.badge",
                    color: PulseTheme.accentAmber,
                    title: "Accessibility (Notification Center)",
                    subtitle: "Lets clicking Date & Time open the real macOS Notification Center.",
                    granted: permissions.accessibilityTrusted,
                    buttonTitle: "Grant"
                ) {
                    permissions.requestAccessibilityAccess()
                }

                permissionRow(
                    icon: "power.circle",
                    color: PulseTheme.accentCyan,
                    title: "Launch at Login",
                    subtitle: "Automatically start PulseBar in the menu bar when you sign in.",
                    granted: permissions.launchAtLoginEnabled,
                    buttonTitle: "Enable"
                ) {
                    permissions.toggleLaunchAtLogin(!permissions.launchAtLoginEnabled)
                }
            }

            Divider().overlay(PulseTheme.border)

            HStack {
                Button("Refresh Status") {
                    permissions.refreshStatuses()
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(PulseTheme.textSecondary)

                Spacer()

                Button {
                    coordinator.settings.hasCompletedOnboarding = true
                    onDismiss()
                } label: {
                    Text("Get Started")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 8).fill(PulseTheme.accentBlue))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .frame(width: 500)
        .background(PulseTheme.surfaceLowest)
        .preferredColorScheme(.dark)
        .onAppear {
            permissions.refreshStatuses()
        }
    }

    private func permissionRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        granted: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(color.opacity(0.18))
                    .frame(width: 34, height: 34)
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PulseTheme.textPrimary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(PulseTheme.textSecondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if granted {
                StatusPill("Allowed", color: PulseTheme.accentGreen)
            } else {
                Button {
                    action()
                } label: {
                    Text(buttonTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(PulseTheme.accentBlue))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10).fill(PulseTheme.surfaceHigh))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(PulseTheme.border, lineWidth: 1))
    }
}
