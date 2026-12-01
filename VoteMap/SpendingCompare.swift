import SwiftUI

/// Federal spending by category under Labor and the Coalition, built by tools/build_spending.py
/// (ABS Government Finance Statistics, adjusted for inflation).
struct SpendingCompare: Codable {
    struct PartyFigure: Codable {
        /// Average change a year, after inflation (compound), in per cent.
        let pct: Double
        /// Average change a year in billions of dollars (in `base` dollars).
        let bn: Double
        let years: Int
    }
    struct Row: Codable, Identifiable {
        let id: String
        let name: String
        let chip: String
        /// What the area covers ("Age and disability pensions, family payments, JobSeeker, the NDIS...").
        let about: String?
        /// The latest year's spending, $bn.
        let latest: Double
        let ALP: PartyFigure?
        let COAL: PartyFigure?
        func figure(_ p: Party) -> PartyFigure? { p == .ALP ? ALP : COAL }
    }
    struct GovRow: Codable, Identifiable {
        let id: String
        let name: String
        let chip: String
        /// What the area covers ("Age and disability pensions, family payments, JobSeeker, the NDIS...").
        let about: String?
        let from: Double
        let to: Double
        let pct: Double
        let perYear: Double
    }
    struct Government: Codable, Identifiable {
        let party: Party
        let pms: String
        let from: String
        let to: String
        let years: Int
        /// Measured from its first year rather than the year before (the figures start part-way through it).
        let partial: Bool
        let rows: [GovRow]
        var id: String { from }
    }
    /// The financial year whose dollars everything is in, e.g. "2024–25".
    let base: String
    let from: String
    let to: String
    let years: [String: [String]]
    let yearsNoCovid: [String: [String]]
    let all: [Row]
    let noCovid: [Row]
    let governments: [Government]
    let note: String
    let source: String

    static let categoryIDs = ["spendWelfare", "spendHealth", "spendStates", "spendEducation", "spendDefence", "spendInterest",
                              "spendEconomy", "spendTransport", "spendSafety", "spendEnvironment", "spendHousing", "spendCulture"]
}

/// Labor against the Coalition: how fast each area of spending grew a year under each, or what each government
/// changed from start to finish.
struct SpendingCompareView: View {
    let compare: SpendingCompare
    @State private var byGovernment = false
    @AppStorage("spending.noCovid") private var noCovid = false

    private var rows: [SpendingCompare.Row] { noCovid ? compare.noCovid : compare.all }
    private var years: [String: [String]] { noCovid ? compare.yearsNoCovid : compare.years }

    var body: some View {
        List {
            Section {
                Picker("Show", selection: $byGovernment) {
                    Text("Labor vs Coalition").tag(false)
                    Text("Each government").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if byGovernment {
                Section {
                    GovernmentGrid(governments: compare.governments)
                        .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                } footer: {
                    Text("All amounts are a year's spending after inflation, in \(compare.base) dollars. Each column is shaded in the governing party's colour."
                         + (compare.governments.first?.partial == true ? " \(compare.governments[0].pms) is measured from \(compare.governments[0].from), when the figures start." : ""))
                }
            } else {
                Section {
                    Toggle("Leave out COVID years", isOn: $noCovid)
                    HStack(spacing: 16) {
                        partyKey(.ALP, count: years["ALP"]?.count ?? 0)
                        partyKey(.coalition, count: years["COAL"]?.count ?? 0)
                    }
                    .font(.caption)
                } footer: {
                    Text("Average change each year after inflation, in \(compare.base) dollars. "
                         + (noCovid ? "Leaves out 2019–20 to 2022–23, when COVID spending rose and then fell back." : ""))
                }
                Section("By category") {
                    ForEach(rows) { r in CompareRow(row: r) }
                }
            }
            Section {
                Text(compare.note).font(.footnote).foregroundStyle(.secondary)
                if let url = EconomySources.url(for: "spendWelfare") {
                    Link(destination: url) {
                        Label("Official data: \(compare.source)", systemImage: "building.columns").font(.footnote)
                    }
                }
            }
        }
        .navigationTitle("Spending: Labor vs Coalition")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func partyKey(_ p: Party, count: Int) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 14, height: 8)
            Text("\(p == .ALP ? "Labor" : "Coalition") · \(count) years").foregroundStyle(.secondary)
        }
    }

