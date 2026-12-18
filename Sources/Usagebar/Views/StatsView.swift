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
    /// Legend pills: highlighted providers (bars) and accounts (lines); kept across range switches.
    @State private var barHighlight = HighlightState<Provider>()
    @State private var lineHighlight = HighlightState<AccountID>()

    private struct LoadKey: Equatable { let range: StatsRange; let update: Date? }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 12)
            if let summary {
                tiles(summary).padding(.bottom, 14)
                ChartCard(title: range == .all ? "Gegenwert pro Monat" : "Gegenwert pro Tag",
                          subtitle: barsSubtitle(summary)) {
                    BarsChart(bars: summary.bars, axis: axis(summary), highlight: $barHighlight)
                }
                .padding(.bottom, 10)
                ChartCard(title: "Wochenlimit – Auslastung",
                          subtitle: range == .all
                              ? "Spitzenwert pro Woche · aufgezeichnet seit Installation"
                              : "pro Account, Stand am Tagesende · Linie oben = 100 %") {
                    LinesChart(series: lineSeries(summary), axis: axis(summary), highlight: $lineHighlight)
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

    private func axis(_ s: StatsSummary) -> TimeAxis {
        TimeAxis(buckets: s.bars.map(\.bucketStart), monthly: range == .all, calendar: model.calendar)
    }

    private func barsSubtitle(_ s: StatsSummary) -> String? {
        guard range == .all, let last = s.bars.last else { return nil }
        return "\(Formatting.monthName(last.bucketStart, calendar: model.calendar)) läuft noch · "
            + "Werte rückwirkend aus den Logs"
    }

    // MARK: Lines

    /// One series per account kept by the popover's grouping (duplicate logins drop out) that has limit values:
    /// Claude, Gemini, Codex (the bars' order), each in the popover's account order.
    private func lineSeries(_ s: StatsSummary) -> [LineSeries] {
        let order = model.accounts.map(\.account)
        let providerRank: [Provider] = [.claude, .gemini, .codex]
        let kept = TileGrouping.group(model.accounts, now: Date()).flatMap(\.members)
            .sorted { providerRank.firstIndex(of: $0.account.provider)! < providerRank.firstIndex(of: $1.account.provider)! }
        return kept.compactMap { state in
            guard let points = s.weeklyLines[state.account], !points.isEmpty else { return nil }
            let claudeIndex = order.firstIndex(of: state.account)
                .map { i in order[..<i].filter { $0.provider == .claude }.count } ?? 0
            return LineSeries(id: state.account, name: state.name,
                              color: Color(hex: Formatting.tileColorHex(provider: state.account.provider,
                                                                        claudeIndex: claudeIndex)),
                              points: points)
        }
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

// MARK: - Shared time axis

/// The x scale both charts share, so a day (month) sits at the same x in both: the domain spans the bar
/// buckets, both reserve the same trailing space (end labels of the lines) and equally wide y labels.
struct TimeAxis {
    let buckets: [Date]
    let monthly: Bool
    let calendar: Calendar

    static let trailing: CGFloat = 40
    static let yLabelWidth: CGFloat = 34

    var unit: Calendar.Component { monthly ? .month : .day }
    /// Line points: day ends for daily ranges, week peaks for `.all`.
    var pointUnit: Calendar.Component { monthly ? .weekOfYear : .day }

    var domain: ClosedRange<Date> {
        let start = buckets.first ?? calendar.startOfDay(for: Date())
        return start...end(of: buckets.last ?? start, unit: unit)
    }

    func end(of start: Date, unit: Calendar.Component) -> Date {
        calendar.date(byAdding: unit, value: 1, to: start) ?? start
    }

    /// Middle of a line point's bucket: under the center of the day's bar.
    func center(_ point: Date) -> Date {
        point.addingTimeInterval(end(of: point, unit: pointUnit).timeIntervalSince(point) / 2)
    }

    var scaleRange: PlotDimensionScaleRange { .plotDimension(startPadding: 0, endPadding: Self.trailing) }

    /// Labels centered under their buckets; the extra end date gives the last label its right neighbor.
    var xAxis: some AxisContent {
        AxisMarks(values: buckets + [domain.upperBound]) { value in
            if let date = value.as(Date.self), showsLabel(date) {
                AxisValueLabel(centered: true, collisionResolution: .disabled) {
                    Text(monthly ? Formatting.monthShort(date, calendar: calendar)
                                 : "\(calendar.component(.day, from: date))")
                }
            }
        }
    }

    /// Thin out day labels so 30 days stay readable.
    private func showsLabel(_ date: Date) -> Bool {
        guard let index = buckets.firstIndex(of: date) else { return false }
        let step = max(1, Int((Double(buckets.count) / 15).rounded(.up)))
        return (buckets.count - 1 - index) % step == 0
    }
}

/// A y axis label of fixed width, so both plot areas start at the same x.
private func yLabel(_ text: String) -> some View {
    Text(text).frame(width: TimeAxis.yLabelWidth, alignment: .trailing)
}

// MARK: - Legend pills

/// Pills that highlight their series: highlighted ones filled in the series color, the others outlined.
private struct PillLegend<Key: Hashable & Sendable>: View {
    let items: [(key: Key, name: String, color: Color)]
    @Binding var highlight: HighlightState<Key>

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(items, id: \.key) { item in
                let on = highlight.isHighlighted(item.key)
                Button { highlight.toggle(item.key) } label: {
                    HStack(spacing: 5) {
                        dot(item.color)
                        Text(item.name)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(on ? item.color.opacity(0.3) : .clear))
                    .overlay(Capsule().strokeBorder(on ? item.color : .white.opacity(0.22)))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .opacity(highlight.isDimmed(item.key) ? 0.6 : 1)
                .help(on ? "Hervorhebung aufheben" : "Hervorheben")
            }
        }
        .font(.system(size: 11.5))
        .lineLimit(1)
        .padding(.bottom, 6)
    }
}

/// Left-to-right rows that wrap.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                                      proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].indices.append(index)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}

// MARK: - Bars

private struct BarsChart: View {
    let bars: [(bucketStart: Date, byProvider: [Provider: Double])]
    let axis: TimeAxis
    @Binding var highlight: HighlightState<Provider>

    @State private var selected: Date?

    static let providers: [(provider: Provider, name: String, hex: String)] = [
        (.claude, "Claude", "#D97757"), (.gemini, "Gemini", "#4C8DF6"), (.codex, "Codex", "#10A37F"),
    ]
    private var calendar: Calendar { axis.calendar }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PillLegend(items: Self.providers.map { (key: $0.provider, name: $0.name, color: Color(hex: $0.hex)) },
                       highlight: $highlight)
            chart
        }
    }

    private var chart: some View {
        Chart {
            ForEach(bars, id: \.bucketStart) { bar in
                ForEach(Self.providers, id: \.provider) { p in
                    if let value = bar.byProvider[p.provider], value > 0 {
                        BarMark(x: .value("Zeitraum", bar.bucketStart, unit: axis.unit),
                                y: .value("Gegenwert", value))
                            .foregroundStyle(by: .value("Anbieter", p.name))
                            .opacity((highlight.isDimmed(p.provider) ? 0.2 : 1)
                                     * (selected == nil || selected == bar.bucketStart ? 1 : 0.55))
                    }
                }
            }
            if let selected, let bar = bars.first(where: { $0.bucketStart == selected }) {
                RuleMark(x: .value("Zeitraum", selected, unit: axis.unit))
                    .foregroundStyle(.clear)
                    .annotation(position: .top, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        tooltip(bar)
                    }
            }
        }
        .chartForegroundStyleScale(domain: Self.providers.map(\.name),
                                   range: Self.providers.map { Color(hex: $0.hex) })
        .chartLegend(.hidden)
        .chartXScale(domain: axis.domain, range: axis.scaleRange)
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel {
                    if let v = value.as(Double.self) { yLabel("$\(Int(v))") }
                }
            }
        }
        .chartXAxis { axis.xAxis }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            // A bar spans [bucketStart, next bucketStart).
                            selected = hoveredDate(location, proxy: proxy, geometry: geometry).flatMap {
                                guard $0 < axis.domain.upperBound else { return nil }
                                return StatsBuckets.bucket(containing: $0, starts: bars.map(\.bucketStart))
                            }
                        case .ended:
                            selected = nil
                        }
                    }
            }
        }
        .frame(height: 150)
    }

    private func tooltip(_ bar: (bucketStart: Date, byProvider: [Provider: Double])) -> some View {
        let total = bar.byProvider.values.reduce(0, +)
        let title = axis.monthly ? Formatting.monthTitle(bar.bucketStart, calendar: calendar)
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
}

