import SwiftUI
import Charts

// MARK: - Data (built by tools/build_econ.py from RBA, ABS and ASIC)

struct EconomyData: Codable {
    struct Term: Codable, Identifiable {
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
    struct Insolvencies: Codable { let years: [YearValue] }
    struct Unemployment: Codable { let points: [RatePoint], latest: RatePoint }

    let terms: [Term]
    let cashRate: CashRate
    /// Monthly unemployment rate. Optional so older data files still load.
    let unemployment: Unemployment?
    let migration: Migration
    let insolvencies: Insolvencies
    let built: String
    let sources: [String: String]
}

private func isoDate(_ s: String) -> Date {
    let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
    f.timeZone = TimeZone(identifier: "Australia/Sydney")
    return f.date(from: s) ?? .now
}

private func monthYear(_ s: String) -> String {
    let f = DateFormatter(); f.dateFormat = "MMM yyyy"; f.locale = Locale(identifier: "en_AU")
    return f.string(from: isoDate(s))
}

private func compact(_ n: Int) -> String {
    abs(n) >= 100_000 ? "\(Int((Double(n) / 1000).rounded()))k"
        : abs(n) >= 1000 ? String(format: "%.1fk", Double(n) / 1000).replacingOccurrences(of: ".0k", with: "k") : "\(n)"
}

// MARK: - Screen

struct EconomyScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @State private var indicator: Indicator = .cashRate
    @Environment(\.horizontalSizeClass) private var sizeClass

    enum Indicator: String, CaseIterable, Identifiable {
        case cashRate = "Rates", unemployment = "Jobs", migration = "Migration", insolvencies = "Insolvencies"
        var id: String { rawValue }
    }