    private func governmentSection(_ g: SpendingCompare.Government) -> some View {
        Section {
            ForEach(g.rows) { r in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.subheadline)
                        Text("$\(r.from, specifier: "%.1f")bn → $\(r.to, specifier: "%.1f")bn")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(signed(r.pct) + "%").font(.subheadline.monospacedDigit().weight(.semibold))
                            .foregroundStyle(r.pct >= 0 ? Color.primary : Color.secondary)
                        Text(signed(r.perYear) + "% a year").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } header: {
            HStack(spacing: 8) {
                Circle().fill(g.party.color).frame(width: 10, height: 10)
                Text(g.pms).textCase(nil)
                Text("\(g.from) to \(g.to)").textCase(nil).font(.caption).foregroundStyle(.secondary)
            }
        } footer: {
            Text("\(g.from) to \(g.to), after inflation."
                 + (g.partial ? " Measured from \(g.from), when the figures start, so its first months aren't counted." : ""))
        }
    }
}

/// "+$10.1bn", "−$0.3bn".
private func money(_ v: Double) -> String {
    (v > 0 ? "+" : v < 0 ? "−" : "") + "$" + abs(v).formatted(.number.precision(.fractionLength(1))) + "bn"
}

private func signed(_ v: Double) -> String {
    (v > 0 ? "+" : v < 0 ? "−" : "") + abs(v).formatted(.number.precision(.fractionLength(1)))
}

/// One category: Labor's and the Coalition's average yearly change as bars either side of zero.
private struct CompareRow: View {
    let row: SpendingCompare.Row

    var body: some View {
        let scale = max(abs(row.ALP?.pct ?? 0), abs(row.COAL?.pct ?? 0), 1)
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                CategoryName(title: row.name, about: row.about) {
                    Text(row.name).font(.subheadline.weight(.medium))
                }
                Spacer()
                Text("$\(row.latest, specifier: "%.1f")bn a year now").font(.caption).foregroundStyle(.secondary)
            }
            bar(.ALP, scale: scale)
            bar(.coalition, scale: scale)
            if let a = row.ALP?.pct, let c = row.COAL?.pct {
                Text(verdict(a, c)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func bar(_ p: Party, scale: Double) -> some View {
        let f = row.figure(p)
        let v = f?.pct ?? 0
        return HStack(spacing: 8) {
            Text(p == .ALP ? "Labor" : "Coalition").font(.caption).foregroundStyle(.secondary)
                .frame(width: 66, alignment: .leading)
            GeometryReader { geo in
                let half = geo.size.width / 2
                let w = max(2, half * min(abs(v) / scale, 1))
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.secondary.opacity(0.35)).frame(width: 1).offset(x: half)
                    RoundedRectangle(cornerRadius: 3).fill(p.color)
                        .frame(width: w, height: 12)
                        .offset(x: v >= 0 ? half : half - w)
                }
                .frame(maxHeight: .infinity)
            }
            .frame(height: 14)
            Text(f.map { "\(signed($0.pct))% · \(money($0.bn))" } ?? "–")
                .font(.caption.monospacedDigit())
                .frame(width: 112, alignment: .trailing)
        }
    }

    private func verdict(_ a: Double, _ c: Double) -> String {
        if abs(a - c) < 0.3 { return "Grew at about the same pace under both." }
        let faster = a > c ? "Labor" : "the Coalition"
        if a < 0 && c < 0 { return "Fell under both, more slowly under \(a > c ? "Labor" : "the Coalition")." }
        if min(a, c) < 0 { return "Rose under \(faster), fell under \(a > c ? "the Coalition" : "Labor")." }
        return "Grew faster under \(faster)."
    }
}


/// Each government side by side: a row per area of spending, a column per government. Each cell leads with the dollars
/// (what was spent in the government's last year), then the change with an arrow. Columns come from the data, so a new
/// government adds a column; once they don't all fit, the columns scroll sideways (newest showing first) while the area
/// names stay put.
private struct GovernmentGrid: View {
    let governments: [SpendingCompare.Government]
    @State private var perYear = true
    @Environment(\.horizontalSizeClass) private var sizeClass

    private let headerHeight: CGFloat = 70
    private let rowHeight: CGFloat = 54

