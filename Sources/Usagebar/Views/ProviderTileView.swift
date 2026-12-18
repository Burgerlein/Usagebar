import SwiftUI
import UsagebarCore

/// One provider. Every tile has the same fixed rows (ring area, title, caption, money, limit lines, problem),
/// so the values of all tiles in a row line up.
struct ProviderTileView: View {
    let tile: ProviderTile
    /// Provider total today, already formatted ("–" when not ready or absent).
    let dollars: String
    /// Number of limit lines every tile reserves (the most any tile needs), so all tiles have the same height.
    let lineRows: Int
    let now: Date
    let calendar: Calendar

    static let ringHeight: CGFloat = 76
    private static let titleHeight: CGFloat = 17
    private static let captionHeight: CGFloat = 14
    private static let moneyHeight: CGFloat = 20
    private static let lineHeight: CGFloat = 16
    private static let problemHeight: CGFloat = 28
    private static let weeklyHeight: CGFloat = 54

    /// Lines a tile needs: one member → 5h + week (Antigravity: one per quota group); several → one per member.
    static func lineCount(_ tile: ProviderTile) -> Int {
        guard tile.members.count == 1, let member = tile.members.first else { return tile.members.count }
        if tile.provider == .gemini { return max(2, QuotaGroup.groups(in: member.snapshot?.windows ?? []).count) }
        return 2
    }

    private var title: String {
        switch tile.provider {
        case .claude: "Claude"
        case .codex: "Codex"
        case .gemini: "Gemini · Antigravity"
        }
    }

    private var single: AccountState? { tile.members.count == 1 ? tile.members.first : nil }

    private func color(_ index: Int) -> Color {
        Color(hex: Formatting.tileColorHex(provider: tile.provider, claudeIndex: index))
    }

    private var problem: String {
        guard let member = tile.members.first(where: { $0.problem != nil }), let text = member.problem else { return "" }
        return tile.members.count > 1 ? "\(member.name): \(text)" : text
    }

