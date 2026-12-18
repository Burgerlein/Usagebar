import SwiftUI
import UsagebarCore

/// One account. Every tile has the same fixed rows (ring area, name, money, two limit lines, two problem lines),
/// so the values of all tiles in a row line up.
struct AccountTile: View {
    let state: AccountState
    let color: Color
    /// `nil`: Claude tiles and further Codex logins show a caption instead (their dollars are only known as a
    /// provider total); Gemini shows "–".
    let dollars: String?
    let now: Date
    let calendar: Calendar

    static let ringHeight: CGFloat = 76
    private static let nameHeight: CGFloat = 17
    private static let moneyHeight: CGFloat = 20
    private static let linesHeight: CGFloat = 32
    private static let problemHeight: CGFloat = 28

    private var fiveHour: LimitWindow? { state.snapshot?.windows.first { $0.minutes == Aggregator.fiveHourMinutes } }
    private var week: LimitWindow? { state.snapshot?.windows.first { $0.minutes == Aggregator.weekMinutes } }
    /// Antigravity has quota groups ("Gemini 5h", "Gemini Woche", "Claude & GPT 5h", …): one small double ring each.
    private var perGroup: Bool { state.account.provider == .gemini }
    private var groups: [QuotaGroup] { QuotaGroup.groups(in: state.snapshot?.windows ?? []) }
    private var stale: Bool { state.snapshot?.stale ?? false }

    var body: some View {
        VStack(spacing: 0) {
            rings
                .frame(height: Self.ringHeight)
                .opacity(stale ? 0.45 : 1)
                .padding(.bottom, 6)
            Text(state.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .frame(height: Self.nameHeight)
            money
                .frame(height: Self.moneyHeight)
                .padding(.top, 2)
            VStack(spacing: 2) {
                if perGroup {
                    if groups.isEmpty {
                        windowLine("5h", nil, dotOpacity: 1)
                        windowLine("Woche", nil, dotOpacity: 0.6)
                    } else {
                        ForEach(groups.prefix(2), id: \.name) { group in groupLine(group) }
                    }
                } else {
                    windowLine("5h", fiveHour, dotOpacity: 1)
                    windowLine("Woche", week, dotOpacity: 0.6)
                }
            }
            .frame(height: Self.linesHeight, alignment: .top)
            .padding(.top, 4)
            .opacity(stale ? 0.45 : 0.85)
            Text(state.problem ?? "")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .frame(height: Self.problemHeight, alignment: .top)
                .padding(.top, 3)
        }
        .padding(.horizontal, 8)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.1)))
    }

    /// Double ring (outer 5h, inner week); Antigravity: one smaller labelled double ring per quota group.
    /// Without a snapshot an empty placeholder ring.
    @ViewBuilder private var rings: some View {
        if perGroup, !groups.isEmpty {
            HStack(spacing: 10) {
                ForEach(groups, id: \.name) { group in
                    VStack(spacing: 2) {
                        DoubleRing(outer: group.fiveHour?.effectivePercent(now: now) ?? 0,
                                   inner: group.week?.effectivePercent(now: now) ?? 0,
                                   color: color, size: 60)
                        Text(group.name)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
        } else {
            DoubleRing(outer: fiveHour?.effectivePercent(now: now) ?? 0,
                       inner: week?.effectivePercent(now: now) ?? 0,
                       color: color, size: Self.ringHeight, placeholder: state.snapshot == nil)
        }
    }

    @ViewBuilder private var money: some View {
        if let dollars {
            Text(dollars)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
        } else if state.account.provider != .gemini {
            Text(state.account.provider == .claude ? "in Claude gesamt" : "in Codex gesamt")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        } else {
            Text("–").font(.system(size: 15, weight: .bold))
        }
    }

    /// "Gemini 0 % / 98 %" (5h / Woche); the rings show which is which.
    private func groupLine(_ group: QuotaGroup) -> some View {
        let five = group.fiveHour.map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        let week = group.week.map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text("\(group.name) \(Text("\(five) / \(week)").fontWeight(.semibold))")
        }
        .font(.system(size: 11.5))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.85)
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

/// One Antigravity quota group: its 5-hour and weekly window.
struct QuotaGroup {
    let name: String
    var fiveHour: LimitWindow?
    var week: LimitWindow?

    /// Groups in order of first appearance; window names are "<group> 5h" / "<group> Woche".
    static func groups(in windows: [LimitWindow]) -> [QuotaGroup] {
        var result: [QuotaGroup] = []
        for window in windows {
            let suffix = window.minutes == Aggregator.fiveHourMinutes ? " 5h" : " Woche"
            let name = window.name.hasSuffix(suffix) ? String(window.name.dropLast(suffix.count)) : window.name
            let index = result.firstIndex { $0.name == name } ?? {
                result.append(QuotaGroup(name: name)); return result.count - 1
            }()
            if window.minutes == Aggregator.fiveHourMinutes { result[index].fiveHour = window } else { result[index].week = window }
        }
        return result
    }
}