    var body: some View {
        let ids = governments.first?.rows.map(\.id) ?? []
        let compact = sizeClass == .compact
        let nameWidth: CGFloat = compact ? 78 : 210
        VStack(alignment: .leading, spacing: 12) {
            Picker("Change", selection: $perYear) {
                Text("Growth a year").tag(true)
                Text("Whole term").tag(false)
            }
            .pickerStyle(.segmented)
            Text(perYear
                 ? "Spending in each government's last year, and how fast it grew (↑) or shrank (↓) each year on average."
                 : "Spending in each government's last year, and how much it rose (↑) or fell (↓) over the whole term.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            GeometryReader { geo in
                let available = geo.size.width - nameWidth
                let colWidth = max(compact ? 84 : 130, available / CGFloat(max(governments.count, 1)))
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        Color.clear.frame(width: nameWidth - 8, height: headerHeight)
                        ForEach(ids, id: \.self) { id in
                            let row = governments.lazy.compactMap { g in g.rows.first { $0.id == id } }.first
                            CategoryName(title: row?.name ?? id, about: row?.about) {
                                Text(compact ? (id == "spendTotal" ? "Total" : row?.chip ?? id) : row?.name ?? id)
                                    .font(id == "spendTotal" ? .subheadline.weight(.semibold) : .subheadline)
                                    .lineLimit(2).minimumScaleFactor(0.85)
                            }
                            .frame(width: nameWidth - 8, height: rowHeight, alignment: .leading)
                        }
                    }
                    .frame(width: nameWidth)
                    ScrollView(.horizontal, showsIndicators: governments.count * Int(colWidth) > Int(available)) {
                        HStack(alignment: .top, spacing: 0) {
                            ForEach(governments) { g in column(g, ids: ids).frame(width: colWidth) }
                        }
                    }
                    .defaultScrollAnchor(.trailing)   // newest government first when they don't all fit
                }
            }
            .frame(height: headerHeight + rowHeight * CGFloat(ids.count))
        }
        .animation(.snappy, value: perYear)
    }

    private func column(_ g: SpendingCompare.Government, ids: [String]) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 2) {
                Text(shortName(g.pms)).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.8)
                Text("\(g.from.prefix(4))–\(g.to.suffix(2))").font(.caption2).foregroundStyle(.secondary)
                Capsule().fill(g.party.color).frame(width: 28, height: 4).padding(.top, 2)
            }
            .frame(height: headerHeight)
            ForEach(ids, id: \.self) { id in
                let r = g.rows.first { $0.id == id }
                cell(r).frame(height: rowHeight)
                    .background(alignment: .top) {
                        if id != ids.first { Rectangle().fill(Color.secondary.opacity(0.15)).frame(height: 0.5) }
                    }
            }
        }
        .padding(.horizontal, 4)
        .background(g.party.color.opacity(0.07), in: .rect(cornerRadius: 10))
        .padding(.horizontal, 2)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func cell(_ r: SpendingCompare.GovRow?) -> some View {
        if let r {
            let change = perYear ? r.perYear : r.pct
            VStack(spacing: 2) {
                Text("$\(r.to, specifier: r.to >= 100 ? "%.0f" : "%.1f")bn")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                Text(perYear ? "\(arrow(change)) \(pctText(change)) a yr"
                             : "\(arrow(change)) \(dollars(r.to - r.from)) · \(pctText(change))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.75)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(r.name): $\(r.to, specifier: "%.1f") billion, \(change >= 0 ? "up" : "down") \(pctText(change))\(perYear ? " a year" : "")")
        } else {
            Text("–").foregroundStyle(.tertiary).frame(maxWidth: .infinity)
        }
    }

    private func arrow(_ v: Double) -> String { v > 0.05 ? "↑" : v < -0.05 ? "↓" : "→" }
    private func pctText(_ v: Double) -> String { abs(v).formatted(.number.precision(.fractionLength(1))) + "%" }
    private func dollars(_ v: Double) -> String { "$" + abs(v).formatted(.number.precision(.fractionLength(1))) + "bn" }

    /// "Abbott – Turnbull – Morrison" -> "Abbott–Morrison" so columns stay narrow.
    private func shortName(_ pms: String) -> String {
        let names = pms.components(separatedBy: " – ")
        return names.count > 2 ? "\(names.first!)–\(names.last!)" : names.joined(separator: "–")
    }
}


/// A spending area's name with a small info mark: tap it for what the area covers (welfare is far more than the NDIS).
private struct CategoryName<Label: View>: View {
    let title: String
    let about: String?
    @ViewBuilder let label: () -> Label
    @State private var showing = false

    var body: some View {
        if let about, !about.isEmpty {
            Button { showing = true } label: {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    label()
                    Image(systemName: "info.circle").font(.caption2).foregroundStyle(.secondary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows what this area of spending covers")
            .popover(isPresented: $showing) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.headline)
                    Text(about).font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding()
                .frame(idealWidth: 320, maxWidth: 360)
                .presentationCompactAdaptation(.popover)
            }
        } else {
            label()
        }
    }
}