    var body: some View {
        VStack(spacing: 0) {
            rings
                .frame(height: Self.ringHeight)
                .padding(.bottom, 6)
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .frame(height: Self.titleHeight)
            Text(single.map(\.name).flatMap { $0 == title ? nil : $0 } ?? "")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(height: Self.captionHeight)
            Text(dollars)
                .font(.system(size: 15, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .frame(height: Self.moneyHeight)
                .padding(.top, 2)
            VStack(spacing: 2) { lines }
                .frame(height: CGFloat(lineRows) * Self.lineHeight, alignment: .top)
                .padding(.top, 4)
            weeklyReset
                .frame(height: Self.weeklyHeight, alignment: .top)
                .padding(.top, 6)
            Text(problem)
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

    // MARK: Rings

    /// One member: a big double ring (Antigravity: one small labelled ring per quota group).
    /// Several members: one small labelled double ring per member.
    @ViewBuilder private var rings: some View {
        if let member = single {
            let groups = QuotaGroup.groups(in: member.snapshot?.windows ?? [])
            if tile.provider == .gemini, !groups.isEmpty {
                HStack(spacing: 10) {
                    ForEach(groups, id: \.name) { group in
                        smallRing(label: group.name, five: group.fiveHour, week: group.week, color: color(0),
                                  size: 60, placeholder: false)
                    }
                }
                .opacity(member.snapshot?.stale == true ? 0.45 : 1)
            } else {
                DoubleRing(outer: window(member, Aggregator.fiveHourMinutes)?.effectivePercent(now: now) ?? 0,
                           inner: window(member, Aggregator.weekMinutes)?.effectivePercent(now: now) ?? 0,
                           color: color(0), size: Self.ringHeight, placeholder: member.snapshot == nil)
                    .opacity(member.snapshot?.stale == true ? 0.45 : 1)
            }
        } else {
            let size: CGFloat = tile.members.count > 2 ? 48 : 60
            HStack(spacing: tile.members.count > 2 ? 6 : 10) {
                ForEach(Array(tile.members.enumerated()), id: \.offset) { index, member in
                    smallRing(label: member.name, five: window(member, Aggregator.fiveHourMinutes),
                              week: window(member, Aggregator.weekMinutes), color: color(index), size: size,
                              placeholder: member.snapshot == nil)
                        .opacity(member.snapshot?.stale == true ? 0.45 : 1)
                }
            }
        }
    }

    private func smallRing(label: String, five: LimitWindow?, week: LimitWindow?, color: Color, size: CGFloat,
                           placeholder: Bool) -> some View {
        VStack(spacing: 2) {
            DoubleRing(outer: five?.effectivePercent(now: now) ?? 0, inner: week?.effectivePercent(now: now) ?? 0,
                       color: color, size: size, placeholder: placeholder)
            Text(label)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: size + 14)
        }
    }

    private func window(_ member: AccountState, _ minutes: Int) -> LimitWindow? {
        member.snapshot?.windows.first { $0.minutes == minutes }
    }

    // MARK: Weekly reset

    /// (label, reset of the weekly window) per member, or per quota group for Antigravity.
    private var weeklyResets: [(label: String, resetsAt: Date?, stale: Bool)] {
        if let member = single {
            let stale = member.snapshot?.stale == true
            let groups = QuotaGroup.groups(in: member.snapshot?.windows ?? [])
            if tile.provider == .gemini, groups.count > 1 {
                return groups.map { ($0.name, $0.week?.resetsAt, stale) }
            }
            if tile.provider == .gemini, let group = groups.first { return [(group.name, group.week?.resetsAt, stale)] }
            return [("", window(member, Aggregator.weekMinutes)?.resetsAt, stale)]
        }
        return tile.members.map {
            ($0.name, window($0, Aggregator.weekMinutes)?.resetsAt, $0.snapshot?.stale == true)
        }
    }

    /// Big "Woche zurückgesetzt" row: one value per member / group, refreshed every minute.
    private var weeklyReset: some View {
        let items = weeklyResets
        let labelled = items.count > 1
        return VStack(spacing: 1) {
            Text("Woche zurückgesetzt")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            TimelineView(.periodic(from: .now, by: 60)) { context in
                HStack(alignment: .top, spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        VStack(spacing: 0) {
                            Text(Formatting.weeklyReset(item.resetsAt, now: context.date, calendar: calendar))
                                .font(.system(size: labelled ? (items.count > 2 ? 13 : 16) : 20, weight: .bold))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            if labelled {
                                Text(item.label)
                                    .font(.system(size: 9.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .opacity(item.stale ? 0.45 : 1)
                    }
                }
            }
        }
    }

    // MARK: Lines

    @ViewBuilder private var lines: some View {
        if let member = single {
            let groups = QuotaGroup.groups(in: member.snapshot?.windows ?? [])
            let stale = member.snapshot?.stale == true
            Group {
                if tile.provider == .gemini, !groups.isEmpty {
                    ForEach(groups, id: \.name) { group in groupLine(group) }
                } else {
                    windowLine("5h", window(member, Aggregator.fiveHourMinutes), dotOpacity: 1)
                    windowLine("Woche", window(member, Aggregator.weekMinutes), dotOpacity: 0.6, showReset: false)
                }
            }
            .opacity(stale ? 0.45 : 0.85)
        } else {
            ForEach(Array(tile.members.enumerated()), id: \.offset) { index, member in
                memberLine(member, color: color(index))
                    .opacity(member.snapshot?.stale == true ? 0.45 : 0.85)
            }
        }
    }

    /// "Arbeit 22 % / 56 % · ↻ 16:50" (5h / Woche, reset of the 5h window).
    private func memberLine(_ member: AccountState, color: Color) -> some View {
        let fiveWindow = window(member, Aggregator.fiveHourMinutes)
        let five = fiveWindow.map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        let week = window(member, Aggregator.weekMinutes).map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        let reset = Formatting.reset(fiveWindow?.resetsAt, now: now, calendar: calendar)
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text("\(member.name) \(Text("\(five) / \(week)").fontWeight(.semibold)) · ↻ \(reset)")
        }
        .font(.system(size: 11.5))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    /// "Gemini 0 % / 98 %" (5h / Woche); the rings show which is which.
    private func groupLine(_ group: QuotaGroup) -> some View {
        let five = group.fiveHour.map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        let week = group.week.map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        return HStack(spacing: 4) {
            Circle().fill(color(0)).frame(width: 7, height: 7)
            Text("\(group.name) \(Text("\(five) / \(week)").fontWeight(.semibold))")
        }
        .font(.system(size: 11.5))
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.85)
    }

    private func windowLine(_ label: String, _ window: LimitWindow?, dotOpacity: Double,
                            showReset: Bool = true) -> some View {
        let percent = window.map { Formatting.percent($0.effectivePercent(now: now)) } ?? "–"
        let reset = Formatting.reset(window?.resetsAt, now: now, calendar: calendar)
        return HStack(spacing: 4) {
            Circle().fill(color(0).opacity(dotOpacity)).frame(width: 7, height: 7)
            Text(showReset ? "\(label) \(percent) · \(Text("↻ \(reset)").fontWeight(.semibold))" : "\(label) \(percent)")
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
