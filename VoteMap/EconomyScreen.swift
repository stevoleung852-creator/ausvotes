import SwiftUI
import Charts

// MARK: - Data (built by tools/build_econ.py from RBA, ABS and ASIC)

struct EconomyData: Codable {
    struct Term: Codable, Identifiable, Equatable {
        let pm: String, party: Party, start: String, end: String?
        var id: String { pm + start }
    }
    struct RatePoint: Codable { let date: String, rate: Double }
    struct RateMove: Codable { let date: String, change: Double, pm: String, party: Party }
    struct CashRate: Codable {
        let points: [RatePoint], moves: [RateMove]
        let latest: RatePoint
    }
    struct YearValue: Codable, Identifiable {
        let fy: String, start: Int, value: Int, party: Party, pm: String
        let partialMonths: Int?
        var id: String { fy }
    }
    struct Migration: Codable {
        struct Latest: Codable { let to: String, value: Int }
        let years: [YearValue], latest12m: Latest
    }
    struct Insolvencies: Codable {
        let years: [YearValue]
        /// By industry and by state, from July 2021 (ASIC tables 1.2 and 1.3). Optional for older files.
        let byIndustry: Breakdown?
        let byState: Breakdown?
        /// Each state's yearly count from 2005–06 ([financial year start, companies]), ASIC's historical and current
        /// tables joined. Optional for older files.
        let stateYears: [String: [[Int]]]?
    }
    /// Companies entering external administration per category: per financial year and per month.
    struct Breakdown: Codable {
        struct Row: Codable, Identifiable, Hashable {
            let name: String
            /// One value per `fys`.
            let fy: [Int]
            /// One value per `months`.
            let monthly: [Int]
            var id: String { name }
        }
        /// "21-22" … ; the last may be part-way through.
        let fys: [String]
        /// How many of `fys` are complete.
        let completeFYs: Int
        /// "2021-07" …
        let months: [String]
        let rows: [Row]
    }
    struct Unemployment: Codable { let points: [RatePoint], latest: RatePoint }

    let fiscalUpdate: [FiscalMetric]?
    let terms: [Term]
    let cashRate: CashRate
    /// Monthly unemployment rate. Optional so older data files still load.
    let unemployment: Unemployment?
    let migration: Migration
    let insolvencies: Insolvencies
    /// When the figures were last downloaded: "2026-11-28T03:04:00+11:00" (older files: just the date).
    let built: String

    /// "Sat 28 Nov 2026, 3:04 am" (or just the day for older files).
    static func builtText(_ built: String) -> String? {
        let full = ISO8601DateFormatter(); full.formatOptions = [.withInternetDateTime]
        if let d = full.date(from: built) {
            return d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year().hour().minute())
        }
        let day = ISO8601DateFormatter(); day.formatOptions = [.withFullDate]
        return day.date(from: built).map { $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()) }
    }
    let sources: [String: String]
    /// Further indicators (inflation, wages, housing, jobs, GDP, budget, dollar, trade), built by
    /// tools/build_indicators.py. Optional so older data files still load.
    let indicators: [Indicator]?
    /// Each figure by state, industry or category ({figure id: [split]}), built by tools/build_breakdowns.py.
    /// Optional so older data files still load.
    let breakdowns: [String: [Split]]?
    /// Spending by category under Labor and the Coalition, built by tools/build_spending.py. Optional so older
    /// data files still load.
    let spendingCompare: SpendingCompare?
    /// The dashboard's sections, figures, colours and links, from tools/data/economy_layout.json, so they can change
    /// without an app update. Optional: the app falls back to its built-in layout.
    let layout: Layout?
    /// Major tax changes by government, for the Home page (tools/data/tax_changes.json). Optional for older files.
    let taxChanges: TaxChanges?
    /// Measurable federal election promises, checked against these figures (tools/data/promises.json).
    let promises: PromiseData?
    /// Every government's promises (tools/data/promises/*.json): federal and state, current and past.
    let promiseGovernments: [PromiseData]?
    /// Freedom of Information requests about each promise, by promise id (tools/data/promise_foi.json).
    let promiseFOI: [String: [FOIRequest]]?

    struct Layout: Codable {
        struct Card: Codable {
            let id: String
            let title: String
            let symbol: String
            let series: [String]
            let defaultOn: [String]
        }
        let cards: [Card]?
        /// Figure id -> hex colour ("#FF9F0A").
        let colors: [String: String]?
        /// Figure id -> [publisher, url].
        let links: [String: [String]]?
        let linesWithBars: [String]?
        let ownScale: [String]?
    }

    /// One way of breaking a figure down (by state, industry...), with each row's history.
    struct Split: Codable, Identifiable {
        struct Row: Codable, Identifiable {
            let name: String
            let points: [Indicator.Point]
            /// Overrides the split's suffix for this row (currencies: " CNY", " JPY"...).
            let suffix: String?
            /// The ABS's trend (smoothed) series, where it doesn't publish seasonally adjusted (the territories' jobs).
            var trend: Bool? = nil
            var isTrend: Bool { trend == true }
            var id: String { name }
            var latest: Indicator.Point? { points.last }
            /// The figure about a year before the latest one.
            var yearEarlier: Indicator.Point? {
                guard let last = points.last else { return nil }
                let target = Calendar.current.date(byAdding: .day, value: -350, to: isoDate(last.date)) ?? .distantPast
                return points.last { isoDate($0.date) <= target }
            }
        }
        let label: String
        /// "M", "Q", "FY" or "Y" (calendar year).
        let freq: String
        let decimals: Int
        let prefix: String
        let suffix: String
        /// "pts": change on a year earlier in points (rates); "pct": percentage change (levels).
        let change: String
        /// Which way is better ("up" or "down") for colouring the change; nil when neither is.
        let good: String?
        let note: String
        let source: String
        /// Same unit as the national figure, so its trend can be drawn alongside.
        let national: Bool
        let rows: [Row]
        var id: String { label }

        func format(_ v: Double, row: Row) -> String {
            // A minus sign goes before the "$" ("−$13.4bn", not "$-13.4bn").
            (v < 0 && !prefix.isEmpty ? "−" : "") + prefix
                + (prefix.isEmpty ? v : abs(v)).formatted(.number.precision(.fractionLength(decimals))) + (row.suffix ?? suffix)
        }
    }

    func indicator(_ id: String?) -> Indicator? { id.flatMap { id in indicators?.first { $0.id == id } } }

    /// A time series with what it means and where it's from.
    struct Indicator: Codable, Identifiable {
        struct Point: Codable {
            let date: String
            let value: Double
            /// Second figure for the readout, e.g. the budget balance in $bn alongside % of GDP.
            let extra: Double?
            init(from decoder: Decoder) throws {
                var c = try decoder.unkeyedContainer()
                date = try c.decode(String.self)
                value = try c.decode(Double.self)
                extra = c.isAtEnd ? nil : try c.decodeIfPresent(Double.self)
            }
            func encode(to encoder: Encoder) throws {
                var c = encoder.unkeyedContainer()
                try c.encode(date); try c.encode(value)
                if let extra { try c.encode(extra) }
            }
        }
        let id: String
        let group: String
        let title: String
        let chip: String
        let prefix: String?
        let suffix: String?
        let decimals: Int
        /// "average" over each PM's time, or "change" from the start to the end of it.
        let mode: String
        /// M, Q or FY.
        let freq: String
        /// "bars" for financial-year figures, otherwise a line.
        let style: String?
        /// Another indicator drawn as a dashed line for comparison (wages against inflation).
        let compare: String?
        let compareLabel: String?
        let unitLabel: String?
        let extraLabel: String?
        let subtitle: String
        let context: String
        let source: String
        let points: [Point]

        func format(_ v: Double) -> String {
            (v < 0 ? "-" : "") + (prefix ?? "") + String(format: "%.\(decimals)f", abs(v)) + (suffix ?? "")
        }
        /// Short form for the chart's axis.
        func axis(_ v: Double, step: Double) -> String {
            let short = (suffix ?? "").replacingOccurrences(of: "% of GDP", with: "%").replacingOccurrences(of: " US¢", with: "¢")
            let d = (v * 100).rounded() / 100 == v.rounded() ? 0 : ((v * 10).rounded() == v * 10 ? 1 : 2)
            return (v < 0 ? "-" : "") + (prefix ?? "") + String(format: "%.\(d)f", abs(v)) + short
        }
        /// "2024–25", "Sep 2026", "Oct 2026".
        func label(_ p: Point) -> String {
            if freq == "FY", let y = Int(p.date.prefix(4)) { return "\(y - 1)–\(String(y).suffix(2))" }
            if freq == "Y" { return String(p.date.prefix(4)) }
            return monthYear(p.date)
        }
        /// When a point counts for: a financial or calendar year counts under whoever held office mid-year.
        func when(_ p: Point) -> Date {
            freq == "FY" || freq == "Y" ? isoDate(p.date).addingTimeInterval(-182 * 86_400) : isoDate(p.date)
        }
    }
}

// Formatters are slow to create, so make each once (charts parse thousands of dates per redraw).
nonisolated(unsafe) private let isoFormatter: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
    f.timeZone = TimeZone(identifier: "Australia/Sydney")
    return f
}()
nonisolated(unsafe) private let monthYearFormatter: DateFormatter = {
    let f = DateFormatter(); f.dateFormat = "MMM yyyy"; f.locale = Locale(identifier: "en_AU")
    return f
}()

private func isoDate(_ s: String) -> Date { isoFormatter.date(from: s) ?? .now }

private func monthYear(_ s: String) -> String { monthYearFormatter.string(from: isoDate(s)) }

private func compact(_ n: Int) -> String {
    abs(n) >= 100_000 ? "\(Int((Double(n) / 1000).rounded()))k"
        : abs(n) >= 1000 ? String(format: "%.1fk", Double(n) / 1000).replacingOccurrences(of: ".0k", with: "k") : "\(n)"
}

// MARK: - Screen

/// One thing the Economy page can show: the original four, or any indicator in the data.
struct EconomyItem: Identifiable, Hashable {
    let id: String
    let chip: String
    let title: String
    let group: String
}

/// Which indicators show, in what order (same idea as Customise Home). Comma-separated ids.
enum EconomyLayout {
    static let orderKey = "economy.order"
    static let hiddenKey = "economy.hidden"
    static let builtIns: [EconomyItem] = [
        .init(id: "cashRate", chip: "Cash rate", title: "RBA cash rate", group: "Interest rates"),
        .init(id: "unemployment", chip: "Unemployment", title: "Unemployment rate", group: "Jobs"),
        .init(id: "migration", chip: "Migration", title: "Net overseas migration", group: "Population"),
        .init(id: "insolvencies", chip: "Insolvencies", title: "Company insolvencies", group: "Business"),
    ]
    /// Every figure in the order of the dashboard's sections.
    static var defaultOrder: [String] { EconomyCard.all.flatMap(\.series).reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
    static var groupOrder: [String] { ["Topics"] + EconomyCard.all.map(\.title) }

    static func all(_ data: EconomyData) -> [EconomyItem] {
        var items = builtIns.filter { $0.id != "unemployment" || data.unemployment != nil }
        items += (data.indicators ?? []).map { EconomyItem(id: $0.id, chip: $0.chip, title: $0.title, group: $0.group) }
        items = items.map { EconomyItem(id: $0.id, chip: $0.chip, title: $0.title, group: EconomyCard.section(of: $0.id) ?? $0.group) }
        let rank = Dictionary(uniqueKeysWithValues: defaultOrder.enumerated().map { ($1, $0) })
        return items.sorted { (rank[$0.id] ?? 999) < (rank[$1.id] ?? 999) }
    }
    static func ordered(_ data: EconomyData, order: String) -> [EconomyItem] {
        let all = all(data)
        var out = HomeLayout.ids(order).compactMap { id in all.first { $0.id == id } }
        out += all.filter { !out.contains($0) }
        return out
    }
    static func visible(_ data: EconomyData, order: String, hidden: String) -> [EconomyItem] {
        let h = Set(HomeLayout.ids(hidden))
        return ordered(data, order: order).filter { !h.contains($0.id) }
    }
}

/// One indicator in depth: its chart, how it went under each prime minister, context and the official source.
struct EconomyDetailView: View {
    let data: EconomyData
    let item: EconomyItem
    @State private var fullScreen: EconomyItem?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.openURL) private var openURL
    @Environment(DataStore.self) private var store

    var body: some View {
        Group {
            if sizeClass == .regular {
                // Wide screens (iPad, unfolded iPhone Duo): chart on the left, the prime-minister
                // breakdown on the right, half each (on the Duo the split sits on the fold).
                GeometryReader { geo in
                    let total = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
                    HStack(spacing: 0) {
                        List {
                            headlineSection(item)
                            chartSection(data, item)
                            keepInMindSection(data, item)
                        }
                        .contentMargins(.trailing, 24, for: .scrollContent)
                        List {
                            breakdownSection(data, item)
                            byPMSection(data, item)
                        }
                            .contentMargins(.leading, 24, for: .scrollContent)
                            .frame(width: max(300, total / 2 - geo.safeAreaInsets.trailing))
                            .overlay(alignment: .leading) { Divider().ignoresSafeArea() }
                    }
                }
            } else {
                List {
                    headlineSection(item)
                    chartSection(data, item)
                    breakdownSection(data, item)
                    byPMSection(data, item)
                    keepInMindSection(data, item)
                }
            }
        }
        // No title in the bar: the chart's own heading already names the figure.
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(item: $fullScreen) { item in EconomyFullScreen(data: data, item: item) }
    }

    // MARK: Sections