private struct LinesChart: View {
    let series: [LineSeries]
    let axis: TimeAxis
    @Binding var highlight: HighlightState<AccountID>

    @State private var selected: Date?

    private var calendar: Calendar { axis.calendar }
    private var dates: [Date] { Array(Set(series.flatMap { $0.points.map(\.date) })).sorted() }
    private var maxPercent: Double { max(100, series.flatMap { $0.points.map(\.percent) }.max() ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if series.isEmpty {
                Text("Noch keine Limit-Werte aufgezeichnet")
                    .font(.system(size: 11)).opacity(0.6)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                PillLegend(items: series.map { (key: $0.id, name: $0.name, color: $0.color) },
                           highlight: $highlight)
                chart
                if series.contains(where: { $0.points.count < 2 }) {
                    Text("Limit-Verlauf wird seit Installation aufgezeichnet – Linien wachsen mit der Zeit.")
                        .font(.system(size: 10.5))
                        .opacity(0.55)
                        .padding(.top, 6)
                }
            }
        }
    }

    private func seriesKey(_ s: LineSeries) -> String { "\(s.id.provider.rawValue):\(s.id.key)" }

    private var chart: some View {
        Chart {
            // Only over the plotted days, so the end labels to its right never cross it.
            RuleMark(xStart: .value("Tag", axis.domain.lowerBound), xEnd: .value("Tag", axis.domain.upperBound),
                     y: .value("Limit", 100))
                .foregroundStyle(.white.opacity(0.35))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            ForEach(series) { s in
                let dimmed = highlight.isDimmed(s.id), strong = highlight.isHighlighted(s.id)
                ForEach(s.points, id: \.date) { p in
                    LineMark(x: .value("Tag", axis.center(p.date)), y: .value("Auslastung", p.percent),
                             series: .value("Account", seriesKey(s)))
                        .foregroundStyle(s.color)
                        .lineStyle(StrokeStyle(lineWidth: strong ? 3 : 2, lineCap: .round, lineJoin: .round))
                        .opacity(dimmed ? 0.2 : 1)
                    PointMark(x: .value("Tag", axis.center(p.date)), y: .value("Auslastung", p.percent))
                        .foregroundStyle(s.color)
                        .symbolSize(strong ? 64 : 36)
                        .opacity(dimmed ? 0.2 : 1)
                }
            }
            if let selected {
                RuleMark(x: .value("Tag", axis.center(selected)))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        tooltip(selected)
                    }
            }
        }
        .chartYScale(domain: 0...maxPercent)
        .chartXScale(domain: axis.domain, range: axis.scaleRange)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 50, 100]) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.08))
                AxisValueLabel { if let v = value.as(Int.self) { yLabel("\(v)%") } }
            }
        }
        .chartXAxis { axis.xAxis }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                ZStack(alignment: .topLeading) {
                    endLabels(proxy: proxy, geometry: geometry)
                    Rectangle().fill(.clear).contentShape(.rect)
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                selected = hoveredDate(location, proxy: proxy, geometry: geometry)
                                    .flatMap(point(containing:))
                            case .ended:
                                selected = nil
                            }
                        }
                }
            }
        }
        .frame(height: 140)
    }

    /// The recorded point whose bucket (day or week) contains `date`.
    private func point(containing date: Date) -> Date? {
        guard let start = StatsBuckets.bucket(containing: date, starts: dates),
              date < axis.end(of: start, unit: axis.pointUnit) else { return nil }
        return start
    }

    /// Latest value of every series in the reserved space right of the plotted days, nudged apart vertically.
    private func endLabels(proxy: ChartProxy, geometry: GeometryProxy) -> some View {
        let frame = proxy.plotFrame.map { geometry[$0] } ?? .zero
        let x = frame.minX + (proxy.position(forX: axis.domain.upperBound) ?? frame.width - TimeAxis.trailing) + 5
        let ends = series.compactMap { s in s.points.last.map { (series: s, percent: $0.percent) } }
        let wished = ends.map { frame.minY + (proxy.position(forY: $0.percent) ?? 0) }
        let ys = LabelLayout.nudge(wished.map(Double.init), minGap: 12,
                                   range: Double(frame.minY + 6)...Double(max(frame.minY + 6, frame.maxY - 6)))
        let width = TimeAxis.trailing - 5
        return ForEach(ends.indices, id: \.self) { i in
            Text(Formatting.percent(ends[i].percent).replacingOccurrences(of: " ", with: "\u{202F}"))
                .font(.system(size: 10, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(ends[i].series.color)
                .opacity(highlight.isDimmed(ends[i].series.id) ? 0.3 : 1)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: width, alignment: .leading)
                .position(x: x + width / 2, y: ys[i])
        }
        .allowsHitTesting(false)
    }

    private func tooltip(_ date: Date) -> some View {
        let title = axis.monthly ? "KW \(Formatting.isoWeek(date, calendar: calendar))"
                                 : Formatting.dayTitle(date, calendar: calendar)
        return Tooltip {
            Text(title).fontWeight(.bold)
            ForEach(series) { s in
                if let p = s.points.first(where: { $0.date == date }) {
                    HStack(spacing: 5) {
                        dot(s.color)
                        Text("\(s.name) \(Int(p.percent.rounded()))%")
                    }
                    .opacity(highlight.isDimmed(s.id) ? 0.55 : 1)
                }
            }
        }
    }
}
