import SwiftUI
import UsagebarCore

/// Content of the menu bar popover (640 pt, glass background).
struct PopoverView: View {
    let model: AppModel
    @State private var showingStats = false

    var body: some View {
        Group {
            if showingStats {
                StatsPlaceholder { showingStats = false }
            } else {
                overview
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 14)
        .frame(width: 640)
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.bottom, 14)
            if let problem = model.setupProblem {
                Text(problem).font(.callout).foregroundStyle(.orange).padding(.bottom, 10)
            }
            tileGrid
            if model.accounts.contains(where: { $0.account.provider == .claude }) {
                Text("Claude gesamt \(Formatting.money(model.totals.byProviderToday[.claude]?.usd ?? 0))")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
            }
            Text("äußerer Ring = 5‑h‑Session · innerer Ring = Woche")
                .font(.system(size: 11))
                .opacity(0.7)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            Divider().padding(.top, 12).padding(.bottom, 6)
            menu
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Formatting.money(model.totals.today.usd))
                            .font(.system(size: 28, weight: .bold))
                            .monospacedDigit()
                        Text("heute").font(.system(size: 12, weight: .medium)).opacity(0.65)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Formatting.money(model.totals.week.usd))
                            .font(.system(size: 15, weight: .semibold))
                            .monospacedDigit()
                        Text("diese Woche").font(.system(size: 12, weight: .medium)).opacity(0.65)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .glassEffect(.regular, in: .capsule)
                }
                .lineLimit(1)
                if model.totals.today.unpricedTokens > 0 {
                    Text("+ unbewertete Nutzung").font(.system(size: 11)).opacity(0.65)
                }
            }
            Spacer()
            RefreshButton(spinning: model.isRefreshing) {
                Task { await model.refresh() }
            }
        }
    }

    // MARK: Tiles

    private var tileGrid: some View {
        let tiles = Array(model.accounts.enumerated())
        let rows = stride(from: 0, to: tiles.count, by: 3).map { Array(tiles[$0..<min($0 + 3, tiles.count)]) }
        return Grid(horizontalSpacing: 10, verticalSpacing: 10) {
            ForEach(rows.indices, id: \.self) { r in
                GridRow {
                    ForEach(0..<3, id: \.self) { c in
                        if c < rows[r].count {
                            tile(index: rows[r][c].offset, state: rows[r][c].element)
                        } else {
                            Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                        }
                    }
                }
            }
        }
    }

    private func tile(index: Int, state: AccountState) -> some View {
        let provider = state.account.provider
        let claudeIndex = model.accounts[..<index].filter { $0.account.provider == .claude }.count
        let dollars: String? = switch provider {
        case .claude: nil
        case .codex: Formatting.money(model.totals.byProviderToday[.codex]?.usd ?? 0)
        case .gemini: model.totals.byProviderToday[.gemini].map { Formatting.money($0.usd) } ?? "–"
        }
        return AccountTile(state: state,
                           color: Color(hex: Formatting.tileColorHex(provider: provider, claudeIndex: claudeIndex)),
                           dollars: dollars,
                           now: model.lastUpdate ?? Date(),
                           calendar: model.calendar)
    }

    // MARK: Menu

    private var menu: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuRow(title: "Verlauf & Statistik", systemImage: "chart.bar.xaxis", trailing: "›") {
                showingStats = true
            }
            SettingsRow()
            MenuRow(title: "Beenden", systemImage: nil, trailing: "⌘Q") {
                NSApplication.shared.terminate(nil)
            }
            .keyboardShortcut("q")
            Text(footer)
                .font(.system(size: 11))
                .opacity(0.55)
                .padding(.horizontal, 8)
                .padding(.top, 6)
        }
    }

    private var footer: String {
        guard let last = model.lastUpdate, let next = model.nextUpdate else { return "noch nicht aktualisiert" }
        return "zuletzt aktualisiert \(Formatting.clock(last, calendar: model.calendar)) · "
            + "nächstes Update \(Formatting.clock(next, calendar: model.calendar))"
    }
}

// MARK: - Pieces

private struct RefreshButton: View {
    let spinning: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 13, weight: .semibold))
                .rotationEffect(.degrees(spinning ? 360 : 0))
                .animation(spinning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : .default,
                           value: spinning)
                .frame(width: 28, height: 28)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .disabled(spinning)
        .help("Jetzt aktualisieren")
    }
}

private struct MenuRow: View {
    let title: String
    let systemImage: String?
    let trailing: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let systemImage { Image(systemName: systemImage).frame(width: 16) }
                Text(title)
                Spacer()
                Text(trailing).font(.system(size: 12)).opacity(0.55)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(.rect)
            .background(hovering ? .white.opacity(0.14) : .clear, in: .rect(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SettingsRow: View {
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        MenuRow(title: "Einstellungen…", systemImage: "gearshape", trailing: "⌘,") {
            NSApplication.shared.activate()
            openSettings()
        }
        .keyboardShortcut(",")
    }
}

/// Stand-in for the statistics view (Task 10).
private struct StatsPlaceholder: View {
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Button(action: back) {
                Label("Verlauf", systemImage: "chevron.left")
                    .font(.system(size: 17, weight: .bold))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            Text("Verlauf & Statistik folgt.")
                .font(.callout)
                .opacity(0.65)
                .frame(maxWidth: .infinity, minHeight: 200)
        }
    }
}