    @ViewBuilder
    private func chartSection(_ data: EconomyData, _ item: EconomyItem) -> some View {
        Section {
            economyChart(data, item)
            HStack {
                PartyKey()
                Spacer(minLength: 8)
                Button { fullScreen = item } label: {
                    Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right")
                        .labelStyle(.iconOnly).font(.body.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Show \(item.title) full screen")
            }
            PressHint()
        } header: {
            Text("Since 2006")
        } footer: {
            Text(subtitle(data, item))
        }
    }

    /// The headline: the latest figure, how it changed on a year earlier, and the high and low since 2006.
    @ViewBuilder
    private func headlineSection(_ item: EconomyItem) -> some View {
        if let s = store.econSeries[item.id] { Section { EconomyHeadline(series: s, title: item.title) } }
    }

    @ViewBuilder
    private func byPMSection(_ data: EconomyData, _ item: EconomyItem) -> some View {
        Section("By prime minister") {
            switch item.id {
            case "cashRate": RateMovesByPM(data: data)
            case "unemployment":
                if let u = data.unemployment { UnemploymentByPM(data: u, terms: data.terms) }
            case "migration": AveragesByPM(years: data.migration.years, terms: data.terms, perYear: "people a year")
            case "insolvencies": AveragesByPM(years: data.insolvencies.years, terms: data.terms, perYear: "a year")
            default:
                if let ind = data.indicator(item.id) { IndicatorByPM(ind: ind, terms: data.terms) }
            }
        }
    }

    /// Insolvencies by industry or by state, in one card with a switch.
    @ViewBuilder
    private func breakdownSection(_ data: EconomyData, _ item: EconomyItem) -> some View {
        if item.id == "insolvencies", let ind = data.insolvencies.byIndustry, let st = data.insolvencies.byState {
            BreakdownSection(industry: ind, state: st)
        } else if let splits = data.breakdowns?[item.id], !splits.isEmpty {
            SplitSection(splits: splits, national: store.econSeries[item.id], title: item.title)
        }
    }

    @ViewBuilder
    private func keepInMindSection(_ data: EconomyData, _ item: EconomyItem) -> some View {
        Section {
            Text(context(data, item)).font(.footnote)
            Text("Source: \(source(data, item))").font(.caption).foregroundStyle(.secondary)
            if let url = EconomySources.url(for: item.id) {
                Button { openURL(url) } label: {
                    Label("Official data: \(EconomySources.publisher(for: item.id))", systemImage: "building.columns")
                }
            }
        } header: {
            Text("Keep in mind")
        }
    }

    private func subtitle(_ d: EconomyData, _ item: EconomyItem) -> String {
        switch item.id {
        case "cashRate":
            return "The Reserve Bank's official cash rate target since 2006, shaded by the party in government. Now \(String(format: "%.2f", d.cashRate.latest.rate))% (since \(monthYear(d.cashRate.latest.date)))."
        case "unemployment":
            guard let u = d.unemployment else { return "" }
            return "Share of people in the labour force who are out of work and looking for a job, each month since 2006 (seasonally adjusted), shaded by the party in government. Now \(String(format: "%.1f", u.latest.rate))% (\(monthYear(u.latest.date)))."
        case "migration":
            return "People arriving to live in Australia minus people leaving, per financial year (July–June). Latest 12 months to \(monthYear(d.migration.latest12m.to)): \(d.migration.latest12m.value.formatted())."
        case "insolvencies":
            let partial = d.insolvencies.years.last?.partialMonths.map { " The last bar is only \($0) months so far." } ?? ""
            return "Companies entering external administration for the first time, per financial year.\(partial)"
        default:
            guard let ind = d.indicator(item.id), let last = ind.points.last else { return "" }
            return "\(ind.subtitle) Latest: \(ind.format(last.value))\(ind.unitLabel.map { " \($0)" } ?? "") (\(ind.label(last)))."
        }
    }

    private func context(_ d: EconomyData, _ item: EconomyItem) -> String {
        switch item.id {
        case "cashRate":
            "The Reserve Bank sets interest rates independently of the government, responding to inflation, wages, jobs and world conditions. Government spending is one input among many, so a rise or cut under a prime minister doesn't mean they caused it."
        case "unemployment":
            "Unemployment moves with the world economy, interest rates and events like the 2008 financial crisis and COVID, as well as government policy. The ABS updates it every month and revises recent months slightly. Someone counts as unemployed only if they have no paid work and are actively looking."
        case "migration":
            "Much of net overseas migration — students, New Zealand citizens, returning Australians, visa processing times, and world events like COVID — sits outside the government's annual planning caps. Each year is shown under the party in office for most of it. Recent years are subject to ABS revision."
        case "insolvencies":
            "Insolvencies follow the economy, interest rates and tax enforcement. COVID support and a pause on tax-debt recovery held numbers down in 2020–22, so part of the later rise is catch-up. Australia also has far more registered companies now (about 3.5 million vs 2 million in 2012), so the share failing has not risen as much as the count. Business costs rose at the same time (see the Interest rates and Incomes sections). Over the past 20 years, insolvencies have tracked business loan rates most closely, rising and falling with borrowing costs. Bigger minimum wage rises have often come a year before more insolvencies, though over few years. Business electricity prices don't line up with insolvencies. None of this shows how much each one caused."
        default:
            d.indicator(item.id)?.context ?? ""
        }
    }

    private func source(_ d: EconomyData, _ item: EconomyItem) -> String {
        if let ind = d.indicator(item.id) { return ind.source }
        return d.sources[item.id] ?? ""
    }
}

private struct PartyKey: View {
    /// A state's premiers (or chief ministers); nil for the federal Coalition and Labor key.
    var terms: [EconomyData.Term]? = nil

    /// Parties in government from 2006 (the charts' range), in the order they first governed.
    private var parties: [Party] {
        guard let terms else { return [.coalition, .ALP] }
        var seen: [Party] = []
        for t in terms where (t.end ?? "9999") >= "2006-01-01" && !seen.contains(t.party) { seen.append(t.party) }
        return seen
    }

    var body: some View {
        let list = parties
        HStack(spacing: 14) {
            ForEach(list) { p in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 12, height: 8)
                    Text(label(p) + (list.count == 1 ? " in government throughout" : "")).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func label(_ p: Party) -> String {
        switch p {
        case .coalition: "Coalition (Liberal–National)"
        case .LIB: "Liberal"
        case .LNP: "Liberal National"
        case .CLP: "Country Liberal"
        case .NAT: "Nationals"
        default: p.name
        }
    }
}

/// What a state calls its head of government, for chart readouts ("PM", "Premier", "Chief Minister").
private struct LeaderTitleKey: EnvironmentKey { static let defaultValue = "PM" }
extension EnvironmentValues {
    var econLeaderTitle: String { get { self[LeaderTitleKey.self] } set { self[LeaderTitleKey.self] = newValue } }
}

// MARK: - Charts

private struct CashRateChart: View {
    @Environment(\.econChartHeight) private var chartHeight
    @Environment(\.econPMLabels) private var pmLabels
    @Environment(\.econChartWidth) private var chartWidth
    let data: EconomyData
    @State private var selected: Date?

    /// Rate in force on a date, when it started, and who was PM.
    private func info(at d: Date) -> (rate: Double, since: String, term: EconomyData.Term?) {
        let p = data.cashRate.points.last { isoDate($0.date) <= d } ?? data.cashRate.points[0]
        let t = data.terms.last { isoDate($0.start) <= d }
        return (p.rate, p.date, t)
    }

    var body: some View {
        let end = Date.now
        let points = data.cashRate.points.map { (isoDate($0.date), $0.rate) } + [(end, data.cashRate.latest.rate)]
        Chart {
            ForEach(data.terms) { t in
                RectangleMark(xStart: .value("From", max(isoDate(t.start), isoDate("2006-01-01"))),
                              xEnd: .value("To", t.end.map(isoDate) ?? end))
                    .foregroundStyle(t.party.color.opacity(0.18))
                    .annotation(position: .overlay, alignment: .top) {
                        if pmLabels {
                            PMLabel(name: t.pm, width: termWidth(t, from: isoDate("2006-01-01"), to: end, chartWidth: chartWidth))
                        }
                    }
            }
            CovidBand()
            ForEach(Array(points.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Date", p.0), y: .value("Cash rate", p.1))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let d = selected {
                let i = info(at: d)
                RuleMark(x: .value("Selected", d))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .topTrailing, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartReadout {
                            Text(d.formatted(.dateTime.month(.abbreviated).year())).fontWeight(.semibold)
                            Text("\(String(format: "%.2f", i.rate))% cash rate").monospacedDigit()
                            Text("since \(monthYear(i.since))").foregroundStyle(.secondary)
                            if let t = i.term {
                                ReadoutRow(color: t.party.color, label: "PM", value: t.pm)
                            }
                        }
                    }
                PointMark(x: .value("Selected", d), y: .value("Rate", i.rate))
                    .symbolSize(40).foregroundStyle(.primary)
            }
        }
        .pressAndHoldSelection($selected)
        .chartYAxis { AxisMarks(values: .stride(by: 2)) { v in
            AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text("\(Int(d))%") } }
        } }
        .chartXAxis { AxisMarks(values: .stride(by: .year, count: 4)) { _ in
            AxisGridLine(); AxisValueLabel(format: .dateTime.year())
        } }
        .frame(height: chartHeight)
        .padding(.top, 4)
        .accessibilityLabel("Cash rate from \(data.cashRate.points.first?.rate ?? 0)% in 2006 to \(data.cashRate.latest.rate)% now")
    }
}

private struct YearBars: View {
    @Environment(\.econChartHeight) private var chartHeight
    @Environment(\.econPMLabels) private var pmLabels
    @Environment(\.econChartWidth) private var chartWidth
    let years: [EconomyData.YearValue]
    let terms: [EconomyData.Term]
    let unit: String
    @State private var selected: String?

    /// Fit the bars with a little headroom for the labels (and include negatives only if any).
    private var yDomain: ClosedRange<Int> {
        let lo = years.map(\.value).min() ?? 0, hi = years.map(\.value).max() ?? 1
        return min(0, Int(Double(lo) * 1.3))...Int(Double(hi) * (pmLabels ? 1.25 : 1.12))
    }

    var body: some View {
        Chart {
            ForEach(years) { y in
                BarMark(x: .value("Year", y.fy), y: .value(unit, y.value))
                    .foregroundStyle(y.party.color.opacity(y.partialMonths == nil ? 1 : 0.35))
                    .opacity(selected == nil || selected == y.fy ? 1 : 0.4)
                    .annotation(position: y.value >= 0 ? .top : .bottom, spacing: 2) {
                        if selected == nil,
                           y == years.max(by: { $0.value < $1.value }) || y == years.min(by: { $0.value < $1.value }) {
                            Text(compact(y.value)).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        }
                    }
            }
            if pmLabels {
                let top = Int(Double(years.map(\.value).max() ?? 1) * 1.1)
                ForEach(pmRuns(years.map { (label: $0.fy, pm: $0.pm) }), id: \.label) { run in
                    PointMark(x: .value("Year", run.label), y: .value(unit, top))
                        .opacity(0)
                        .annotation(position: .overlay) {
                            PMLabel(name: run.pm, width: chartWidth * CGFloat(run.count) / CGFloat(max(years.count, 1)))
                        }
                }
            }
            if let fy = selected, let y = years.first(where: { $0.fy == fy }) {
                RuleMark(x: .value("Year", fy))
                    .foregroundStyle(.clear)
                    .annotation(position: .topTrailing, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartReadout {
                            Text("20\(y.fy.prefix(2))–\(y.fy.suffix(2))").fontWeight(.semibold)
                            Text("\(y.value.formatted()) \(unit)").monospacedDigit()
                            if let m = y.partialMonths {
                                Text("first \(m) months only").foregroundStyle(.secondary)
                            }
                            ReadoutRow(color: y.party.color, label: "PM", value: y.pm)
                        }
                    }
            }
        }
        .pressAndHoldSelection($selected)
        .chartXAxis { AxisMarks { v in
            if let s = v.as(String.self), let i = years.firstIndex(where: { $0.fy == s }), i % 4 == 0 {
                AxisValueLabel { Text(s) }
            }
        } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in
            AxisGridLine(); AxisValueLabel { if let d = v.as(Int.self) { Text(compact(d)) } }
        } }
        .chartYScale(domain: yDomain)
        .frame(height: chartHeight)
        .padding(.top, 4)
    }
}

extension EconomyData.YearValue: Equatable {
    static func == (a: Self, b: Self) -> Bool { a.fy == b.fy }
}

// MARK: - By PM

private struct PMRow<Trailing: View>: View {
    let pm: String
    let party: Party
    let period: String
    @ViewBuilder let trailing: Trailing
    var body: some View {
        HStack {
            RoundedRectangle(cornerRadius: 2).fill(party.color).frame(width: 4, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(pm).font(.subheadline.weight(.semibold))
                Text(period).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            trailing
        }
        .accessibilityElement(children: .combine)
    }
}

private func period(_ t: EconomyData.Term) -> String {
    let y1 = max(String(t.start.prefix(4)), "2006")
    guard let end = t.end else { return "\(y1)–now" }
    let y2 = String(end.prefix(4))
    return y1 == y2 ? y1 : "\(y1)–\(y2)"
}

private struct RateMovesByPM: View {
    let data: EconomyData
    var body: some View {
        ForEach(data.terms.reversed()) { t in
            let moves = data.cashRate.moves.filter {
                $0.date >= t.start && (t.end == nil || $0.date < t.end!)
            }
            let up = moves.filter { $0.change > 0 }.count, down = moves.filter { $0.change < 0 }.count
            PMRow(pm: t.pm, party: t.party, period: period(t)) {
                HStack(spacing: 10) {
                    Label("\(up)", systemImage: "arrow.up").foregroundStyle(up > 0 ? .primary : .secondary)
                    Label("\(down)", systemImage: "arrow.down").foregroundStyle(down > 0 ? .primary : .secondary)
                }
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .accessibilityLabel("\(up) rate rises, \(down) rate cuts")
            }
        }
        Text("Rises and cuts while each was prime minister. Howard's count covers 2006–07 only.")
            .font(.caption).foregroundStyle(.secondary)
    }
}

private struct AveragesByPM: View {
    let years: [EconomyData.YearValue]
    let terms: [EconomyData.Term]
    let perYear: String
    var body: some View {
        // Merge Rudd's two terms; full years only.
        let full = years.filter { $0.partialMonths == nil }
        let terms = Array(terms)
        // Newest first, by the latest financial year counted for each PM (Rudd's years are 2007–10).
        let order = Dictionary(grouping: full, by: \.pm)
            .map { ($0.key, $0.value.map(\.start).max() ?? 0) }
            .sorted { $0.1 > $1.1 }.map(\.0)
        ForEach(order, id: \.self) { pm in
            let ys = full.filter { $0.pm == pm }
            if let t = terms.first(where: { $0.pm == pm }), !ys.isEmpty {
                let avg = ys.reduce(0) { $0 + $1.value } / ys.count
                PMRow(pm: pm, party: t.party, period: "\(ys.count) financial \(ys.count == 1 ? "year" : "years")") {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(compact(avg)).font(.subheadline.monospacedDigit().weight(.semibold))
                        Text("avg \(perYear)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Text("Each financial year is counted under the prime minister in office for most of it.")
            .font(.caption).foregroundStyle(.secondary)
    }
}


// MARK: - Unemployment

private struct UnemploymentChart: View {
    @Environment(\.econChartHeight) private var chartHeight
    @Environment(\.econPMLabels) private var pmLabels
    @Environment(\.econChartWidth) private var chartWidth
    let data: EconomyData.Unemployment
    let terms: [EconomyData.Term]
    @State private var selected: Date?

    private func point(at d: Date) -> EconomyData.RatePoint {
        data.points.last { isoDate($0.date) <= d } ?? data.points[0]
    }

    var body: some View {
        let end = isoDate(data.latest.date)
        Chart {
            ForEach(terms) { t in
                RectangleMark(xStart: .value("From", max(isoDate(t.start), isoDate("2006-01-01"))),
                              xEnd: .value("To", t.end.map(isoDate) ?? end))
                    .foregroundStyle(t.party.color.opacity(0.18))
                    .annotation(position: .overlay, alignment: .top) {
                        if pmLabels {
                            PMLabel(name: t.pm, width: termWidth(t, from: isoDate("2006-01-01"), to: end, chartWidth: chartWidth))
                        }
                    }
            }
            CovidBand()
            ForEach(data.points, id: \.date) { p in
                LineMark(x: .value("Month", isoDate(p.date)), y: .value("Unemployment", p.rate))
                    .foregroundStyle(.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let d = selected {
                let p = point(at: d)
                let t = terms.last { isoDate($0.start) <= isoDate(p.date) }
                RuleMark(x: .value("Selected", isoDate(p.date)))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .topTrailing, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartReadout {
                            Text(monthYear(p.date)).fontWeight(.semibold)
                            Text("\(String(format: "%.1f", p.rate))% unemployed").monospacedDigit()
                            if let t { ReadoutRow(color: t.party.color, label: "PM", value: t.pm) }
                        }
                    }
                PointMark(x: .value("Selected", isoDate(p.date)), y: .value("Rate", p.rate))
                    .symbolSize(40).foregroundStyle(.primary)
            }
        }
        .pressAndHoldSelection($selected)
        .chartYScale(domain: 0...max(8, (data.points.map(\.rate).max() ?? 8).rounded(.up)))
        .chartYAxis { AxisMarks(values: .stride(by: 2)) { v in
            AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text("\(Int(d))%") } }
        } }
        .chartXAxis { AxisMarks(values: .stride(by: .year, count: 4)) { _ in
            AxisGridLine(); AxisValueLabel(format: .dateTime.year())
        } }
        .frame(height: chartHeight)
        .padding(.top, 4)
        .accessibilityLabel("Unemployment rate from \(data.points.first?.rate ?? 0)% in 2006 to \(data.latest.rate)% now")
    }
}

/// Unemployment when each prime minister started and when they left (or now), newest first.
private struct UnemploymentByPM: View {
    let data: EconomyData.Unemployment
    let terms: [EconomyData.Term]

    private func rate(on s: String) -> Double? {
        (data.points.last { $0.date <= s } ?? data.points.first)?.rate
    }

    var body: some View {
        ForEach(terms.reversed()) { t in
            if let a = rate(on: max(t.start, "2006-01-01")), let b = rate(on: t.end ?? data.latest.date) {
                let change = b - a
                PMRow(pm: t.pm, party: t.party, period: period(t)) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(String(format: "%.1f", a))% → \(String(format: "%.1f", b))%")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                        Text(abs(change) < 0.05 ? "no change"
                             : "\(change > 0 ? "up" : "down") \(String(format: "%.1f", abs(change))) pts")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Text("Rate at the start and end of each term (or the latest month). Howard's covers 2006–07 only.")
            .font(.caption).foregroundStyle(.secondary)
    }
}


// MARK: - Any indicator

private struct IndicatorChart: View {
    @Environment(\.econChartHeight) private var chartHeight
    @Environment(\.econPMLabels) private var pmLabels
    @Environment(\.econChartWidth) private var chartWidth
    let ind: EconomyData.Indicator
    let terms: [EconomyData.Term]
    let compare: EconomyData.Indicator?
    @State private var selected: Date?
    @State private var selectedYear: String?

    private func term(at d: Date) -> EconomyData.Term? { terms.last { isoDate($0.start) <= d } }

    var body: some View {
        if ind.style == "bars" { bars } else { line }
    }

    // A line over time, shaded by the party in government, with an optional dashed comparison line.
    private var line: some View {
        let pts = ind.points.map { (isoDate($0.date), $0.value) }
        let start = pts.first?.0 ?? isoDate("2006-01-01"), end = pts.last?.0 ?? .now
        let cmp = (compare?.points ?? []).map { (isoDate($0.date), $0.value) }.filter { $0.0 >= start }
        let values = pts.map(\.1) + cmp.map(\.1)
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * 0.08, 0.05)
        let bottom = lo >= 0 && lo < (hi - lo) * 0.5 ? 0 : lo - pad
        let step = niceStep((hi + pad - bottom) / 4)
        let years = Calendar.current.dateComponents([.year], from: start, to: end).year ?? 10
        return Chart {
            ForEach(terms) { t in
                let s = max(isoDate(t.start), start), e = t.end.map(isoDate) ?? end
                if e > s {
                    RectangleMark(xStart: .value("From", s), xEnd: .value("To", e))
                        .foregroundStyle(t.party.color.opacity(0.18))
                        .annotation(position: .overlay, alignment: .top) {
                            if pmLabels { PMLabel(name: t.pm, width: termWidth(t, from: start, to: end, chartWidth: chartWidth)) }
                        }
                }
            }
            if lo < 0 { RuleMark(y: .value("Zero", 0)).foregroundStyle(.secondary.opacity(0.6)) }
            CovidBand()
            ForEach(Array(cmp.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Date", p.0), y: .value("Value", p.1), series: .value("Series", "compare"))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                LineMark(x: .value("Date", p.0), y: .value("Value", p.1), series: .value("Series", "main"))
                    .foregroundStyle(.primary)
                    .lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let d = selected, let p = ind.points.last(where: { isoDate($0.date) <= d }) ?? ind.points.first {
                let when = isoDate(p.date)
                RuleMark(x: .value("Selected", when))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .topTrailing, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartReadout {
                            Text(ind.label(p)).fontWeight(.semibold)
                            Text("\(ind.format(p.value))\(ind.unitLabel.map { " \($0)" } ?? "")").monospacedDigit()
                            if let c = compare, let cp = c.points.last(where: { isoDate($0.date) <= when }) {
                                Text("\(ind.compareLabel ?? c.title) \(c.format(cp.value))").foregroundStyle(.secondary)
                            }
                            if let t = term(at: when) { ReadoutRow(color: t.party.color, label: "PM", value: t.pm) }
                        }
                    }
                PointMark(x: .value("Selected", when), y: .value("Value", p.value))
                    .symbolSize(40).foregroundStyle(.primary)
            }
        }
        .pressAndHoldSelection($selected)
        .chartYScale(domain: bottom...(hi + pad))
        .chartYAxis { AxisMarks(values: .stride(by: step)) { v in
            AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(ind.axis(d, step: step)) } }
        } }
        .chartXAxis { AxisMarks(values: .stride(by: .year, count: years > 10 ? 4 : 2)) { _ in
            AxisGridLine(); AxisValueLabel(format: .dateTime.year())
        } }
        .frame(height: chartHeight)
        .padding(.top, 4)
        .overlay(alignment: .topLeading) {
            if let c = compare {
                HStack(spacing: 10) {
                    Label(ind.chip, systemImage: "line.diagonal").foregroundStyle(.primary)
                    Label(ind.compareLabel ?? c.title, systemImage: "line.diagonal").foregroundStyle(.secondary)
                }
                .font(.caption2).labelStyle(.titleAndIcon).padding(4)
                .background(.thinMaterial, in: .rect(cornerRadius: 6))
                .allowsHitTesting(false)
            }
        }
        .accessibilityLabel("\(ind.title) from \(ind.format(ind.points.first?.value ?? 0)) to \(ind.format(ind.points.last?.value ?? 0))")
    }

    // A bar per financial year, coloured by the party in office for most of it.
    private var bars: some View {
        let lo = min(0, ind.points.map(\.value).min() ?? 0), hi = max(0, ind.points.map(\.value).max() ?? 1)
        let pad = max((hi - lo) * (pmLabels ? 0.25 : 0.1), 0.5)
        let step = niceStep((hi - lo + 2 * pad) / 4)
        return Chart {
            ForEach(Array(ind.points.enumerated()), id: \.offset) { i, p in
                let label = ind.label(p)
                BarMark(x: .value("Year", label), y: .value("Value", p.value))
                    .foregroundStyle((term(at: ind.when(p))?.party.color ?? .gray))
                    .opacity(selectedYear == nil || selectedYear == label ? 1 : 0.4)
            }
            if pmLabels {
                ForEach(pmRuns(ind.points.map { (label: ind.label($0), pm: term(at: ind.when($0))?.pm ?? "") }), id: \.label) { run in
                    PointMark(x: .value("Year", run.label), y: .value("Value", hi + pad * 0.5))
                        .opacity(0)
                        .annotation(position: .overlay) {
                            PMLabel(name: run.pm, width: chartWidth * CGFloat(run.count) / CGFloat(max(ind.points.count, 1)))
                        }
                }
            }
            if let fy = selectedYear, let p = ind.points.first(where: { ind.label($0) == fy }) {
                RuleMark(x: .value("Year", fy))
                    .foregroundStyle(.clear)
                    .annotation(position: .topTrailing, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartReadout {
                            Text(fy).fontWeight(.semibold)
                            Text(ind.format(p.value)).monospacedDigit()
                            if let x = p.extra, let unit = ind.extraLabel {
                                Text("\(x < 0 ? "-" : "")$\(String(format: "%.1f", abs(x)))\(unit.replacingOccurrences(of: "$", with: ""))")
                                    .foregroundStyle(.secondary)
                            }
                            if let t = term(at: ind.when(p)) { ReadoutRow(color: t.party.color, label: "PM", value: t.pm) }
                        }
                    }
            }
        }
        .pressAndHoldSelection($selectedYear)
        .chartYScale(domain: (lo - pad)...(hi + pad))
        .chartXAxis { AxisMarks { v in
            if let s = v.as(String.self), let i = ind.points.firstIndex(where: { ind.label($0) == s }), i % 4 == 0 {
                AxisValueLabel { Text(s) }
            }
        } }
        .chartYAxis { AxisMarks(values: .stride(by: step)) { v in
            AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(ind.axis(d, step: step)) } }
        } }
        .frame(height: chartHeight)
        .padding(.top, 4)
    }
}

/// 1, 2, 2.5 or 5 times a power of ten: tidy gridlines for any range.
private func niceStep(_ raw: Double) -> Double {
    guard raw > 0 else { return 1 }
    let p = pow(10, floor(log10(raw)))
    for m in [1.0, 2, 5, 10] where raw <= m * p { return m * p }
    return 10 * p
}

/// Each prime minister's average, or the change from the start to the end of their time, newest first.
private struct IndicatorByPM: View {
    let ind: EconomyData.Indicator
    let terms: [EconomyData.Term]

