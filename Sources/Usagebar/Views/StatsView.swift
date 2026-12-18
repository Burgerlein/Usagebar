import Charts
import SwiftUI
import UsagebarCore

/// "Verlauf & Statistik": range picker, four tiles, dollars per provider (bars), weekly limit per account (lines).
struct StatsView: View {
    let model: AppModel
    let back: () -> Void

    @State private var range: StatsRange = .d14
    @State private var summary: StatsSummary?
    @State private var loaded = false
    @State private var loading = false

    private struct LoadKey: Equatable { let range: StatsRange; let update: Date? }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 12)
            if let summary {
                tiles(summary).padding(.bottom, 14)
                ChartCard(title: range == .all ? "Gegenwert pro Monat" : "Gegenwert pro Tag",
                          subtitle: barsSubtitle(summary)) {
                    BarsChart(bars: summary.bars, monthly: range == .all, calendar: model.calendar)
                }
                .padding(.bottom, 10)
                ChartCard(title: "Wochenlimit – Auslastung",
                          subtitle: range == .all
                              ? "Spitzenwert pro Woche · aufgezeichnet seit Installation"
                              : "pro Account, Stand am Tagesende · Linie oben = 100 %") {
                    LinesChart(series: lineSeries(summary), domain: lineDomain(summary),
                               monthly: range == .all, calendar: model.calendar)
                }
            } else if loaded {
                Text("Keine Daten")
                    .font(.callout)
                    .opacity(0.65)
                    .frame(maxWidth: .infinity, minHeight: 200)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .task(id: LoadKey(range: range, update: model.lastUpdate)) {
            loading = true
            let result = await model.stats(range)
            guard !Task.isCancelled else { return } // a newer range/update is already loading
            summary = result
            loaded = true
            loading = false
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Button(action: back) {
                Label("Verlauf", systemImage: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            Spacer()
            if loading && summary != nil {
                ProgressView().controlSize(.small).padding(.trailing, 6)
            }
            Picker("Zeitraum", selection: $range) {
                ForEach(StatsRange.allCases, id: \.self) { Text(Formatting.rangeLabel($0)).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    // MARK: Tiles

    private func tiles(_ s: StatsSummary) -> some View {
        HStack(spacing: 8) {
            StatTile(value: Formatting.money(s.total.usd),
                     label: Formatting.totalLabel(range, firstBucket: s.bars.first?.bucketStart,
                                                  calendar: model.calendar))
            StatTile(value: Formatting.money(s.perDay.usd), label: "Ø pro Tag")
            StatTile(value: s.maxDay.map { Formatting.money($0.money.usd) } ?? "–",
                     label: Formatting.maxDayLabel(s.maxDay?.date, calendar: model.calendar))
            StatTile(value: "\(s.fiveHourHits)×", label: "5‑h‑Limit erreicht")
        }
    }

    private func barsSubtitle(_ s: StatsSummary) -> String? {
        guard range == .all, let last = s.bars.last else { return nil }
        return "\(Formatting.monthName(last.bucketStart, calendar: model.calendar)) läuft noch · "
            + "Werte rückwirkend aus den Logs"
    }

    // MARK: Lines

    /// One series per account with data: Claude, Gemini, Codex, each in the popover's account order.
    private func lineSeries(_ s: StatsSummary) -> [LineSeries] {
        let order = model.accounts.map(\.account)
        let providerRank: [Provider] = [.claude, .gemini, .codex] // same order as the bars
        let ids = s.weeklyLines.keys.sorted { a, b in
            let pa = providerRank.firstIndex(of: a.provider)!, pb = providerRank.firstIndex(of: b.provider)!
            let ia = order.firstIndex(of: a) ?? .max, ib = order.firstIndex(of: b) ?? .max
            return pa != pb ? pa < pb : ia != ib ? ia < ib : a.key < b.key
        }
        var seenProviders = Set<Provider>()
        return ids.map { id in
            let claudeIndex = order.firstIndex(of: id)
                .map { i in order[..<i].filter { $0.provider == .claude }.count } ?? 0
            let name = model.accounts.first { $0.account == id }?.name ?? id.provider.rawValue.capitalized
            // Default lines: the first account of each provider (first Claude account, Gemini, Codex).
            let isDefault = seenProviders.insert(id.provider).inserted
            return LineSeries(id: id, name: name,
                              color: Color(hex: Formatting.tileColorHex(provider: id.provider,
                                                                        claudeIndex: claudeIndex)),
                              points: s.weeklyLines[id] ?? [], isDefault: isDefault)
        }
    }

    /// Daily ranges share the bar chart's days; `.all` spans the recorded weeks.
    private func lineDomain(_ s: StatsSummary) -> ClosedRange<Date>? {
        guard range != .all, let first = s.bars.first?.bucketStart, let last = s.bars.last?.bucketStart,
              first < last else { return nil }
        return first...last
    }
}

// MARK: - Pieces

private struct StatTile: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.system(size: 18, weight: .bold))
                .monospacedDigit()
            Text(label)
                .font(.system(size: 11))
                .opacity(0.65)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(.white.opacity(0.07), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.1)))
    }
}

