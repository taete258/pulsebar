import SwiftUI

public struct RingGaugeView: View {
    public let percent: Double
    public let strokeColor: Color
    public let diameter: CGFloat
    public let lineWidth: CGFloat

    public init(
        percent: Double,
        strokeColor: Color,
        diameter: CGFloat = 44,
        lineWidth: CGFloat = 4.0
    ) {
        self.percent = min(100, max(0, percent.isFinite ? percent : 0))
        self.strokeColor = strokeColor
        self.diameter = diameter
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle()
                .stroke(PulseTheme.surfaceHighest, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(percent / 100.0))
                .stroke(
                    strokeColor,
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Text("\(Int(percent.rounded()))%")
                .font(.system(size: diameter > 52 ? 13 : 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(PulseTheme.textPrimary)
        }
        .frame(width: diameter, height: diameter)
    }
}