    private func held(_ t: EconomyData.Term, _ d: Date) -> Bool {
        d >= isoDate(t.start) && (t.end == nil || d < isoDate(t.end!))
    }

    var body: some View {
        let first = ind.points.first.map(ind.when) ?? .now
        ForEach(terms.reversed()) { t in
            let inTerm = ind.points.filter { held(t, ind.when($0)) }
            if ind.mode == "average" {
                if !inTerm.isEmpty {
                    let avg = inTerm.map(\.value).reduce(0, +) / Double(inTerm.count)
                    PMRow(pm: t.pm, party: t.party, period: span(t, inTerm)) {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(ind.format(avg)).font(.subheadline.monospacedDigit().weight(.semibold))
                            Text("average\(ind.unitLabel.map { " \($0)" } ?? "")").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            } else if t.end.map(isoDate).map({ $0 > first }) ?? true,
                      let a = ind.points.last(where: { ind.when($0) <= max(isoDate(t.start), first) }) ?? ind.points.first,
                      let b = (t.end.map { end in ind.points.last { ind.when($0) < isoDate(end) } } ?? ind.points.last) {
                let change = b.value - a.value
                PMRow(pm: t.pm, party: t.party, period: span(t, inTerm)) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("\(ind.format(a.value)) → \(ind.format(b.value))")
                            .font(.subheadline.monospacedDigit().weight(.semibold))
                        Text(abs(change) < pow(10, -Double(ind.decimals)) / 2 ? "no change"
                             : "\(change > 0 ? "up" : "down") \(ind.format(abs(change)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Text(ind.mode == "average"
             ? "Average of the \(ind.freq == "FY" ? "financial years" : ind.freq == "Y" ? "calendar years" : ind.freq == "Q" ? "quarters" : "months") while each was prime minister\(ind.freq == "FY" || ind.freq == "Y" ? " (each year counted under whoever was in office for most of it)" : "")."
             : "At the start and end of each term, or the latest figure. Terms before \(ind.points.first.map { ind.label($0) } ?? "the data starts") use the first figure available.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func span(_ t: EconomyData.Term, _ pts: [EconomyData.Indicator.Point]) -> String {
        guard ind.freq == "FY" || ind.freq == "Y" else { return period(t) }
        return "\(pts.count)\(ind.freq == "FY" ? " financial" : "") \(pts.count == 1 ? "year" : "years")"
    }
}

// MARK: - Customise

/// Choose which indicators the Economy page shows and in what order.
private struct CustomiseEconomyView: View {
    let all: [EconomyItem]
    @Binding var order: String
    @Binding var hidden: String
    @Environment(\.dismiss) private var dismiss
    @State private var shown: [EconomyItem] = []
    @State private var others: [EconomyItem] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(shown) { item in
                        HStack(spacing: 12) {
                            // Hides straight away (a list's own delete control would ask to "Delete").
                            Button {
                                withAnimation {
                                    shown.removeAll { $0 == item }
                                    others.append(item)
                                    save()
                                }
                            } label: {
                                Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.white, .red)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Hide \(item.title)")
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title)
                                Text(item.group).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            let i = shown.firstIndex(of: item) ?? 0
                            HStack(spacing: 14) {
                                Button { move(item, by: -1) } label: { Image(systemName: "chevron.up") }
                                    .disabled(i == 0)
                                    .accessibilityLabel("Move \(item.title) up")
                                Button { move(item, by: 1) } label: { Image(systemName: "chevron.down") }
                                    .disabled(i == shown.count - 1)
                                    .accessibilityLabel("Move \(item.title) down")
                            }
                            .buttonStyle(.borderless)
                            .font(.body.weight(.semibold))
                        }
                    }
                } header: {
                    Text("Shown")
                } footer: {
                    Text("Use the arrows to change the order of the topics and your own charts. Tap the minus to hide one; hidden ones are listed below to add back.")
                }
                ForEach([CustomChart.group] + EconomyLayout.groupOrder, id: \.self) { group in
                    let items = others.filter { $0.group == group }
                    if !items.isEmpty {
                        Section(group) {
                            ForEach(items) { item in
                                Button {
                                    withAnimation {
                                        others.removeAll { $0 == item }
                                        shown.append(item)
                                        save()
                                    }
                                } label: {
                                    Label(item.title, systemImage: "plus.circle.fill")
                                        .symbolRenderingMode(.multicolor)
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("Reset to default") {
                        order = ""; hidden = ""
                        load()
                    }
                }
            }
            .navigationTitle("Customise Economy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear(perform: load)
        }
    }

    private func load() {
        let h = Set(HomeLayout.ids(hidden))
        let saved = HomeLayout.ids(order).compactMap { id in all.first { $0.id == id } }
        // Charts made since the order was saved go at the top, where new charts appear on the page.
        let newCharts = all.filter { $0.group == CustomChart.group && !saved.contains($0) }
        var ordered = newCharts + saved
        ordered += all.filter { !ordered.contains($0) }
        shown = ordered.filter { !h.contains($0.id) }
        others = ordered.filter { h.contains($0.id) }
    }

    private func move(_ item: EconomyItem, by step: Int) {
        guard let i = shown.firstIndex(of: item), shown.indices.contains(i + step) else { return }
        withAnimation { shown.swapAt(i, i + step) }
        save()
    }

    private func save() {
        order = (shown + others).map(\.id).joined(separator: ",")
        hidden = others.map(\.id).joined(separator: ",")
    }
}


// MARK: - Full screen

private struct ChartHeightKey: EnvironmentKey { static let defaultValue: CGFloat = 240 }
private struct ChartWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 320 }
private struct PMLabelsKey: EnvironmentKey { static let defaultValue = false }
private struct BarsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var econChartHeight: CGFloat { get { self[ChartHeightKey.self] } set { self[ChartHeightKey.self] = newValue } }
    var econChartWidth: CGFloat { get { self[ChartWidthKey.self] } set { self[ChartWidthKey.self] = newValue } }
    var econPMLabels: Bool { get { self[PMLabelsKey.self] } set { self[PMLabelsKey.self] = newValue } }
    /// Draw the dashboard charts as bars instead of lines.
    var econBars: Bool { get { self[BarsKey.self] } set { self[BarsKey.self] = newValue } }
}

/// The chart for any item on the Economy page.
@ViewBuilder
private func economyChart(_ data: EconomyData, _ item: EconomyItem) -> some View {
    switch item.id {
    case "cashRate": CashRateChart(data: data)
    case "unemployment":
        if let u = data.unemployment { UnemploymentChart(data: u, terms: data.terms) }
    case "migration": YearBars(years: data.migration.years, terms: data.terms, unit: "people")
    case "insolvencies": YearBars(years: data.insolvencies.years, terms: data.terms, unit: "companies")
    default:
        if let ind = data.indicator(item.id) {
            IndicatorChart(ind: ind, terms: data.terms, compare: data.indicator(ind.compare))
        }
    }
}

/// How wide (in points) a PM's stretch of a time chart is, roughly, to choose how to print their name.
private func termWidth(_ t: EconomyData.Term, from: Date, to: Date, chartWidth: CGFloat) -> CGFloat {
    let s = max(isoDate(t.start), from), e = min(t.end.map(isoDate) ?? to, to)
    let total = to.timeIntervalSince(from)
    guard total > 0, e > s else { return 0 }
    return chartWidth * 0.9 * CGFloat(e.timeIntervalSince(s) / total)
}

/// Consecutive bars under the same PM: the middle bar's label, the PM and how many bars.
private func pmRuns(_ bars: [(label: String, pm: String)]) -> [(label: String, pm: String, count: Int)] {
    var runs: [(start: Int, pm: String, count: Int)] = []
    for (i, b) in bars.enumerated() {
        if let last = runs.last, last.pm == b.pm { runs[runs.count - 1].count += 1 } else { runs.append((i, b.pm, 1)) }
    }
    return runs.filter { !$0.pm.isEmpty }.map { (bars[$0.start + $0.count / 2].label, $0.pm, $0.count) }
}

/// A prime minister's name on their part of the chart: across if there's room, otherwise up the side.
private struct PMLabel: View {
    let name: String
    let width: CGFloat
    var body: some View {
        if width >= 3 {
            let text = Text(name).font(.caption2.weight(.bold)).foregroundStyle(.primary.opacity(0.85))
                .lineLimit(1).fixedSize()
            if width >= CGFloat(name.count) * 7 + 10 {
                text.padding(.top, 4)
            } else {
                text.rotationEffect(.degrees(-90)).fixedSize()
                    .frame(width: 14, height: CGFloat(name.count) * 7 + 10, alignment: .top)
                    .padding(.top, 4)
            }
        }
    }
}

/// One Economy chart filling the screen, with each prime minister's name printed on their time in office.
private struct EconomyFullScreen: View {
    let data: EconomyData
    let item: EconomyItem
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: 12) {
                    economyChart(data, item)
                        .environment(\.econChartHeight, max(240, geo.size.height - 44))
                        .environment(\.econChartWidth, geo.size.width - 60)
                        .environment(\.econPMLabels, true)
                    HStack {
                        PartyKey()
                        Spacer()
                        Text("Tap or slide across the chart for exact numbers").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
            }
            .navigationTitle(item.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

// MARK: - Official sources

/// Where each figure is published, for the "Official data" links.
enum EconomySources {
    private static let builtInLinks: [String: (String, String)] = [
        "underlyingInflation": ("Reserve Bank of Australia", "https://www.rba.gov.au/inflation/measures-cpi.html"),
        "realWages": ("Reserve Bank of Australia (calculated)", "https://www.rba.gov.au/statistics/tables/"),
        "householdIncome": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/"),
        "mortgagePaid": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/#interest-rates"),
        "bizLoanPaid": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/#interest-rates"),
        "vacancies": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/labour/jobs/job-vacancies-australia/latest-release"),
        "unemployedPerVacancy": ("Australian Bureau of Statistics (calculated)", "https://www.abs.gov.au/statistics/labour/jobs/job-vacancies-australia/latest-release"),
        "householdSpending": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/"),
        "productivity": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/"),
        "completions": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/industry/building-and-construction/building-activity-australia/latest-release"),
        "priceToIncome": ("Australian Bureau of Statistics (calculated)", "https://www.abs.gov.au/statistics/labour/earnings-and-working-conditions/average-weekly-earnings-australia/latest-release"),
        "householdDebt": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/"),
        "businessInvestment": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/"),
        "profitShare": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/"),
        "commodityPrices": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/frequency/commodity-prices/"),
        "termsOfTrade": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/"),
        "populationGrowth": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/people/population/national-state-and-territory-population/latest-release"),
        "cashRate": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/cash-rate/"),
        "mortgage": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/interest-rates/"),
        "aud": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/frequency/exchange-rates.html"),
        "inflation": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/consumer-price-index-australia/latest-release"),
        "rents": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/consumer-price-index-australia/latest-release"),
        "electricity": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/consumer-price-index-australia/latest-release"),
        "gas": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/consumer-price-index-australia/latest-release"),
        "wages": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/wage-price-index-australia/latest-release"),
        "homePrices": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/total-value-dwellings/latest-release"),
        "housePrice": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/total-value-dwellings/latest-release"),
        "unitPrice": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/total-value-dwellings/latest-release"),
        "approvals": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/industry/building-and-construction/building-approvals-australia/latest-release"),
        "unemployment": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/labour/employment-and-unemployment/labour-force-australia/latest-release"),
        "underemployment": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/labour/employment-and-unemployment/labour-force-australia/latest-release"),
        "employment": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/labour/employment-and-unemployment/labour-force-australia/latest-release"),
        "participation": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/labour/employment-and-unemployment/labour-force-australia/latest-release"),
        "gdp": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/national-accounts/australian-national-accounts-national-income-expenditure-and-product/latest-release"),
        "gdpPerPerson": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/national-accounts/australian-national-accounts-national-income-expenditure-and-product/latest-release"),
        "trade": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/international-trade/balance-payments-and-international-investment-position-australia/latest-release"),
        "migration": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/people/population/national-state-and-territory-population/latest-release"),
        "minimumWage": ("Fair Work Ombudsman", "https://www.fairwork.gov.au/pay-and-wages/minimum-wages"),
        "bizElectricity": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/price-indexes-and-inflation/producer-price-indexes-australia/latest-release"),
        "bizLoanRate": ("Reserve Bank of Australia", "https://www.rba.gov.au/statistics/tables/#interest-rates"),
        "insolvencies": ("ASIC", "https://asic.gov.au/regulatory-resources/find-a-document/statistics/insolvency-statistics/"),
        "budget": ("Treasury, Budget Paper No. 1", "https://budget.gov.au/content/bp1/index.htm"),
        "debt": ("Treasury, Budget Paper No. 1", "https://budget.gov.au/content/bp1/index.htm"),
        "spending": ("Treasury, Budget Paper No. 1", "https://budget.gov.au/content/bp1/index.htm"),
        "tax": ("Treasury, Budget Paper No. 1", "https://budget.gov.au/content/bp1/index.htm"),
        "spendingCategories": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/economy/government/government-finance-statistics-annual/latest-release"),
        "homicide": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/people/crime-and-justice/recorded-crime-victims/latest-release"),
        "police": ("Productivity Commission", "https://www.pc.gov.au/ongoing/report-on-government-services/justice/police-services/"),
        "policeOfficers": ("Productivity Commission", "https://www.pc.gov.au/ongoing/report-on-government-services/justice/police-services/"),
        "sexualAssault": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/people/crime-and-justice/recorded-crime-victims/latest-release"),
        "assault": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/people/crime-and-justice/recorded-crime-victims/latest-release"),
        "carTheft": ("Australian Bureau of Statistics", "https://www.abs.gov.au/statistics/people/crime-and-justice/recorded-crime-victims/latest-release"),
    ]
    static func url(for id: String) -> URL? { link(id).flatMap { URL(string: $0.1) } }
    static func publisher(for id: String) -> String { link(id)?.0 ?? "Source" }
    private static func link(_ id: String) -> (String, String)? {
        let remote = RemoteLayout.current?.links ?? [:]
        func find(_ k: String) -> (String, String)? {
            if let r = remote[k], r.count == 2 { return (r[0], r[1]) }
            return builtInLinks[k]
        }
        return find(id) ?? (SpendingCompare.categoryIDs.contains(id) ? find("spendingCategories") : nil)
    }
}

// MARK: - Series (any figure as dates and values, for the overlapping charts)

struct EconSeries: Identifiable {
    let id: String
    let title: String
    let chip: String
    /// Series with the same unit can share an axis.
    let unit: String
    let points: [(date: Date, value: Double)]
    let step: Bool
    let format: (Double) -> String
    /// The period the newest figure covers, e.g. "Sep quarter 2026", "Oct 2026", "2024–25".
    var latest: String = ""
    /// "M", "Q" or "FY": how often the figure is published (sets the bar width).
    var freq: String = "M"
    /// Values to draw as bars: one per period (step series like the cash rate are sampled monthly).
    var bars: [(date: Date, value: Double)] = []
    var barUnit: Calendar.Component { freq == "Q" ? .quarter : freq == "FY" || freq == "Y" ? .year : .month }
    var color: Color { EconSeries.palette[id] ?? .orange }
    /// Shown as lines even when the card shows bars: spending and tax sit beside the budget and debt bars
    /// without crowding them.
    static var linesWithBars: Set<String> { RemoteLayout.current?.linesWithBars.map(Set.init) ?? ["spending", "tax"] }
    /// Levels far from the rates beside them, drawn on a chart of their own.
    static var ownScale: Set<String> {
        RemoteLayout.current?.ownScale.map(Set.init) ?? ["participation", "householdDebt", "profitShare", "police", "policeOfficers"]
    }

    fileprivate static func monthly(_ s: EconSeries) -> [(date: Date, value: Double)] {
        guard s.step, let first = s.points.first?.date else { return s.points }
        let cal = Calendar(identifier: .gregorian)
        var d = cal.date(from: cal.dateComponents([.year, .month], from: first)) ?? first
        var out: [(date: Date, value: Double)] = []
        while d <= .now {
            if let v = s.value(at: d) { out.append((d, v)) }
            d = cal.date(byAdding: .month, value: 1, to: d) ?? .distantFuture
        }
        return out
    }

    static func period(_ iso: String, freq: String) -> String {
        let d = isoDate(iso)
        let c = Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "Australia/Sydney")!, from: d)
        let y = c.year ?? 0
        switch freq {
        case "FY": return "\(y - 1)–\(String(format: "%02d", y % 100))"
        case "Y": return "\(y)"
        case "Q": return "\(monthYearFormatter.shortMonthSymbols[(c.month ?? 1) - 1]) quarter \(y)"
        default: return monthYear(iso)
        }
    }

    /// Fixed colours, kept clear of the Labor red and Coalition blue used for the shading.
    /// Built-in colours, with any from the downloaded layout on top.
    static var palette: [String: Color] {
        guard let remote = RemoteLayout.current?.colors, !remote.isEmpty else { return builtInPalette }
        return builtInPalette.merging(remote.compactMapValues(Color.init(hexString:))) { _, new in new }
    }
    private static let builtInPalette: [String: Color] = [
        "cashRate": .yellow, "mortgage": .orange, "inflation": .pink, "wages": .green, "rents": .purple,
        "unemployment": .yellow, "underemployment": .orange, "participation": .mint, "employment": .green,
        "gdp": .yellow, "gdpPerPerson": .mint, "homePrices": .brown, "housePrice": .orange, "unitPrice": .indigo, "approvals": .mint,
        "electricity": Color(red: 0.6, green: 0.55, blue: 1.0), "gas": Color(red: 0.85, green: 0.6, blue: 0.35), "minimumWage": .yellow, "bizElectricity": Color(red: 0.6, green: 0.55, blue: 1.0), "bizLoanRate": .pink, "budget": .yellow, "debt": .orange, "spending": .purple, "tax": .mint, "aud": .yellow, "trade": .mint, "migration": .cyan, "insolvencies": .orange,
        "homicide": .orange, "sexualAssault": .purple, "carTheft": .mint, "assault": .yellow, "police": .blue, "policeOfficers": .indigo,
        "spendWelfare": .yellow, "spendHealth": .pink, "spendStates": .gray, "spendEducation": .cyan,
        "spendDefence": .green, "spendInterest": .orange, "spendEconomy": .purple, "spendTransport": .mint,
        "spendSafety": .indigo, "spendEnvironment": Color(red: 0.45, green: 0.8, blue: 0.3), "spendHousing": .brown,
        "spendCulture": .teal,
        // Build 46 sections
        "underlyingInflation": .orange, "realWages": .mint, "householdIncome": .cyan,
        "mortgagePaid": Color(red: 1.0, green: 0.82, blue: 0.5), "bizLoanPaid": Color(red: 1.0, green: 0.62, blue: 0.82),
        "vacancies": .cyan, "unemployedPerVacancy": .purple, "householdSpending": .cyan, "productivity": .purple,
        "priceToIncome": .pink, "completions": .cyan, "householdDebt": .purple,
        "businessInvestment": .cyan, "profitShare": .mint, "commodityPrices": .orange, "termsOfTrade": .cyan,
        "populationGrowth": .mint,
    ]

    func value(at d: Date) -> Double? { points.last { $0.date <= d }?.value }

    static func all(_ data: EconomyData) -> [String: EconSeries] {
        var out: [String: EconSeries] = [:]
        let cr = data.cashRate
        out["cashRate"] = EconSeries(id: "cashRate", title: "RBA cash rate", chip: "Cash rate", unit: "%",
                                     points: cr.points.map { (isoDate($0.date), $0.rate) } + [(Date.now, cr.latest.rate)],
                                     step: true, format: { String(format: "%.2f%%", $0) },
                                     latest: "set \(isoDate(cr.latest.date).formatted(.dateTime.day().month(.abbreviated).year()))")
        if let u = data.unemployment {
            out["unemployment"] = EconSeries(id: "unemployment", title: "Unemployment rate", chip: "Unemployment", unit: "%",
                                             points: u.points.map { (isoDate($0.date), $0.rate) }, step: false,
                                             format: { String(format: "%.1f%%", $0) },
                                             latest: u.points.last.map { period($0.date, freq: "M") } ?? "")
        }
        func lastFY(_ ys: [EconomyData.YearValue]) -> String {
            ys.last { $0.partialMonths == nil }.map { "\($0.start)–\(String(format: "%02d", ($0.start + 1) % 100))" } ?? ""
        }
        func years(_ ys: [EconomyData.YearValue]) -> [(date: Date, value: Double)] {
            ys.filter { $0.partialMonths == nil }.map { (isoDate("\($0.start + 1)-06-30"), Double($0.value)) }
        }
        out["migration"] = EconSeries(id: "migration", title: "Net overseas migration", chip: "Migration", unit: "people",
                                      points: years(data.migration.years), step: false, format: { "\(compact(Int($0))) people" },
                                      latest: lastFY(data.migration.years), freq: "FY")
        out["insolvencies"] = EconSeries(id: "insolvencies", title: "Company insolvencies", chip: "Insolvencies", unit: "companies",
                                         points: years(data.insolvencies.years), step: false, format: { "\(compact(Int($0))) companies" },
                                         latest: lastFY(data.insolvencies.years), freq: "FY")
        for ind in data.indicators ?? [] {
            // Levels far from the rates beside them get their own chart, so they don't flatten the others
            // (participation at 66% next to unemployment at 4%).
            let own = EconSeries.ownScale.contains(ind.id)
            out[ind.id] = EconSeries(id: ind.id, title: ind.title, chip: ind.chip,
                                     unit: (ind.prefix ?? "") + (ind.suffix ?? "") + (own ? " " + ind.id : ""),
                                     points: ind.points.map { (ind.freq == "FY" ? isoDate($0.date) : isoDate($0.date), $0.value) },
                                     step: false, format: { ind.format($0) },
                                     latest: ind.points.last.map { period($0.date, freq: ind.freq) } ?? "",
                                     freq: ["FY", "Q", "Y"].contains(ind.freq) ? ind.freq : "M")
        }
        for (k, v) in out { out[k]?.bars = monthly(v) }
        return out
    }
}

/// A topic on the dashboard and the figures it can overlay.
struct EconomyCard: Identifiable, Hashable {
    let id: String
    let title: String
    let symbol: String
    let series: [String]
    let defaultOn: [String]

    /// Grouped the way the RBA and ABS group them (prices, incomes, interest rates, jobs, growth, housing, business,
    /// government, trade, population), starting with what households feel most.
    /// The downloaded layout's cards when there are any, else the built-in ones.
    static var all: [EconomyCard] {
        if let cards = RemoteLayout.current?.cards, !cards.isEmpty {
            return cards.map { EconomyCard(id: $0.id, title: $0.title, symbol: $0.symbol, series: $0.series, defaultOn: $0.defaultOn) }
        }
        return builtIn
    }
    static let builtIn: [EconomyCard] = [
        .init(id: "prices", title: "Prices", symbol: "cart",
              series: ["inflation", "underlyingInflation", "rents", "migration", "electricity", "gas"], defaultOn: ["inflation", "underlyingInflation", "rents", "migration"]),
        .init(id: "incomes", title: "Incomes", symbol: "banknote",
              series: ["wages", "realWages", "minimumWage", "householdIncome"], defaultOn: ["wages", "realWages"]),
        .init(id: "rates", title: "Interest rates", symbol: "percent",
              series: ["cashRate", "mortgage", "mortgagePaid", "bizLoanRate", "bizLoanPaid"], defaultOn: ["cashRate", "mortgagePaid"]),
        .init(id: "jobs", title: "Jobs", symbol: "briefcase",
              series: ["unemployment", "underemployment", "participation", "employment", "vacancies", "unemployedPerVacancy"],
              defaultOn: ["unemployment", "underemployment"]),
        .init(id: "growth", title: "Economic growth", symbol: "chart.line.uptrend.xyaxis",
              series: ["gdpPerPerson", "gdp", "householdSpending", "productivity"], defaultOn: ["gdpPerPerson", "gdp"]),
        .init(id: "housing", title: "Housing", symbol: "house",
              series: ["housePrice", "unitPrice", "homePrices", "priceToIncome", "approvals", "completions", "householdDebt"], defaultOn: ["housePrice", "unitPrice"]),
        .init(id: "business", title: "Business", symbol: "storefront",
              series: ["insolvencies", "businessInvestment", "profitShare", "bizElectricity"], defaultOn: ["insolvencies"]),
        .init(id: "budget", title: "Government finances", symbol: "building.columns",
              series: ["budget", "debt", "spending", "tax"], defaultOn: ["budget", "debt", "spending", "tax"]),
        .init(id: "spendingCats", title: "Spending by category", symbol: "chart.pie",
              series: SpendingCompare.categoryIDs, defaultOn: ["spendWelfare", "spendHealth", "spendEducation", "spendDefence"]),
        .init(id: "money", title: "Trade and the dollar", symbol: "dollarsign.circle",
              series: ["aud", "trade", "commodityPrices", "termsOfTrade"], defaultOn: ["aud"]),
        .init(id: "people", title: "Population", symbol: "person.3",
              series: ["migration", "populationGrowth"], defaultOn: ["migration"]),
        .init(id: "crime", title: "Crime and safety", symbol: "shield.lefthalf.filled",
              series: ["homicide", "assault", "carTheft", "sexualAssault", "police", "policeOfficers"], defaultOn: ["homicide"]),
    ]
    var item: EconomyItem { EconomyItem(id: id, chip: title, title: title, group: "Topics") }
    /// The section a figure belongs to. Migration also sits in Prices beside rents, but its home is Population
    /// (the last card that shows it).
    static func section(of id: String) -> String? { all.last { $0.series.contains(id) }?.title }
}

// MARK: - Overlapping chart

/// Several figures on one time chart, shaded by the party in government. Figures with different units
/// get a chart each, stacked, so nothing is drawn against the wrong scale.
struct MultiSeriesChart: View {
    let series: [EconSeries]
    let terms: [EconomyData.Term]
    @Environment(\.econChartHeight) private var chartHeight
    @Environment(\.econPMLabels) private var pmLabels
    @Environment(\.econChartWidth) private var chartWidth
    @Environment(\.econBars) private var bars
    @Environment(\.econLeaderTitle) private var leaderTitle
    @State private var selected: Date?

    var body: some View {
        let groups = Dictionary(grouping: series, by: \.unit).sorted { a, b in
            (series.firstIndex { $0.unit == a.key } ?? 0) < (series.firstIndex { $0.unit == b.key } ?? 0)
        }
        VStack(spacing: 14) {
            ForEach(groups, id: \.key) { _, group in
                chart(group, height: groups.count > 1 ? max(160, chartHeight / CGFloat(groups.count)) : chartHeight)
            }
        }
    }

    private func chart(_ group: [EconSeries], height: CGFloat) -> some View {
        let start = group.compactMap { $0.points.first?.date }.min() ?? isoDate("2006-01-01")
        let end = Date.now
        let values = group.flatMap { $0.points.filter { $0.date >= start }.map(\.value) }
        let lo = values.min() ?? 0, hi = values.max() ?? 1
        let pad = max((hi - lo) * (pmLabels ? 0.14 : 0.08), 0.05)
        // Bars always start from zero.
        let bottom = bars ? min(0, lo - (lo < 0 ? pad : 0)) : (lo >= 0 && lo < (hi - lo) * 0.5 ? 0 : lo - pad)
        let step = niceStep((hi + pad - bottom) / 5)
        let sample = group[0]
        return Chart {
            ForEach(terms) { t in
                let s = max(isoDate(t.start), start), e = t.end.map(isoDate) ?? end
                if e > s {
                    RectangleMark(xStart: .value("From", s), xEnd: .value("To", e))
                        .foregroundStyle(t.party.color.opacity(0.16))
                        .annotation(position: .overlay, alignment: .top) {
                            if pmLabels { PMLabel(name: t.pm, width: termWidth(t, from: start, to: end, chartWidth: chartWidth)) }
                        }
                }
            }
            CovidBand(detailed: pmLabels)
            if lo < 0 { RuleMark(y: .value("Zero", 0)).foregroundStyle(.secondary.opacity(0.6)) }
            if bars {
                ForEach(group.filter { EconSeries.linesWithBars.contains($0.id) }) { s in
                    ForEach(Array(s.points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Date", p.date), y: .value("Value", p.value), series: .value("Series", s.id))
                            .foregroundStyle(s.color)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                            .symbol { Circle().fill(s.color).frame(width: 5, height: 5) }
                    }
                }
                ForEach(group.filter { !EconSeries.linesWithBars.contains($0.id) }) { s in
                    let labelled = Self.labelledBars(s, all: pmLabels)
                    ForEach(Array(s.bars.enumerated()), id: \.offset) { i, p in
                        if labelled.contains(i) {
                            BarMark(x: .value("Date", p.date, unit: s.barUnit), y: .value("Value", p.value))
                                .foregroundStyle(s.color)
                                .position(by: .value("Series", s.id))
                                .annotation(position: p.value >= 0 ? .top : .bottom, spacing: 2) {
                                    Text(barLabel(s, p.value)).font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(.primary).fixedSize()
                                }
                        } else {
                            BarMark(x: .value("Date", p.date, unit: s.barUnit), y: .value("Value", p.value))
                                .foregroundStyle(s.color)
                                .position(by: .value("Series", s.id))
                        }
                    }
                }
            } else {
                ForEach(group) { s in
                    ForEach(Array(s.points.enumerated()), id: \.offset) { _, p in
                        LineMark(x: .value("Date", p.date), y: .value("Value", p.value), series: .value("Series", s.id))
                            .interpolationMethod(s.step ? .stepEnd : .linear)
                            .foregroundStyle(s.color)
                            .lineStyle(StrokeStyle(lineWidth: 2))
                    }
                }
            }
            if let d = selected {
                RuleMark(x: .value("Selected", d))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .annotation(position: .topTrailing, spacing: 6,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        ChartReadout {
                            Text(d.formatted(.dateTime.month(.abbreviated).year())).fontWeight(.semibold)
                            ForEach(group) { s in
                                if let v = s.value(at: d) { ReadoutRow(color: s.color, label: s.chip, value: s.format(v)) }
                            }
                            if let t = terms.last(where: { isoDate($0.start) <= d }) {
                                ReadoutRow(color: t.party.color, label: leaderTitle, value: t.pm)
                            }
                        }
                    }
            }
        }
        .pressAndHoldSelection($selected, slideImmediately: pmLabels)   // pmLabels: full screen
        .chartYScale(domain: bottom...(hi + pad))
        .chartXScale(domain: start...end)
        .chartYAxis { AxisMarks(values: .stride(by: step)) { v in
            AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(axisLabel(sample, d, step: step)) } }
        } }
        .chartXAxis { AxisMarks(values: .stride(by: .year, count: 4)) { _ in
            AxisGridLine(); AxisValueLabel(format: .dateTime.year())
        } }
        .frame(height: height)
        .accessibilityLabel(group.map { s in "\(s.title) now \(s.points.last.map { s.format($0.value) } ?? "")" }.joined(separator: ", "))
    }

    /// Which bars carry their number: in full screen, all of them for yearly figures (about 20 bars);
    /// otherwise just the highest, lowest and latest so the labels don't collide.
    static func labelledBars(_ s: EconSeries, all: Bool) -> Set<Int> {
        let b = s.bars
        guard !b.isEmpty else { return [] }
        if all && b.count <= 30 { return Set(b.indices) }
        var out: Set<Int> = [b.count - 1]
        // On a shared 0–100 scale every figure's highest and lowest land in the same spots, so their labels would overlap.
        if s.unit == "scaled 0–100" { return out }
        // The highest, unless it's right next to the latest (their labels would overlap).
        if let hi = b.indices.max(by: { b[$0].value < b[$1].value }), abs(hi - (b.count - 1)) != 1 { out.insert(hi) }
        if let lo = b.indices.min(by: { b[$0].value < b[$1].value }) { out.insert(lo) }
        return out
    }

    /// Short number for a bar: "302k", "-85k", "3.6%".
    private func barLabel(_ s: EconSeries, _ v: Double) -> String {
        switch s.unit {
        case "people", "companies", " people", " companies": return (v < 0 ? "-" : "") + compact(Int(abs(v)))
        default: return s.format(v)
        }
    }

    private func axisLabel(_ s: EconSeries, _ v: Double, step: Double) -> String {
        switch s.unit {
        case "people", "companies", " people", " companies": return compact(Int(v))
        case "scaled 0–100": return String(Int(v.rounded()))
        default:
            // A unit marked for its own chart ("% participation") labels its axis with just the unit.
            let base = EconSeries.ownScale.contains(s.id) ? String(s.unit.dropLast(s.id.count + 1)) : s.unit
            let short = base.replacingOccurrences(of: "% of GDP", with: "%").replacingOccurrences(of: " US¢", with: "¢")
            let prefix = short.hasPrefix("$") ? "$" : ""
            let suffix = prefix.isEmpty ? short : String(short.dropFirst())
            let d = (v * 100).rounded() / 100 == v.rounded() ? 0 : ((v * 10).rounded() == v * 10 ? 1 : 2)
            return (v < 0 ? "-" : "") + prefix + String(format: "%.\(d)f", abs(v)) + suffix
        }
    }
}

// MARK: - Dashboard

/// The Economy page: a card per topic, each with one chart where figures can be switched on to compare.
struct EconomyScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @AppStorage("economy.cards.order.v2") private var order = ""   // v2: sections regrouped in build 46
    @AppStorage("economy.cards.hidden.v2") private var hidden = ""
    @State private var toggles = EconomyToggles()
    @State private var customising = false
    @State private var fullScreen: EconomyCard?
    /// Charts people made themselves, saved on the device.
    @AppStorage(CustomChartStore.key) private var customRaw = ""
    @State private var editing: CustomChart?
    @State private var expandedChart: CustomChart?
    @State private var query = ""
    @State private var searching = false
    /// The topic card at the top of the screen, highlighted in the jump bar.
    @State private var activeTopic: String?

    /// A saved chart's bars-or-lines setting, written back to the saved list.
    private func barsBinding(_ id: UUID) -> Binding<Bool> {
        Binding {
            customCharts.first { $0.id == id }?.bars ?? false
        } set: { v in
            var list = customCharts
            if let i = list.firstIndex(where: { $0.id == id }) { list[i].bars = v; customRaw = CustomChartStore.encode(list) }
        }
    }
    private var customCharts: [CustomChart] { CustomChartStore.decode(customRaw) }
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// "" for Australia, or a state's Jurisdiction raw value.
    @AppStorage("economy.region") private var regionRaw = ""
    private var region: Jurisdiction? { Jurisdiction(rawValue: regionRaw).flatMap { $0 == .federal ? nil : $0 } }

    /// Topic cards and the person's own charts, in the order chosen in Customise (charts made since then first).
    private var blocks: [EconomyBlock] {
        let h = Set(HomeLayout.ids(hidden))
        let charts = customCharts
        var list: [EconomyBlock] = []
        let saved = HomeLayout.ids(order)
        list += charts.filter { !saved.contains($0.orderID) }.map { .chart($0) }
        for id in saved {
            if let c = charts.first(where: { $0.orderID == id }) { list.append(.chart(c)) }
            else if let card = EconomyCard.all.first(where: { $0.id == id }) { list.append(.card(card)) }
        }
        list += EconomyCard.all.filter { c in !list.contains { $0.id == c.id } }.map { .card($0) }
        return list.filter { !h.contains($0.id) }
    }

    var body: some View {
        StackRoot(embedded: embedded) {
            Group {
                if let data = store.economyData {
                    let national = store.econSeries
                    let all = region.map { StateEconomy.series(data, $0, national: national) } ?? national
                    let terms = region.map { StateEconomy.terms(store.leaders(of: $0)) } ?? data.terms
                    let rows = region.map { StateEconomy.rows(data, $0) } ?? [:]
                    ScrollViewReader { proxy in
                    ScrollView {
                      if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        searchResults(all: all) { card, id in
                            let box = toggles.box(for: card)
                            if !box.on.contains(id) { box.on.append(id) }
                            searching = false
                            query = ""
                            Task {
                                try? await Task.sleep(for: .milliseconds(350))
                                withAnimation { proxy.scrollTo(card.id, anchor: .top) }
                            }
                        }
                        .padding(.horizontal, 16)
                      } else {
                       VStack(spacing: 0) {
                        regionPicker.padding(.horizontal, 16).padding(.top, 8)
                        if region == nil, let update = data.fiscalUpdate, !update.isEmpty {
                            NavigationLink { FiscalComparison(metrics: update) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "chart.bar.doc.horizontal").font(.title2).foregroundStyle(.blue)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Federal Budget update").font(.headline)
                                        Text("2025–26 outcome and revised forecasts").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").foregroundStyle(.secondary)
                                }
                                .padding().background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                            }
                            .buttonStyle(.plain).padding(.horizontal, 16).padding(.top, 8)
                        }
                        if region != nil {
                            PartyKey(terms: terms).frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 20).padding(.bottom, 4)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: sizeClass == .regular ? 400 : 300), spacing: 16, alignment: .top)],
                                  spacing: 16 - EconomyScreen.jumpGap) {
                            ForEach(blocks) { block in
                                switch block {
                                case .chart(let chart):
                                    CustomChartCard(chart: chart, all: all, terms: terms, built: data.built, bars: barsBinding(chart.id),
                                                    onExpand: { expandedChart = chart },
                                                    onEdit: { editing = chart },
                                                    onDelete: { customRaw = CustomChartStore.encode(customCharts.filter { $0.id != chart.id }) })
                                    .padding(.top, EconomyScreen.jumpGap)
                                    .id(chart.orderID)
                                case .card(let card):
                                    if card.series.contains(where: { all[$0] != nil }) {
                                        EconomyCardView(card: card, data: data, all: all, terms: terms, stateRows: rows, national: national,
                                                        toggles: toggles.box(for: card)) {
                                            fullScreen = card
                                        }
                                        .padding(.top, EconomyScreen.jumpGap)
                                        .id(card.id)
                                    }
                                }
                            }
                            CreateChartTile { editing = CustomChart(name: "", series: [], fromYear: nil, scaled: false) }
                                .padding(.top, EconomyScreen.jumpGap)
                        }
                        .scrollTargetLayout()
                        .padding(.horizontal, 16)
                        Text(region.map { r in "\(r.label): shading shows the party in government in the state: blue for the Liberals or Coalition, red for Labor. \(StateEconomy.nationalOnly) Tap a figure for its trend against Australia's." }
                             ?? "Shading shows the party in government: blue for the Coalition (Liberal–National), red for Labor. Tap a figure for how it went under each prime minister, what affects it, and the official data.")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 20).padding(.vertical, 12)
                       }
                      }
                    }
                    .background(Color(.systemGroupedBackground))
                    .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.15) { ids in
                        if let first = ids.first, first != activeTopic { activeTopic = first }
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if query.trimmingCharacters(in: .whitespaces).isEmpty {
                            topicBar(topics: topics(all: all)) { id in
                                activeTopic = id
                                withAnimation(.snappy) { proxy.scrollTo(id, anchor: .top) }
                            }
                        }
                    }
                    .searchable(text: $query, isPresented: $searching, prompt: "Search figures, e.g. wage growth")
                    }
                    // On the page's own scroll view, not the whole screen: otherwise the full-screen chart and the
                    // chart builder (shown over it) inherit pull-to-refresh.
                    .refreshable { await store.refreshEconomy() }
                    .sheet(item: $editing) { chart in
                        CustomChartEditor(chart: chart, all: all, terms: terms) { saved in
                            var list = customCharts
                            if let i = list.firstIndex(where: { $0.id == saved.id }) { list[i] = saved } else { list.insert(saved, at: 0) }
                            customRaw = CustomChartStore.encode(list)
                        }
                        .presentationSizing(.page)
                    }
                    .fullScreenCover(item: $expandedChart) { chart in
                        CustomChartFullScreen(chart: chart, data: data, all: all, terms: terms, bars: barsBinding(chart.id))
                    }
                    .fullScreenCover(item: $fullScreen) { card in
                        CardFullScreen(card: card, data: data, all: all, terms: terms, on: Bindable(toggles.box(for: card)).on,
                                       bars: Bindable(toggles.box(for: card)).bars)
                    }
                } else {
                    ContentUnavailableView("No economic data", systemImage: "chart.line.uptrend.xyaxis",
                                           description: Text("Run tools/build_econ.py, then rebuild the app."))
                }
            }
            .task { await store.refreshEconomy() }
            .environment(\.econLeaderTitle, region.map { [.act, .nt].contains($0) ? "Chief Minister" : "Premier" } ?? "PM")
            .navigationTitle(region.map { "Economy · \($0.shortLabel)" } ?? "Economy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { editing = CustomChart(name: "", series: [], fromYear: nil, scaled: false) } label: {
                        Label("Create a chart", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { customising = true } label: { Label("Customise", systemImage: "slider.horizontal.3") }
                }
            }
            .sheet(isPresented: $customising) {
                CustomiseEconomyView(all: customCharts.map(\.item) + EconomyCard.all.map(\.item), order: $order, hidden: $hidden)
            }
        }
    }

    /// Figures matching the search, each with the chart it's in. Tapping one switches it on in that chart and
    /// scrolls there.
    @ViewBuilder
    private func searchResults(all: [String: EconSeries], open: @escaping (EconomyCard, String) -> Void) -> some View {
        let words = query.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { w in
            w.count > 3 && w.hasSuffix("s") ? String(w.dropLast()) : String(w)
        }
        let cards = blocks.compactMap { if case .card(let c) = $0 { c } else { nil } }
        let matches: [(card: EconomyCard, series: EconSeries)] = cards.flatMap { card in
            card.series.compactMap { all[$0] }.filter { s in
                let hay = "\(s.title) \(s.chip) \(card.title)".lowercased()
                    .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                return words.allSatisfy { w in hay.contains { $0.hasPrefix(w) } }
            }.map { (card, $0) }
        }
        if matches.isEmpty {
            ContentUnavailableView.search(text: query).padding(.top, 40)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(matches.enumerated()), id: \.offset) { i, m in
                    Button { open(m.card, m.series.id) } label: {
                        HStack(spacing: 12) {
                            Circle().fill(m.series.color).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(m.series.title).font(.subheadline).foregroundStyle(.primary)
                                Label("In \(m.card.title)", systemImage: m.card.symbol)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let last = m.series.points.last {
                                Text(m.series.format(last.value)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 10)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows it in the \(m.card.title) chart")
                    if i < matches.count - 1 { Divider() }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
        }
    }

    /// Space above each card, part of the card's own frame so a jump to it lands with this gap under the
    /// jump bar. The grid's own row spacing is reduced by the same amount, so cards stay 16 points apart.
    static let jumpGap: CGFloat = 12

    /// The cards on screen, in order, for the jump bar: (id, short name, symbol).
    private func topics(all: [String: EconSeries]) -> [(id: String, title: String, symbol: String)] {
        blocks.compactMap { block in
            switch block {
            case .card(let c): c.series.contains { all[$0] != nil } ? (c.id, c.title, c.symbol) : nil
            case .chart(let c): (c.orderID, c.name.isEmpty ? "My chart" : c.name, "chart.xyaxis.line")
            }
        }
    }

    /// A row of topic chips pinned under the search bar; tapping one jumps to that card. The card at the top
    /// of the screen is highlighted, and the row scrolls to keep it in view.
    private func topicBar(topics: [(id: String, title: String, symbol: String)], jump: @escaping (String) -> Void) -> some View {
        ScrollViewReader { chips in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(topics, id: \.id) { t in
                        let selected = activeTopic == t.id
                        Button { jump(t.id) } label: {
                            Label(t.title, systemImage: t.symbol)
                                .font(.footnote.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(selected ? Color.accentColor.opacity(0.16) : Color(.tertiarySystemFill), in: .capsule)
                                .foregroundStyle(selected ? Color.accentColor : .primary)
                        }
                        .buttonStyle(.plain)
                        .id(t.id)
                        .accessibilityHint("Jumps to the \(t.title) chart")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
            }
            // Keeps the chip row off the top edge of the page's safe area. Touching it, the row took the navigation
            // bar's height as its own inset and drew its chips below the bar, out of sight and out of reach.
            .padding(.top, 1)
            .onChange(of: activeTopic) { _, id in
                guard let id else { return }
                withAnimation(.snappy) { chips.scrollTo(id, anchor: .center) }
            }
        }
        .background(.bar)
        .overlay(alignment: .bottom) { Divider() }
    }

    /// Australia or one state, as a row of chips.
    private var regionPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach([Jurisdiction.federal] + Jurisdiction.allCases.filter { $0 != .federal }) { j in
                    let selected = (region ?? .federal) == j
                    Button { withAnimation(.snappy) { regionRaw = j == .federal ? "" : j.rawValue } } label: {
                        Text(j == .federal ? "Australia" : j.shortLabel)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(selected ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: .capsule)
                            .foregroundStyle(selected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(j == .federal ? "Australia" : j.label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
        .scrollClipDisabled()
    }

    private func item(for id: String, data: EconomyData) -> EconomyItem {
        EconomyLayout.all(data).first { $0.id == id } ?? EconomyItem(id: id, chip: id, title: id, group: "")
    }
}


/// Which figures are switched on in each dashboard card, saved between launches. Each card has its own
/// observable box, so tapping a chip redraws only that card rather than the whole dashboard.
@MainActor @Observable
final class EconomyToggles {
    @MainActor @Observable
    final class Box {
        let cardID: String
        var on: [String] { didSet { EconomyToggles.save(cardID, on) } }
        /// Bars instead of lines.
        var bars: Bool { didSet { EconomyToggles.saveBars(cardID, bars) } }
        init(cardID: String, on: [String], bars: Bool) { self.cardID = cardID; self.on = on; self.bars = bars }
    }
    private static let barsKey = "economy.cards.bars"   // card ids drawn as bars, comma-separated

    private static let key = "economy.cards.on"   // "card:id,id;card:id"
    @ObservationIgnored private var boxes: [String: Box] = [:]
    @ObservationIgnored private lazy var saved = EconomyToggles.load()

    func box(for card: EconomyCard) -> Box {
        if let b = boxes[card.id] { return b }
        let barCards = Set((UserDefaults.standard.string(forKey: Self.barsKey) ?? "").split(separator: ",").map(String.init))
        let b = Box(cardID: card.id, on: saved[card.id] ?? card.defaultOn, bars: barCards.contains(card.id))
        boxes[card.id] = b
        return b
    }

    private static func load() -> [String: [String]] {
        let raw = UserDefaults.standard.string(forKey: key) ?? ""
        return Dictionary(raw.split(separator: ";").compactMap { part -> (String, [String])? in
            let kv = part.split(separator: ":", maxSplits: 1)
            guard kv.count == 2 else { return nil }
            return (String(kv[0]), kv[1].split(separator: ",").map(String.init))
        }, uniquingKeysWith: { a, _ in a })
    }

    private static func saveBars(_ cardID: String, _ bars: Bool) {
        var ids = Set((UserDefaults.standard.string(forKey: barsKey) ?? "").split(separator: ",").map(String.init))
        if bars { ids.insert(cardID) } else { ids.remove(cardID) }
        UserDefaults.standard.set(ids.sorted().joined(separator: ","), forKey: barsKey)
    }

    private static func save(_ cardID: String, _ on: [String]) {
        var m = load(); m[cardID] = on
        UserDefaults.standard.set(m.map { "\($0.key):\($0.value.joined(separator: ","))" }.joined(separator: ";"), forKey: key)
    }
}

/// One topic on the dashboard: figure chips, the chart, the latest values and official sources.
private struct EconomyCardView: View {
    let card: EconomyCard
    let data: EconomyData
    let all: [String: EconSeries]
    let terms: [EconomyData.Term]
    /// A state's rows (empty for Australia): a figure opens its trend against Australia's instead.
    let stateRows: [String: (split: EconomyData.Split, row: EconomyData.Split.Row)]
    let national: [String: EconSeries]
    @Bindable var toggles: EconomyToggles.Box
    let onExpand: () -> Void
    @State private var showAll = false

    var body: some View {
        let available = card.series.filter { all[$0] != nil }
        let shown = available.filter { toggles.on.contains($0) }.compactMap { all[$0] }
        // Collapsed, the list shows the figures switched on in the chart (or the first three), unless that
        // would hide only one row.
        let short = shown.isEmpty ? Array(available.prefix(3)) : shown.map(\.id)
        let collapsible = available.count - short.count > 1
        let rows = collapsible && !showAll ? available.filter { short.contains($0) } : available
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(card.title, systemImage: card.symbol).font(.headline)
                Spacer()
                ChartStyleButton(bars: $toggles.bars)
                Button { onExpand() } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.body.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Show \(card.title) full screen")
            }
            SeriesToggles(ids: available, all: all, on: $toggles.on)
            if shown.isEmpty {
                Text("Switch on a figure above to see it.").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                MultiSeriesChart(series: shown, terms: terms)
                    .environment(\.econChartHeight, 200)
                    .environment(\.econBars, toggles.bars)
                AskAIWhyRow(prompt: AskAIPrompt(question: "I'm looking at \(card.title.lowercased()) figures for Australia. What's behind these trends, how do they relate to each other, and how have governments of each side affected them?",
                                                context: shown.map(\.askAISummary)))
            }
            VStack(spacing: 0) {
                ForEach(rows, id: \.self) { id in
                    if let s = all[id] {
                        NavigationLink {
                            if let pair = stateRows[id] {
                                SplitTrend(split: pair.split, row: pair.row, national: pair.split.national ? national[id] : nil, title: s.title)
                            } else {
                                EconomyDetailView(data: data, item: EconomyLayout.all(data).first { $0.id == id } ?? EconomyItem(id: id, chip: id, title: id, group: ""))
                            }
                        } label: {
                            HStack {
                                Circle().fill(s.color).frame(width: 8, height: 8)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.title).font(.subheadline).foregroundStyle(.primary)
                                    if !s.latest.isEmpty {
                                        Text(s.latest).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text(s.points.last.map { s.format($0.value) } ?? "").font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    if let change = s.yearChange {
                                        Text("\(change.then) a year ago").font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                                    }
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(s.yearChange.map { "\($0.now), \($0.spoken)" } ?? (s.points.last.map { s.format($0.value) } ?? ""))
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 8)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        if id != rows.last || collapsible { Divider() }
                    }
                }
                if collapsible {
                    Button { withAnimation(.snappy) { showAll.toggle() } } label: {
                        HStack {
                            Text(showAll ? "Show fewer" : "Show all \(available.count) figures")
                            Spacer()
                            Image(systemName: showAll ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.vertical, 10)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            if card.id == "spendingCats", let compare = data.spendingCompare {
                NavigationLink { SpendingCompareView(compare: compare) } label: {
                    HStack {
                        Label("Labor vs Coalition: what grew, what shrank", systemImage: "arrow.left.arrow.right")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(12)
                    .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 12))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            Menu {
                ForEach(available, id: \.self) { id in
                    if let url = EconomySources.url(for: id), let s = all[id] {
                        Link(destination: url) { Label("\(s.title): \(EconomySources.publisher(for: id))", systemImage: "arrow.up.right.square") }
                    }
                }
            } label: {
                Label("Official data", systemImage: "building.columns").font(.subheadline)
            }
            if let checked = EconomyData.builtText(data.built) {
                Label("Last updated \(checked) · checked for new figures daily", systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
    }
}

/// Under a card's chart: one row that opens the Ask AI menu about the figures shown.
private struct AskAIWhyRow: View {
    let prompt: AskAIPrompt

    var body: some View {
        AskAIMenu(prompt: prompt) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                Text("Ask AI what's behind these trends")
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 12).padding(.vertical, 11)
            .background(LinearGradient(colors: [Color.indigo.opacity(0.12), Color.purple.opacity(0.08)],
                                       startPoint: .leading, endPoint: .trailing),
                        in: .rect(cornerRadius: 12))
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask AI what's behind these trends")
    }
}

extension EconSeries {
    /// The value a year before the newest one, and the newest: ("$265.4bn", "$286.6bn", "up from $265.4bn a year earlier").
    /// Neutral wording only: whether a rise is good depends on the figure and on who you ask.
    var yearChange: (then: String, now: String, spoken: String)? {
        guard let last = points.last,
              let t = Calendar.current.date(byAdding: .year, value: -1, to: last.date),
              let before = points.last(where: { $0.date <= t })?.value else { return nil }
        let now = format(last.value), then = format(before)
        if now == then { return (then, now, "unchanged from a year earlier") }
        return (then, now, "\(last.value > before ? "up" : "down") from \(then) a year earlier")
    }
}

/// Chips that switch figures on and off, each with its line colour.
private struct SeriesToggles: View {
    let ids: [String]
    let all: [String: EconSeries]
    @Binding var on: [String]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ids, id: \.self) { id in
                    if let s = all[id] {
                        let isOn = on.contains(id)
                        Button {
                            // No animation: morphing charts with hundreds of points makes the tap feel slow.
                            if isOn { on.removeAll { $0 == id } } else { on.append(id) }
                        } label: {
                            HStack(spacing: 6) {
                                Circle().fill(isOn ? s.color : .clear).overlay(Circle().strokeBorder(s.color, lineWidth: 1.5))
                                    .frame(width: 10, height: 10)
                                Text(s.chip).font(.subheadline.weight(.medium))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(isOn ? s.color.opacity(0.22) : Color.secondary.opacity(0.12), in: .capsule)
                            .foregroundStyle(isOn ? .primary : .secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(s.title)
                        .accessibilityValue(isOn ? "Shown" : "Hidden")
                        .accessibilityAddTraits(.isToggle)
                    }
                }
            }
        }
    }
}

/// A topic's chart filling the screen, with each prime minister's name on their time in office.
struct CardFullScreen: View {
    let card: EconomyCard
    let data: EconomyData
    let all: [String: EconSeries]
    let terms: [EconomyData.Term]
    @Binding var on: [String]
    @Binding var bars: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let available = card.series.filter { all[$0] != nil }
        let shown = available.filter { on.contains($0) }.compactMap { all[$0] }
        NavigationStack {
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: 12) {
                    SeriesToggles(ids: available, all: all, on: $on)
                        .frame(height: 40)
                        .padding(.top, 8)
                    if shown.isEmpty {
                        Text("Switch on a figure above to see it.").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        MultiSeriesChart(series: shown, terms: terms)
                            .environment(\.econChartHeight, max(200, geo.size.height - 120))
                            .environment(\.econChartWidth, geo.size.width - 60)
                            .environment(\.econPMLabels, true)
                            .environment(\.econBars, bars)
                    }
                    HStack {
                        PartyKey(terms: terms == data.terms ? nil : terms)
                        Spacer()
                        Text("Tap or slide across the chart for exact numbers").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)
            }
            .navigationTitle(card.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) { ChartStyleButton(bars: $bars) }
                if !shown.isEmpty {
                    ToolbarItem(placement: .primaryAction) {
                        AskAIButton(prompt: AskAIPrompt(question: "I'm looking at \(card.title.lowercased()) figures for Australia. What's behind these trends, how do they relate to each other, and how have governments of each side affected them?",
                                          context: shown.map(\.askAISummary)))
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Switches a chart between lines and bars.
struct ChartStyleButton: View {
    @Binding var bars: Bool
    var body: some View {
        Button { bars.toggle() } label: {
            Image(systemName: bars ? "chart.xyaxis.line" : "chart.bar.xaxis").font(.body.weight(.semibold))
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(bars ? "Show as lines" : "Show as bars")
    }
}

/// Australia's COVID period on the economy charts: from the border closure and first lockdowns
/// (20 March 2020) to the international border reopening (21 February 2022).
private struct CovidBand: ChartContent {
    static let start = isoDate("2020-03-20"), end = isoDate("2022-02-21")
    /// Full-screen charts have room to say why the figures jump.
    var detailed = false
    var body: some ChartContent {
        RectangleMark(xStart: .value("COVID from", Self.start), xEnd: .value("COVID to", Self.end))
            .foregroundStyle(Color.primary.opacity(0.09))
            .annotation(position: .overlay, alignment: .top) {
                Text(detailed ? "COVID · border closed" : "COVID").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(.background.opacity(0.75), in: .capsule)
                    .padding(.top, detailed ? 26 : 4)   // below the prime ministers' names in full screen
            }
    }
}

// MARK: - Insolvencies by industry / state

/// Where the latest complete financial year's insolvencies were, by industry or by state, biggest first,
/// with each one's share and change on the year before. Tap one for its monthly trend since July 2021.
private struct BreakdownSection: View {
    let industry: EconomyData.Breakdown
    let state: EconomyData.Breakdown
    @State private var byState = false
    @State private var showAll = false

    var body: some View {
        let breakdown = byState ? state : industry
        let year = breakdown.completeFYs - 1
        let rows = breakdown.rows.sorted { $0.fy[safe: year] ?? 0 > $1.fy[safe: year] ?? 0 }
        let top = rows.first?.fy[safe: year] ?? 1
        let total = rows.reduce(0) { $0 + ($1.fy[safe: year] ?? 0) }
        let limit = byState ? rows.count : 8
        Section {
            Picker("Break down by", selection: $byState) {
                Text("Industry").tag(false)
                Text("State").tag(true)
            }
            .pickerStyle(.segmented)
            .listRowSeparator(.hidden)
            ForEach(showAll ? rows : Array(rows.prefix(limit))) { row in
                NavigationLink { BreakdownTrend(row: row, breakdown: breakdown) } label: {
                    BreakdownRow(row: row, year: year, top: top, total: total, shortNames: byState)
                }
            }
            if rows.count > limit {
                Button(showAll ? "Show fewer" : "Show all \(rows.count) industries") { withAnimation { showAll.toggle() } }
                    .font(.subheadline)
            }
        } header: {
            Text("Where, 20\(breakdown.fys[safe: year]?.replacingOccurrences(of: "-", with: "–") ?? "")")
        } footer: {
            Text(byState ? "By where each company mainly did business. Share of the year's total, and change on the year before. Tap one for its monthly trend."
                         : "Share of the year's total, and change on the year before. ASIC publishes this from July 2021. Tap one for its monthly trend.")
        }
        .onChange(of: byState) { showAll = false }
    }
}

/// Big latest number, its change on a year earlier, and the high and low points.
private struct EconomyHeadline: View {
    let series: EconSeries
    let title: String

    var body: some View {
        let pts = series.points
        if let last = pts.last {
            let yearAgo = pts.last { $0.date <= Calendar.current.date(byAdding: .month, value: -11, to: last.date)! }
            let hi = pts.max { $0.value < $1.value }, lo = pts.min { $0.value < $1.value }
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(series.format(last.value)).font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .minimumScaleFactor(0.6).lineLimit(1)
                        if let prev = yearAgo, prev.date != last.date {
                            change(last.value, prev.value)
                        }
                    }
                    Text(series.latest.isEmpty ? "" : "Latest: \(series.latest)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                HStack(spacing: 0) {
                    if let hi { metric("Highest", series.format(hi.value), hi.date) }
                    if let lo { metric("Lowest", series.format(lo.value), lo.date) }
                }
            }
            .padding(.vertical, 6)
        }
    }

    @ViewBuilder
    private func change(_ now: Double, _ before: Double) -> some View {
        let up = now > before
        let pct = before != 0 && !["%", "% of GDP"].contains(series.unit) ? abs((now - before) / before * 100) : nil
        let text = pct.map { String(format: "%.0f%%", $0) } ?? series.format(abs(now - before)).replacingOccurrences(of: "-", with: "")
        Label("\(text) on a year ago", systemImage: up ? "arrow.up.right" : "arrow.down.right")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(now == before ? Color.secondary : Color.primary.opacity(0.75))
    }

    /// "Jun 2025", or "2024–25" for financial-year figures (dated at the end of June).
    private func when(_ date: Date) -> String {
        if series.freq == "Y" { return date.formatted(.dateTime.year()) }
        guard series.freq == "FY" else { return date.formatted(.dateTime.month(.abbreviated).year()) }
        let y = Calendar.current.component(.year, from: date)
        return "\(y - 1)–\(String(format: "%02d", y % 100))"
    }

    private func metric(_ label: String, _ value: String, _ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
            Text(when(date)).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct BreakdownRow: View {
    let row: EconomyData.Breakdown.Row
    let year: Int
    let top: Int
    let total: Int
    var shortNames = false

    private static let short = ["New South Wales": "NSW", "Victoria": "VIC", "Queensland": "QLD", "Western Australia": "WA",
                                "South Australia": "SA", "Tasmania": "TAS", "Australian Capital Territory": "ACT",
                                "Northern Territory": "NT"]

    var body: some View {
        let value = row.fy[safe: year] ?? 0
        let prev = row.fy[safe: year - 1]
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(shortNames ? (Self.short[row.name] ?? row.name) : row.name)
                    .font(.subheadline).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text(value.formatted()).font(.subheadline.monospacedDigit().weight(.semibold))
                if total > 0 {
                    Text("\(Int((Double(value) / Double(total) * 100).rounded()))%")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }
                if let prev, prev > 0 {
                    let change = (Double(value - prev) / Double(prev) * 100).rounded()
                    Text(change == 0 ? "0%" : String(format: "%@%.0f%%", change > 0 ? "▲" : "▼", abs(change)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(change == 0 ? .secondary : change > 0 ? Color.red : Color.green)
                        .frame(width: 48, alignment: .trailing)
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(Color.orange.gradient)
                        .frame(width: max(4, geo.size.width * Double(value) / Double(max(top, 1))))
                }
            }
            .frame(height: 5)
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Monthly companies entering administration for one industry or state.
private struct BreakdownTrend: View {
    let row: EconomyData.Breakdown.Row
    let breakdown: EconomyData.Breakdown
    @State private var selected: Date?

    private var points: [(date: Date, value: Int)] {
        zip(breakdown.months, row.monthly).compactMap { m, v in isoDate(m + "-15") == .now ? nil : (isoDate(m + "-15"), v) }
    }

    var body: some View {
            List {
                Section {
                    Chart {
                        ForEach(points, id: \.date) { p in
                            BarMark(x: .value("Month", p.date, unit: .month), y: .value("Companies", p.value))
                                .foregroundStyle(Color.orange.gradient)
                        }
                        if let d = selected, let p = points.last(where: { $0.date <= d }) {
                            RuleMark(x: .value("Selected", p.date, unit: .month))
                                .foregroundStyle(.secondary)
                                .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                    ChartReadout {
                                        Text(p.date.formatted(.dateTime.month(.wide).year())).fontWeight(.semibold)
                                        ReadoutRow(color: .orange, label: "Companies", value: p.value.formatted())
                                    }
                                }
                        }
                    }
                    .pressAndHoldSelection($selected)
                    .frame(height: 240)
                    .padding(.vertical, 6)
                } footer: {
                    Text("Companies entering external administration for the first time each month. One large group of related companies can make a single month spike.")
                }
                Section("By financial year") {
                    ForEach(Array(breakdown.fys.enumerated()), id: \.offset) { i, fy in
                        HStack {
                            Text("20" + fy.replacingOccurrences(of: "-", with: "–"))
                            if i >= breakdown.completeFYs {
                                Text("so far").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text((row.fy[safe: i] ?? 0).formatted()).monospacedDigit()
                        }
                        .font(.subheadline)
                    }
                }
            }
            .wideScreenMargins()
            .navigationTitle(row.name)
            .navigationBarTitleDisplayMode(.inline)
    }
}

/// A figure by state, industry or category: one card, with a switch when there's more than one way to split it.
private struct SplitSection: View {
    let splits: [EconomyData.Split]
    let national: EconSeries?
    let title: String
    @State private var choice = 0
    @State private var showAll = false

    var body: some View {
        let split = splits[min(choice, splits.count - 1)]
        let rows = split.rows.sorted { ($0.latest?.value ?? 0) > ($1.latest?.value ?? 0) }
        let top = rows.map { abs($0.latest?.value ?? 0) }.max() ?? 1
        let limit = 8
        let newest = rows.compactMap { $0.latest?.date }.max() ?? ""
        Section {
            if splits.count > 1 {
                Picker("Break down by", selection: $choice) {
                    ForEach(Array(splits.enumerated()), id: \.offset) { i, s in Text(s.label).tag(i) }
                }
                .pickerStyle(.segmented)
                .listRowSeparator(.hidden)
            }
            ForEach(showAll ? rows : Array(rows.prefix(limit))) { row in
                NavigationLink { SplitTrend(split: split, row: row, national: split.national ? national : nil, title: title) } label: {
                    SplitRow(split: split, row: row, top: top)
                }
            }
            if rows.count > limit {
                Button(showAll ? "Show fewer" : "Show all \(rows.count)") { withAnimation { showAll.toggle() } }
                    .font(.subheadline)
            }
        } header: {
            Text("By \(split.label.lowercased()), \(EconSeries.period(newest, freq: split.freq))")
        } footer: {
            Text("\(split.note) Change is on a year earlier. Tap one for its trend. Source: \(split.source).")
        }
        .onChange(of: choice) { showAll = false }
    }
}

private struct SplitRow: View {
    let split: EconomyData.Split
    let row: EconomyData.Split.Row
    let top: Double

    private static let short = ["New South Wales": "NSW", "Victoria": "VIC", "Queensland": "QLD", "Western Australia": "WA",
                                "South Australia": "SA", "Tasmania": "TAS", "Australian Capital Territory": "ACT",
                                "Northern Territory": "NT"]

    var body: some View {
        let value = row.latest?.value ?? 0
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text((Self.short[row.name] ?? row.name) + (row.isTrend ? " (trend)" : "")).font(.subheadline).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text(split.format(value, row: row)).font(.subheadline.monospacedDigit().weight(.semibold))
                    .lineLimit(1).fixedSize()
                SplitChange(split: split, row: row).frame(width: 66, alignment: .trailing)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.15))
                    Capsule().fill(value < 0 ? AnyShapeStyle(Color.red.gradient) : AnyShapeStyle(Color.teal.gradient))
                        .frame(width: max(4, geo.size.width * abs(value) / max(top, 0.0001)))
                }
            }
            .frame(height: 5)
        }
        .padding(.vertical, 2)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// "▲0.4 pts" or "▼3%" on a year earlier, green or red by which way is better.
private struct SplitChange: View {
    let split: EconomyData.Split
    let row: EconomyData.Split.Row

    var body: some View {
        if let now = row.latest?.value, let then = row.yearEarlier?.value {
            let diff = split.change == "pct" ? (then == 0 ? 0 : (now / then - 1) * 100) : now - then
            let shown = split.change == "pct" ? diff.rounded() : (diff * 10).rounded() / 10
            let up = shown > 0
            let color: Color = shown == 0 || split.good == nil ? .secondary
                : (up == (split.good == "up")) ? .green : .red
            // "abs": the change in the figure's own units ($bn for budget balances), not "points".
            let number = split.change == "pct" ? String(format: "%.0f%%", abs(shown))
                : split.change == "abs" ? split.prefix + String(format: "%.1f", abs(shown)) + split.suffix
                : String(format: "%.1f pts", abs(shown))
            Text(shown == 0 ? (split.change == "pct" ? "0%" : split.change == "abs" ? "no change" : "0 pts") : (up ? "▲" : "▼") + number)
                .font(.caption.monospacedDigit()).foregroundStyle(color).lineLimit(1)
        }
    }
}

/// One row's history, with the national figure dashed alongside where they share a unit.
private struct SplitTrend: View {
    let split: EconomyData.Split
    let row: EconomyData.Split.Row
    let national: EconSeries?
    let title: String
    @State private var selected: Date?

    private var points: [(date: Date, value: Double)] { row.points.map { (isoDate($0.date), $0.value) } }
    private var nationalPoints: [(date: Date, value: Double)] {
        guard let national, let first = points.first?.date else { return [] }
        return national.points.filter { $0.date >= first }
    }

    var body: some View {
        List {
            Section {
                Chart {
                    ForEach(points, id: \.date) { p in
                        LineMark(x: .value("Date", p.date), y: .value(title, p.value), series: .value("Series", row.name))
                            .foregroundStyle(Color.teal)
                            .interpolationMethod(split.freq == "FY" || split.freq == "Y" ? .linear : .monotone)
                    }
                    ForEach(nationalPoints, id: \.date) { p in
                        LineMark(x: .value("Date", p.date), y: .value(title, p.value), series: .value("Series", "Australia"))
                            .foregroundStyle(Color.secondary)
                            .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    }
                    if let d = selected, let p = points.last(where: { $0.date <= d }) {
                        RuleMark(x: .value("Selected", p.date))
                            .foregroundStyle(.secondary)
                            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                                ChartReadout {
                                    Text(EconSeries.period(isoFormatter.string(from: p.date), freq: split.freq)).fontWeight(.semibold)
                                    ReadoutRow(color: .teal, label: row.name, value: split.format(p.value, row: row))
                                    if let n = nationalPoints.last(where: { $0.date <= p.date }), let national {
                                        ReadoutRow(color: .secondary, label: "Australia", value: national.format(n.value))
                                    }
                                }
                            }
                    }
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .pressAndHoldSelection($selected)
                .frame(height: 240)
                .padding(.vertical, 6)
                if national != nil && !nationalPoints.isEmpty {
                    HStack(spacing: 14) {
                        Label { Text(row.name) } icon: { Capsule().fill(Color.teal).frame(width: 14, height: 3) }
                        Label { Text("Australia") } icon: { Capsule().fill(Color.secondary).frame(width: 14, height: 3) }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
            } footer: {
                Text(split.note)
            }
            Section {
                if let p = row.latest {
                    LabeledContent(EconSeries.period(p.date, freq: split.freq), value: split.format(p.value, row: row))
                }
                if let p = row.yearEarlier {
                    LabeledContent(EconSeries.period(p.date, freq: split.freq), value: split.format(p.value, row: row))
                }
                LabeledContent("Change") { SplitChange(split: split, row: row) }
            } header: {
                Text("Latest and a year earlier")
            } footer: {
                Text("Source: \(split.source).")
            }
        }
        .wideScreenMargins()
        .navigationTitle(row.name + (row.isTrend ? " (trend)" : ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}


// MARK: - One state's figures

extension EconomyData.Indicator.Point {
    init(date: String, value: Double) { self.date = date; self.value = value; self.extra = nil }
}

/// Which breakdown row stands for a state in each figure (inflation is measured in the capital city).
enum StateEconomy {
    static let capital: [Jurisdiction: String] = [.nsw: "Sydney", .vic: "Melbourne", .qld: "Brisbane", .wa: "Perth", .sa: "Adelaide",
                                                  .tas: "Hobart", .act: "Canberra", .nt: "Darwin"]
    /// "New South Wales", but the ABS's "Australian Capital Territory" for the ACT.
    static func name(_ j: Jurisdiction) -> String {
        switch j { case .act: "Australian Capital Territory"; default: j.label }
    }
    /// Figures that aren't published by state (set nationally, or the ABS doesn't split them).
    static let nationalOnly = "The cash rate, mortgage rates, the minimum wage, business power and loan rates, federal spending and tax, spending by category, the dollar and trade are national figures, so they aren't shown for a state. Inflation, rents and median house and unit prices are for the capital city; electricity and gas prices are national. Assault rates are only shown for a state, and not for Victoria, which doesn't release them."

    /// Each figure's state history as a breakdown row, keyed by figure id.
    static func rows(_ data: EconomyData, _ j: Jurisdiction) -> [String: (split: EconomyData.Split, row: EconomyData.Split.Row)] {
        guard j != .federal else { return [:] }
        var out: [String: (EconomyData.Split, EconomyData.Split.Row)] = [:]
        for (id, splits) in data.breakdowns ?? [:] {
            let byCity = ["inflation", "rents", "housePrice", "unitPrice"].contains(id)
            let label = byCity ? "City" : "State"
            let want = byCity ? capital[j] : name(j)
            if let split = splits.first(where: { $0.label == label }), let row = split.rows.first(where: { $0.name == want }) {
                out[id] = (split, row)
            }
        }
        // Company insolvencies by state (ASIC), per complete financial year.
        if let st = data.insolvencies.byState, let r = st.rows.first(where: { $0.name == name(j) }) {
            var pts = st.fys.prefix(st.completeFYs).enumerated().compactMap { i, fy -> EconomyData.Indicator.Point? in
                guard let v = r.fy[safe: i], let end = Int(fy.suffix(2)) else { return nil }
                return EconomyData.Indicator.Point(date: "20\(String(format: "%02d", end))-06-30", value: Double(v))
            }
            // The full history from 2005–06, where the data file has it.
            if let hist = data.insolvencies.stateYears?[r.name], hist.count > pts.count {
                pts = hist.compactMap { yv in
                    yv.count == 2 ? EconomyData.Indicator.Point(date: "\(yv[0] + 1)-06-30", value: Double(yv[1])) : nil
                }
            }
            let split = EconomyData.Split(label: "State", freq: "FY", decimals: 0, prefix: "", suffix: " companies", change: "pct",
                                          good: "down", note: "Companies entering external administration for the first time each financial year, by where they mainly did business. From 2005–06 (ASIC's historical table to 2021–22, then its current release).",
                                          source: "ASIC Insolvency Statistics, Series 1 (tables 1.1 and 1.3)", national: false,
                                          rows: [.init(name: r.name, points: pts, suffix: nil)])
            out["insolvencies"] = (split, split.rows[0])
        }
        return out
    }

    /// The state's figures as chart series (same ids, so colours and cards match the national view).
    static func series(_ data: EconomyData, _ j: Jurisdiction, national: [String: EconSeries]) -> [String: EconSeries] {
        var out: [String: EconSeries] = [:]
        for (id, pair) in rows(data, j) {
            let (split, row) = pair
            let base = national[id]
            var title = base?.title ?? id
            var chip = base?.chip ?? id
            if id == "inflation" { title = "Inflation (\(row.name))"; chip = "Inflation" }
            if id == "rents" { title = "Rent increases (\(row.name))"; chip = "Rents" }
            if id == "gdp" { title = "Spending growth (state final demand)"; chip = "State spending" }
            if id == "homePrices" { title = "Average home price" }
            if id == "housePrice" { title = "Median house price (\(row.name))" }
            if id == "unitPrice" { title = "Median unit price (\(row.name))" }
            if id == "assault" { title = "Assault rate"; chip = "Assault" }
            if row.isTrend { title += " (trend)" }
            var s = EconSeries(id: id, title: title, chip: chip,
                               unit: split.prefix + (row.suffix ?? split.suffix) + (EconSeries.ownScale.contains(id) ? " " + id : ""),
                               points: row.points.map { (isoDate($0.date), $0.value) }, step: false,
                               format: { split.format($0, row: row) + (id == "migration" ? " people" : "") },
                               latest: row.points.last.map { EconSeries.period($0.date, freq: split.freq) } ?? "",
                               freq: split.freq)
            s.bars = s.points
            out[id] = s
        }
        return out
    }

    /// Premiers (or chief ministers) since 2006, for the shading.
    static func terms(_ leaders: [Leader]) -> [EconomyData.Term] {
        leaders.map { EconomyData.Term(pm: String($0.name.split(separator: " ").last ?? ""), party: $0.party, start: $0.start,
                                       end: $0.end.isEmpty ? nil : $0.end) }
    }
}


/// The layout from the newest economy.json, set when it loads (DataStore). Read while drawing the Economy page.
enum RemoteLayout {
    nonisolated(unsafe) static var current: EconomyData.Layout?
}

extension Color {
    /// "#RRGGBB" or "RRGGBB".
    init?(hexString hex: String) {
        let h = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

/// One block on the Economy page: a topic card or a chart the person made.
enum EconomyBlock: Identifiable {
    case card(EconomyCard), chart(CustomChart)
    var id: String {
        switch self {
        case .card(let c): c.id
        case .chart(let c): c.orderID
        }
    }
}

extension CustomChart {
    /// The section name for charts people make, in Customise Economy.
    static let group = "Your charts"
    /// Its place in the saved page order (beside the topic cards' ids).
    var orderID: String { "chart:\(id.uuidString)" }
    var item: EconomyItem {
        EconomyItem(id: orderID, chip: name, title: name.isEmpty ? "Untitled chart" : name, group: Self.group)
    }
}
