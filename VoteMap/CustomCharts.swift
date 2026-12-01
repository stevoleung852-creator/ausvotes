import SwiftUI

/// A chart someone made on the Economy page: any figures, any years. Saved on the device.
struct CustomChart: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var series: [String]
    /// First year shown, or nil for all years.
    var fromYear: Int?
    /// Put every figure on a 0–100 scale so figures in different units can be compared by shape.
    var scaled: Bool
    /// Bars instead of lines. Optional so charts saved before it existed still load.
    var bars: Bool? = nil

    static let maxSeries = 5
}

/// The saved charts, as JSON in UserDefaults.
enum CustomChartStore {
    static let key = "economy.customCharts"

    static func decode(_ raw: String) -> [CustomChart] {
        (try? JSONDecoder().decode([CustomChart].self, from: Data(raw.utf8))) ?? []
    }

    static func encode(_ charts: [CustomChart]) -> String {
        (try? String(data: JSONEncoder().encode(charts), encoding: .utf8) ?? "") ?? ""
    }
}

extension CustomChart {
    /// The chart's figures, cut to its years and, when `scaled`, rescaled 0–100 (the readout still shows real values).
    func resolved(_ all: [String: EconSeries]) -> [EconSeries] {
        let start = fromYear.flatMap { Calendar(identifier: .gregorian).date(from: DateComponents(year: $0, month: 1, day: 1)) }
        return series.compactMap { id in
            guard var s = all[id] else { return nil }
            if let start {
                let bars = s.bars.filter { $0.date >= start }
                s = EconSeries(id: s.id, title: s.title, chip: s.chip, unit: s.unit, points: s.points.filter { $0.date >= start },
                               step: s.step, format: s.format, latest: s.latest, freq: s.freq)
                s.bars = bars
            }
            guard scaled else { return s }
            let values = s.points.map(\.value)
            guard let lo = values.min(), let hi = values.max(), hi > lo else { return s }
            let original = s.format
            let scale = { (v: Double) in (v - lo) / (hi - lo) * 100 }
            var out = EconSeries(id: s.id, title: s.title, chip: s.chip, unit: "scaled 0–100",
                                 points: s.points.map { ($0.date, scale($0.value)) },
                                 step: s.step, format: { original(lo + $0 / 100 * (hi - lo)) }, latest: s.latest, freq: s.freq)
            out.bars = s.bars.map { ($0.date, scale($0.value)) }
            return out
        }
    }
}

