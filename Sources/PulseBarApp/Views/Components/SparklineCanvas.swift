import SwiftUI

/// Lightweight CoreGraphics-backed SwiftUI Canvas sparkline (replaces heavy Swift Charts for 1s live updates).
public struct SparklineCanvas: View {
    public let values: [Float]
    public let secondaryValues: [Float]?
    public let fixedMax: Float?
    public let primaryColor: Color
    public let secondaryColor: Color?
    public let showAreaFill: Bool

    public init(
        values: [Float],
        secondaryValues: [Float]? = nil,
        fixedMax: Float? = 100,
        primaryColor: Color = PulseTheme.accentBlue,
        secondaryColor: Color? = nil,
        showAreaFill: Bool = true
    ) {
        self.values = values
        self.secondaryValues = secondaryValues
        self.fixedMax = fixedMax
        self.primaryColor = primaryColor
        self.secondaryColor = secondaryColor
        self.showAreaFill = showAreaFill
    }

    public var body: some View {
        Canvas { context, size in
            guard size.width > 2, size.height > 2 else { return }

            let maxVal: Float = {
                if let fixedMax, fixedMax > 0 { return fixedMax }
                let m1 = values.max() ?? 1
                let m2 = secondaryValues?.max() ?? 0
                return max(1.0, max(m1, m2) * 1.15)
            }()

            if values.count >= 2 {
                let linePath = Self.makePath(samples: values, size: size, maxVal: maxVal)
                if showAreaFill {
                    var area = linePath
                    area.addLine(to: CGPoint(x: size.width, y: size.height))
                    area.addLine(to: CGPoint(x: 0, y: size.height))
                    area.closeSubpath()
                    context.fill(
                        area,
                        with: .linearGradient(
                            Gradient(colors: [primaryColor.opacity(0.28), primaryColor.opacity(0.02)]),
                            startPoint: .zero,
                            endPoint: CGPoint(x: 0, y: size.height)
                        )
                    )
                }
                context.stroke(
                    linePath,
                    with: .color(primaryColor),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                )
            }

            if let sec = secondaryValues, sec.count >= 2, let secColor = secondaryColor {
                let secPath = Self.makePath(samples: sec, size: size, maxVal: maxVal)
                context.stroke(
                    secPath,
                    with: .color(secColor),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
            }
        }
    }

    private static func makePath(samples: [Float], size: CGSize, maxVal: Float) -> Path {
        var path = Path()
        let count = samples.count
        let stepX = size.width / CGFloat(max(1, count - 1))
        let usableH = max(1, size.height - 4)

        for (i, raw) in samples.enumerated() {
            let clamped = min(max(raw.isFinite ? raw : 0, 0), maxVal)
            let norm = CGFloat(clamped / maxVal)
            let x = CGFloat(i) * stepX
            let y = (size.height - 2) - (norm * usableH)
            if i == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }
        return path
    }
}

/// Two series sharing one scale, one drawn above the center line and one below it.
struct MirroredAreaCanvas: View {
    let up: [Float]
    let down: [Float]
    let upColor: Color
    let downColor: Color

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let peak = max(1, up.max() ?? 0, down.max() ?? 0)
            for (samples, color, sign) in [(up, upColor, CGFloat(-1)), (down, downColor, CGFloat(1))] where samples.count >= 2 {
                var area = Path()
                area.move(to: CGPoint(x: 0, y: mid))
                for (i, value) in samples.enumerated() {
                    let x = size.width * CGFloat(i) / CGFloat(samples.count - 1)
                    area.addLine(to: CGPoint(x: x, y: mid + sign * CGFloat(max(0, value) / peak) * (mid - 1)))
                }
                area.addLine(to: CGPoint(x: size.width, y: mid))
                area.closeSubpath()
                context.fill(area, with: .color(color.opacity(0.75)))
            }
            context.fill(Path(CGRect(x: 0, y: mid - 0.5, width: size.width, height: 1)), with: .color(PulseTheme.border))
        }
    }
}