private struct ChartCard<Content: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 13, weight: .semibold)).padding(.bottom, 2)
            if let subtitle {
                Text(subtitle).font(.system(size: 11)).opacity(0.6).lineLimit(1).padding(.bottom, 6)
            }
            content
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.05), in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08)))
    }
}

/// Small dark box used by both chart tooltips.
private struct Tooltip<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) { content }
            .font(.system(size: 11.5))
            .monospacedDigit()
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(Color(red: 0.08, green: 0.08, blue: 0.12).opacity(0.92), in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.2)))
            .foregroundStyle(.white)
    }
}

private func dot(_ color: Color) -> some View {
    Circle().fill(color).frame(width: 7, height: 7)
}

/// The x date under a hover location (chart overlay coordinates); `nil` outside the plot area.
private func hoveredDate(_ location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) -> Date? {
    guard let plot = proxy.plotFrame else { return nil }
    let frame = geometry[plot]
    guard frame.contains(location) else { return nil }
    return proxy.value(atX: location.x - frame.origin.x)
}

// MARK: - Bars

private struct BarsChart: View {
    let bars: [(bucketStart: Date, byProvider: [Provider: Double])]
    let monthly: Bool
    let calendar: Calendar

    @State private var selected: Date?

    static let providers: [(provider: Provider, name: String, hex: String)] = [
        (.claude, "Claude", "#D97757"), (.gemini, "Gemini", "#4C8DF6"), (.codex, "Codex", "#10A37F"),
    ]
    private var unit: Calendar.Component { monthly ? .month : .day }

    var body: some View {
        Chart {
            ForEach(bars, id: \.bucketStart) { bar in
                ForEach(Self.providers, id: \.provider) { p in
                    if let value = bar.byProvider[p.provider], value > 0 {
                        BarMark(x: .value("Zeitraum", bar.bucketStart, unit: unit),
                                y: .value("Gegenwert", value))
                            .foregroundStyle(by: .value("Anbieter", p.name))
                            .opacity(selected == nil || selected == bar.bucketStart ? 1 : 0.55)
                    }
                }
            }
            if let selected, let bar = bars.first(where: { $0.bucketStart == selected }) {
                RuleMark(x: .value("Zeitraum", selected, unit: unit))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        tooltip(bar)
                    }
            }
        }
        .chartForegroundStyleScale(domain: Self.providers.map(\.name),
                                   range: Self.providers.map { Color(hex: $0.hex) })
        .chartLegend(position: .top, alignment: .leading, spacing: 6)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel {
                    if let v = value.as(Double.self) { Text("$\(Int(v))") }
                }
            }
        }
        .chartXAxis {
            // The extra end date lets the last label center under its bar.
            AxisMarks(values: bars.map(\.bucketStart) + bucketEnd) { value in
                if let date = value.as(Date.self), showsLabel(date) {
                    AxisValueLabel(centered: true, collisionResolution: .disabled) {
                        Text(monthly ? Formatting.monthShort(date, calendar: calendar)
                                     : "\(calendar.component(.day, from: date))")
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            // A bar spans [bucketStart, next bucketStart).
                            selected = hoveredDate(location, proxy: proxy, geometry: geometry).flatMap {
                                StatsBuckets.bucket(containing: $0, starts: bars.map(\.bucketStart))
                            }
                        case .ended:
                            selected = nil
                        }
                    }
            }
        }
        .frame(height: 150)
    }

    private var bucketEnd: [Date] {
        bars.last.flatMap { calendar.date(byAdding: unit, value: 1, to: $0.bucketStart) }.map { [$0] } ?? []
    }

    /// Thin out day labels so 30 days stay readable.
    private func showsLabel(_ date: Date) -> Bool {
        guard let index = bars.firstIndex(where: { $0.bucketStart == date }) else { return false }
        let step = max(1, Int((Double(bars.count) / 15).rounded(.up)))
        return (bars.count - 1 - index) % step == 0
    }

    private func tooltip(_ bar: (bucketStart: Date, byProvider: [Provider: Double])) -> some View {
        let total = bar.byProvider.values.reduce(0, +)
        let title = monthly ? Formatting.monthTitle(bar.bucketStart, calendar: calendar)
                            : Formatting.dayTitle(bar.bucketStart, calendar: calendar)
        return Tooltip {
            Text("\(title) · \(Formatting.money(total))").fontWeight(.bold)
            ForEach(Self.providers, id: \.provider) { p in
                HStack(spacing: 5) {
                    dot(Color(hex: p.hex))
                    Text("\(p.name) \(Formatting.money(bar.byProvider[p.provider] ?? 0))")
                }
            }
        }
    }
}

// MARK: - Lines

