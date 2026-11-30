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
                ForEach(compare.governments) { g in governmentSection(g) }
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
                Text(row.name).font(.subheadline.weight(.medium))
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