    var body: some View {
        StackRoot(embedded: embedded) {
            Group {
                if let data = store.economyData {
                    if sizeClass == .regular {
                        // Wide screens (iPad, unfolded iPhone Duo): chart on the left, the prime-minister
                        // breakdown on the right, half each (on the Duo the split sits on the fold).
                        GeometryReader { geo in
                            let total = geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing
                            HStack(spacing: 0) {
                                List {
                                    chartSection(data)
                                    keepInMindSection(data)
                                }
                                // Breathing room either side of the divider (the Duo's fold).
                                .contentMargins(.trailing, 24, for: .scrollContent)
                                List { byPMSection(data) }
                                    .contentMargins(.leading, 24, for: .scrollContent)
                                    .frame(width: max(300, total / 2 - geo.safeAreaInsets.trailing))
                                    .overlay(alignment: .leading) { Divider().ignoresSafeArea() }
                            }
                        }
                    } else {
                        List {
                            chartSection(data)
                            byPMSection(data)
                            keepInMindSection(data)
                        }
                    }
                } else {
                    ContentUnavailableView("No economic data", systemImage: "chart.line.uptrend.xyaxis",
                                           description: Text("Run tools/build_econ.py, then rebuild the app."))
                }
            }
            .task { await store.refreshEconomy() }
            .refreshable { await store.refreshEconomy() }
            .navigationTitle("Economy")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func chartSection(_ data: EconomyData) -> some View {
        Section {
            Picker("Indicator", selection: $indicator) {
                ForEach(Indicator.allCases.filter { $0 != .unemployment || data.unemployment != nil }) {
                    Text($0.rawValue).tag($0)
                }
            }
            .pickerStyle(.segmented)
            switch indicator {
            case .cashRate: CashRateChart(data: data)
            case .unemployment:
                if let u = data.unemployment { UnemploymentChart(data: u, terms: data.terms) }
            case .migration: YearBars(years: data.migration.years, terms: data.terms, unit: "people")
            case .insolvencies: YearBars(years: data.insolvencies.years, terms: data.terms, unit: "companies")
            }
            PartyKey()
            PressHint()
        } header: {
            Text(title).textCase(nil).font(.headline).foregroundStyle(.primary)
        } footer: {
            Text(subtitle(data))
        }
    }

    @ViewBuilder
    private func byPMSection(_ data: EconomyData) -> some View {
        Section("By prime minister") {
            switch indicator {
            case .cashRate: RateMovesByPM(data: data)
            case .unemployment:
                if let u = data.unemployment { UnemploymentByPM(data: u, terms: data.terms) }
            case .migration: AveragesByPM(years: data.migration.years, terms: data.terms, perYear: "people a year")
            case .insolvencies: AveragesByPM(years: data.insolvencies.years, terms: data.terms, perYear: "a year")
            }
        }
    }

    @ViewBuilder
    private func keepInMindSection(_ data: EconomyData) -> some View {
        Section {
            Text(context).font(.footnote)
            Text("Source: \(source(data))").font(.caption).foregroundStyle(.secondary)
        } header: {
            Text("Keep in mind")
        }
    }

    private var title: String {
        switch indicator {
        case .cashRate: "RBA cash rate"
        case .unemployment: "Unemployment rate"
        case .migration: "Net overseas migration"
        case .insolvencies: "Company insolvencies"
        }
    }

    private func subtitle(_ d: EconomyData) -> String {
        switch indicator {
        case .cashRate:
            return "The Reserve Bank's official cash rate target since 2006, shaded by the party in government. Now \(String(format: "%.2f", d.cashRate.latest.rate))% (since \(monthYear(d.cashRate.latest.date)))."
        case .unemployment:
            guard let u = d.unemployment else { return "" }
            return "Share of people in the labour force who are out of work and looking for a job, each month since 2006 (seasonally adjusted), shaded by the party in government. Now \(String(format: "%.1f", u.latest.rate))% (\(monthYear(u.latest.date)))."
        case .migration:
            return "People arriving to live in Australia minus people leaving, per financial year (July–June). Latest 12 months to \(monthYear(d.migration.latest12m.to)): \(d.migration.latest12m.value.formatted())."
        case .insolvencies:
            let partial = d.insolvencies.years.last?.partialMonths.map { " The last bar is only \($0) months so far." } ?? ""
            return "Companies entering external administration for the first time, per financial year.\(partial)"
        }
    }

    private var context: String {
        switch indicator {
        case .cashRate:
            "The Reserve Bank sets interest rates independently of the government, responding to inflation, wages, jobs and world conditions. Government spending is one input among many, so a rise or cut under a prime minister doesn't mean they caused it."
        case .unemployment:
            "Unemployment moves with the world economy, interest rates and events like the 2008 financial crisis and COVID, as well as government policy. The ABS updates it every month and revises recent months slightly. Someone counts as unemployed only if they have no paid work and are actively looking."
        case .migration:
            "Much of net overseas migration — students, New Zealand citizens, returning Australians, visa processing times, and world events like COVID — sits outside the government's annual planning caps. Each year is shown under the party in office for most of it. Recent years are subject to ABS revision."
        case .insolvencies:
            "Insolvencies follow the economy, interest rates and tax enforcement. COVID support and a pause on tax-debt recovery held numbers down in 2020–22, so part of the later rise is catch-up. Australia also has far more registered companies now (about 3.5 million vs 2 million in 2012), so the share failing has not risen as much as the count."
        }
    }

    private func source(_ d: EconomyData) -> String {
        switch indicator {
        case .cashRate: d.sources["cashRate"] ?? ""
        case .unemployment: d.sources["unemployment"] ?? ""
        case .migration: d.sources["migration"] ?? ""
        case .insolvencies: d.sources["insolvencies"] ?? ""
        }
    }
}

private struct PartyKey: View {
    var body: some View {
        HStack(spacing: 14) {
            ForEach([Party.coalition, .ALP]) { p in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 12, height: 8)
                    Text(p == .coalition ? "Coalition (Liberal–National)" : "Labor").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - Charts

private struct CashRateChart: View {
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
            }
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
        .frame(height: 240)
        .padding(.top, 4)
        .accessibilityLabel("Cash rate from \(data.cashRate.points.first?.rate ?? 0)% in 2006 to \(data.cashRate.latest.rate)% now")
    }
}

private struct YearBars: View {
    let years: [EconomyData.YearValue]
    let terms: [EconomyData.Term]
    let unit: String
    @State private var selected: String?

    /// Fit the bars with a little headroom for the labels (and include negatives only if any).
    private var yDomain: ClosedRange<Int> {
        let lo = years.map(\.value).min() ?? 0, hi = years.map(\.value).max() ?? 1
        return min(0, Int(Double(lo) * 1.3))...Int(Double(hi) * 1.12)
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
        .frame(height: 240)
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
            }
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
        .frame(height: 240)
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