struct LineSeries: Identifiable {
    let id: AccountID
    let name: String
    let color: Color
    let points: [(date: Date, percent: Double)]
    /// First Claude account, Gemini, Codex; the rest appear via "+ n weitere".
    let isDefault: Bool
}

private struct LinesChart: View {
    let series: [LineSeries]
    let domain: ClosedRange<Date>?
    let monthly: Bool
    let calendar: Calendar

    @State private var extras: Set<AccountID> = []
    @State private var selected: Date?

    private var visible: [LineSeries] { series.filter { $0.isDefault || extras.contains($0.id) } }
    /// Series behind the "+ n weitere" menu (shown only when toggled on).
    private var optional: [LineSeries] { series.filter { !$0.isDefault } }
    private var hiddenCount: Int { optional.filter { !extras.contains($0.id) }.count }
    private var dates: [Date] { Array(Set(visible.flatMap { $0.points.map(\.date) })).sorted() }
    private var maxPercent: Double { max(100, visible.flatMap { $0.points.map(\.percent) }.max() ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            legend
            if series.isEmpty {
                Text("Noch keine Limit-Werte aufgezeichnet")
                    .font(.system(size: 11)).opacity(0.6)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                chart
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach(visible) { s in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1).fill(s.color).frame(width: 9, height: 3)
                    Text(s.name)
                }
            }
            if !optional.isEmpty {
                Menu {
                    ForEach(optional) { s in
                        Toggle(s.name, isOn: Binding(
                            get: { extras.contains(s.id) },
                            set: { on in if on { extras.insert(s.id) } else { extras.remove(s.id) } }))
                    }
                } label: {
                    Text(hiddenCount > 0 ? "+ \(hiddenCount) weitere" : "alle angezeigt")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
                .opacity(0.6)
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .opacity(0.85)
    }

    private var chart: some View {
        Chart {
            RuleMark(y: .value("Limit", 100))
                .foregroundStyle(.white.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            ForEach(visible) { s in
                ForEach(s.points, id: \.date) { p in
                    LineMark(x: .value("Datum", p.date), y: .value("Auslastung", p.percent),
                             series: .value("Account", s.name))
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let last = s.points.last {
                    PointMark(x: .value("Datum", last.date), y: .value("Auslastung", last.percent))
                        .symbolSize(0)
                        .annotation(position: .trailing, alignment: .leading, spacing: 4) {
                            Text("\(s.name) \(Int(last.percent.rounded()))%")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(s.color)
                                .lineLimit(1)
                                .fixedSize()
                        }
                }
            }
            if let selected {
                RuleMark(x: .value("Datum", selected))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        tooltip(selected)
                    }
            }
        }
        .chartYScale(domain: 0...maxPercent)
        .chartXScale(domain: xDomain, range: .plotDimension(startPadding: 4, endPadding: 110))
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel { if let v = value.as(Int.self) { Text("\(v)%") } }
            }
        }
        .chartXAxis {
            AxisMarks(values: axisDates) { value in
                if let date = value.as(Date.self) {
                    AxisValueLabel(anchor: .top, collisionResolution: .disabled) {
                        Text(monthly ? "\(Formatting.isoWeek(date, calendar: calendar))"
                                     : "\(calendar.component(.day, from: date))")
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            // Lines: the nearest recorded point.
                            selected = hoveredDate(location, proxy: proxy, geometry: geometry).flatMap { date in
                                dates.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }
                            }
                        case .ended:
                            selected = nil
                        }
                    }
            }
        }
        .frame(height: 140)
    }

    /// Axis marks drop a value sitting exactly on the upper bound, so the domain ends one hour later.
    private var xDomain: ClosedRange<Date> {
        let lower = domain?.lowerBound ?? dates.first ?? Date()
        let upper = domain?.upperBound ?? dates.last ?? lower
        return lower...upper.addingTimeInterval(3600)
    }

    /// Every n-th date counted back from the newest, so at most ~8 labels.
    private var axisDates: [Date] {
        let all: [Date]
        if let domain, !monthly {
            all = sequence(first: domain.lowerBound) { calendar.date(byAdding: .day, value: 1, to: $0) }
                .prefix { $0 <= domain.upperBound }.map { $0 }
        } else {
            all = dates
        }
        let step = max(1, Int((Double(all.count) / 8).rounded(.up)))
        return all.enumerated().filter { (all.count - 1 - $0.offset) % step == 0 }.map(\.element)
    }

    private func tooltip(_ date: Date) -> some View {
        let title = monthly ? "KW \(Formatting.isoWeek(date, calendar: calendar))"
                            : Formatting.dayTitle(date, calendar: calendar)
        return Tooltip {
            Text(title).fontWeight(.bold)
            ForEach(visible) { s in
                if let p = s.points.first(where: { $0.date == date }) {
                    HStack(spacing: 5) {
                        dot(s.color)
                        Text("\(s.name) \(Int(p.percent.rounded()))%")
                    }
                }
            }
        }
    }
}