/// A saved chart on the dashboard.
struct CustomChartCard: View {
    let chart: CustomChart
    let all: [String: EconSeries]
    let terms: [EconomyData.Term]
    /// When the economy figures were last rebuilt (economy.json "built"), for the "Last updated" line.
    var built: String? = nil
    @Binding var bars: Bool
    let onExpand: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let shown = chart.resolved(all)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(chart.name, systemImage: "chart.xyaxis.line").font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                ChartStyleButton(bars: $bars)
                Button { onExpand() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.body.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Show \(chart.name) full screen")
                Menu {
                    Button { onEdit() } label: { Label("Edit chart", systemImage: "pencil") }
                    Button(role: .destructive) { onDelete() } label: { Label("Delete chart", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.body.weight(.semibold))
                }
                .accessibilityLabel("Chart options")
            }
            if shown.isEmpty {
                Text("These figures aren't available here. Switch to Australia, or edit the chart.")
                    .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 120)
            } else {
                MultiSeriesChart(series: shown, terms: terms)
                    .environment(\.econChartHeight, 200)
                    .environment(\.econBars, bars)
                if chart.scaled {
                    Text("Each figure is scaled from its lowest (0) to its highest (100) value, to compare shapes. Tap the chart for real values.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                AskAIRow(prompt: AskAIPrompt(question: "I made a chart comparing these Australian figures. Is there a real link between them, or just a coincidence? What else could explain the trends, and how have governments of each side affected them?",
                                             context: shown.map(\.askAISummary)),
                         subtitle: "Is there a real link between these?")
                VStack(spacing: 0) {
                    ForEach(shown) { s in
                        HStack {
                            Circle().fill(s.color).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(s.title).font(.subheadline)
                                if !s.latest.isEmpty { Text(s.latest).font(.caption2).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text(s.points.last.map { s.format($0.value) } ?? "").font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 8)
                        if s.id != shown.last?.id { Divider() }
                    }
                }
                // Same footer as the built-in cards: where each figure comes from, and when the data was refreshed.
                Menu {
                    ForEach(shown) { s in
                        if let url = EconomySources.url(for: s.id) {
                            Link(destination: url) { Label("\(s.title): \(EconomySources.publisher(for: s.id))", systemImage: "arrow.up.right.square") }
                        }
                    }
                } label: {
                    Label("Official data", systemImage: "building.columns").font(.subheadline)
                }
            }
            if let checked = built.flatMap(EconomyData.builtText) {
                Label("Last updated \(checked) · checked for new figures daily", systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
    }
}

/// The tile that starts a new chart.
struct CreateChartTile: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill").font(.system(size: 34)).foregroundStyle(Color.accentColor)
                Text("Create your own chart").font(.headline)
                Text("Put any figures side by side, like rents and migration, or wages and inflation.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 180)
            .padding(16)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.accentColor.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// Make or change a chart: name, figures (from every section), years and scale, with a live preview.
struct CustomChartEditor: View {
    @State var chart: CustomChart
    let all: [String: EconSeries]
    let terms: [EconomyData.Term]
    let onSave: (CustomChart) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        NavigationStack {
            Form {
                // While searching, only the matching figures show, so they aren't hidden under the keyboard.
                if search.isEmpty {
                Section {
                    if chart.series.isEmpty {
                        Text("Pick up to \(CustomChart.maxSeries) figures below.").font(.subheadline).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 160)
                    } else {
                        MultiSeriesChart(series: chart.resolved(all), terms: terms)
                            .environment(\.econChartHeight, 180)
                            .listRowInsets(EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12))
                    }
                }
                Section("Name") {
                    TextField("Chart name", text: $chart.name)
                }
                Section {
                    Picker("Years", selection: yearsBinding) {
                        Text("All years").tag(0)
                        Text("Last 10 years").tag(10)
                        Text("Last 5 years").tag(5)
                        Text("Since 2013").tag(-2013)
                        Text("Since 2008").tag(-2008)
                    }
                    Toggle("Compare shapes on one scale", isOn: $chart.scaled)
                } footer: {
                    Text(chart.scaled
                         ? "Each figure runs from its lowest (0) to its highest (100), so figures in different units share one chart. Moving together doesn't mean one causes the other."
                         : "Figures in different units (like % and people) get a chart each, stacked.")
                }
                Section {
                    ForEach(chart.series, id: \.self) { id in
                        HStack {
                            Circle().fill(all[id]?.color ?? .gray).frame(width: 10, height: 10)
                            Text(all[id]?.title ?? id)
                        }
                    }
                    .onDelete { chart.series.remove(atOffsets: $0) }
                    .onMove { chart.series.move(fromOffsets: $0, toOffset: $1) }
                } header: {
                    Text("In this chart (\(chart.series.count) of \(CustomChart.maxSeries))")
                } footer: {
                    if !chart.series.isEmpty { Text("Swipe a figure to remove it.") }
                }
                }
                ForEach(EconomyCard.all) { card in
                    // Each figure once, in its home section (migration shows in Prices on the dashboard but lives in Population).
                    let ids = card.series.filter { all[$0] != nil && matches($0) && EconomyCard.section(of: $0) == card.title }
                    if !ids.isEmpty {
                        Section(card.title) {
                            ForEach(ids, id: \.self) { id in row(id) }
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search figures")
            .navigationTitle(chart.series.isEmpty && chart.name.isEmpty ? "New chart" : (chart.name.isEmpty ? "Chart" : chart.name))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var c = chart
                        if c.name.trimmingCharacters(in: .whitespaces).isEmpty {
                            c.name = c.series.compactMap { all[$0]?.chip }.joined(separator: " vs ")
                        }
                        onSave(c)
                        dismiss()
                    }
                    .disabled(chart.series.isEmpty)
                }
            }
        }
    }

    /// 0 = all years, positive = last N years, negative = since that year.
    private var yearsBinding: Binding<Int> {
        let thisYear = Calendar.current.component(.year, from: .now)
        return Binding {
            guard let y = chart.fromYear else { return 0 }
            if y == thisYear - 10 { return 10 }
            if y == thisYear - 5 { return 5 }
            return -y
        } set: { v in
            chart.fromYear = v == 0 ? nil : v > 0 ? thisYear - v : -v
        }
    }

    private func matches(_ id: String) -> Bool {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, let s = all[id] else { return true }
        return s.title.localizedCaseInsensitiveContains(q) || s.chip.localizedCaseInsensitiveContains(q)
    }

    private func row(_ id: String) -> some View {
        let on = chart.series.contains(id)
        let full = chart.series.count >= CustomChart.maxSeries
        return Button {
            if on { chart.series.removeAll { $0 == id } } else if !full { chart.series.append(id) }
        } label: {
            HStack {
                Circle().fill(all[id]?.color ?? .gray).frame(width: 10, height: 10)
                Text(all[id]?.title ?? id).foregroundStyle(on || !full ? .primary : .secondary)
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Color.accentColor : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!on && full)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}


/// A saved chart full screen, like the dashboard cards: prime minister labels, slide to read, bars or lines.
struct CustomChartFullScreen: View {
    let chart: CustomChart
    let data: EconomyData
    let all: [String: EconSeries]
    let terms: [EconomyData.Term]
    @Binding var bars: Bool
    @State private var on: [String]

    init(chart: CustomChart, data: EconomyData, all: [String: EconSeries], terms: [EconomyData.Term], bars: Binding<Bool>) {
        self.chart = chart; self.data = data; self.all = all; self.terms = terms
        _bars = bars
        _on = State(initialValue: chart.series)
    }

    var body: some View {
        let resolved = Dictionary(chart.resolved(all).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        CardFullScreen(card: EconomyCard(id: chart.id.uuidString, title: chart.name, symbol: "chart.xyaxis.line",
                                         series: chart.series, defaultOn: chart.series),
                       data: data, all: resolved, terms: terms, on: $on, bars: $bars)
    }
}
