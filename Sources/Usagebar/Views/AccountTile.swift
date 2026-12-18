import SwiftUI
import UsagebarCore

/// One account: double ring, name, optional dollar line, both limit windows with reset time.
struct AccountTile: View {
    let state: AccountState
    let color: Color
    /// `nil` hides the dollar line (Claude tiles; their total appears once below the grid).
    let dollars: String?
    let now: Date
    let calendar: Calendar

    private var fiveHour: LimitWindow? { state.snapshot?.windows.first { $0.minutes == Aggregator.fiveHourMinutes } }
    private var week: LimitWindow? { state.snapshot?.windows.first { $0.minutes == Aggregator.weekMinutes } }
    private var windows: [LimitWindow] { state.snapshot?.windows ?? [] }
    /// Gemini/Antigravity windows are named quota groups, not 5h/week: one labeled ring each.
    private var perWindow: Bool { state.account.provider == .gemini }
    private var stale: Bool { state.snapshot?.stale ?? false }

    var body: some View {
        VStack(spacing: 0) {
            if perWindow {
                HStack(spacing: 8) {
                    ForEach(Array(windows.enumerated()), id: \.offset) { _, window in
                        VStack(spacing: 2) {
                            SingleRing(percent: window.effectivePercent(now: now), color: color)
                            Text(window.name)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                .padding(.bottom, 6)
                .opacity(stale ? 0.45 : 1)
            } else {
                DoubleRing(outer: fiveHour?.effectivePercent(now: now) ?? 0,
                           inner: week?.effectivePercent(now: now) ?? 0,
                           color: color)
                    .padding(.bottom, 6)
                    .opacity(stale ? 0.45 : 1)
            }
            Text(state.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if let dollars {
                Text(dollars)
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .padding(.top, 4)
            }
            VStack(spacing: 2) {
                if perWindow {
                    ForEach(Array(windows.enumerated()), id: \.offset) { i, window in
                        windowLine(window.name, window, dotOpacity: i == 0 ? 1 : 0.6)
                    }
                } else {
                    windowLine("5h", fiveHour, dotOpacity: 1)
                    windowLine("Woche", week, dotOpacity: 0.6)
                }
            }
            .padding(.top, 6)
            .opacity(stale ? 0.45 : 0.85)
            if let problem = state.problem {
                Text(problem)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.top, 5)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    private func windowLine(_ label: String, _ window: LimitWindow?, dotOpacity: Double) -> some View {
        let percent = window.map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        let reset = Formatting.reset(window?.resetsAt, now: now, calendar: calendar)
        return HStack(spacing: 4) {
            Circle().fill(color.opacity(dotOpacity)).frame(width: 7, height: 7)
            Text("\(label) \(percent) · \(Text("↻ \(reset)").fontWeight(.semibold))")
        }
        .font(.system(size: 11.5))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }
}

/// One small labeled-quota ring with the percent inside (Antigravity windows).
private struct SingleRing: View {
    let percent: Double
    let color: Color
    private let size: CGFloat = 46

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: 5)
            Circle()
                .trim(from: 0, to: min(max(percent, 0), 100) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(Int(percent.rounded()))")
                .font(.system(size: 11, weight: .bold))
                .monospacedDigit()
        }
        .frame(width: size - 5, height: size - 5)
        .padding(2.5)
    }
}
