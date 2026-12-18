import SwiftUI

/// Two concentric progress rings: outer = 5-h session, inner = week (75 % opacity), outer percent in the middle.
struct DoubleRing: View {
    let outer: Double
    let inner: Double
    let color: Color
    var size: CGFloat = 76
    /// No data yet: empty tracks and "–" instead of a percent.
    var placeholder = false

    var body: some View {
        let line = size * 0.085
        ZStack {
            ring(progress: outer, diameter: size * 0.84, line: line, opacity: 1)
            ring(progress: inner, diameter: size * 0.58, line: line, opacity: 0.75)
            Text(placeholder ? "–" : "\(Int(outer.rounded())) %")
                .font(.system(size: max(9, size * 0.158), weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .frame(width: size, height: size)
    }

    private func ring(progress: Double, diameter: CGFloat, line: CGFloat, opacity: Double) -> some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: line)
            Circle()
                .trim(from: 0, to: min(max(progress, 0), 100) / 100)
                .stroke(color.opacity(opacity), style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: diameter, height: diameter)
    }
}

#Preview("0 %, 45 %, 100 %") {
    HStack(spacing: 20) {
        DoubleRing(outer: 0, inner: 0, color: Color(hex: "#D97757"))
        DoubleRing(outer: 45, inner: 18, color: Color(hex: "#4C8DF6"))
        DoubleRing(outer: 100, inner: 100, color: Color(hex: "#10A37F"))
    }
    .padding()
}

extension Color {
    /// `#RRGGBB`
    init(hex: String) {
        let v = UInt64(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255)
    }
}
