import SwiftUI

/// An upper house count (Victoria's Legislative Council so far): each region's party groups with first-preference
/// votes and quotas, and the elected members once a region is declared. Built by tools/build_data.py
/// (build_vic2026_council) into council-<election id>.json.
struct UpperHouse: Codable {
    struct Group: Codable, Identifiable {
        let code: String
        let name: String
        let party: String
        let votes: Int
        let pct: Double
        /// How many quotas the group's first preferences make (a quota wins one seat).
        let quotas: Double
        var id: String { code }
        var partyValue: Party { Party(rawValue: party) ?? .OTH }
        var color: Color { party == "IND" ? Party.IND.color : partyValue.color }
    }
    struct Region: Codable, Identifiable {
        let name: String
        let seats: Int
        let groups: [Group]
        let formal: Int
        let counted: Double?
        let declared: Bool
        let elected: [String]
        var id: String { name }
        /// The share of the vote that makes one quota: 1 / (seats + 1).
        var quotaPct: Double { 100 / Double(seats + 1) }
        /// Seats a group has already won on its own first preferences.
        func fullQuotas(_ g: Group) -> Int { Int(g.quotas.rounded(.down)) }
        var decidedOnQuotas: Int { min(seats, groups.reduce(0) { $0 + fullQuotas($1) }) }
    }
    let id: String
    let house: String
    let regions: [Region]
    let updated: String?
    let seats: Int

    /// Across all regions: each party's full quotas and vote share, biggest first.
    var parties: [(name: String, party: String, color: Color, quotas: Int, pct: Double)] {
        var by: [String: (name: String, color: Color, quotas: Int, votes: Int)] = [:]
        for r in regions {
            for g in r.groups {
                let key = g.party == "OTH" || g.party == "IND" ? g.party : g.party
                let label = g.party == "OTH" ? "Other" : g.party == "IND" ? "Independent" : (g.party == "COAL" ? "Liberal / Nationals" : g.partyValue.name)
                var e = by[key] ?? (label, g.color, 0, 0)
                e.quotas += r.fullQuotas(g)
                e.votes += g.votes
                by[key] = e
            }
        }
        let formal = max(regions.reduce(0) { $0 + $1.formal }, 1)
        return by.map { (name: $0.value.name, party: $0.key, color: $0.value.color, quotas: $0.value.quotas,
                         pct: 100 * Double($0.value.votes) / Double(formal)) }
            .sorted { ($0.quotas, $0.pct) > ($1.quotas, $1.pct) }
    }
    var decidedOnQuotas: Int { regions.reduce(0) { $0 + $1.decidedOnQuotas } }
}

/// Results list: the upper house at a glance (seats won on full quotas so far, by party).
struct UpperHouseSummary: View {
    let council: UpperHouse

    var body: some View {
        let rows = council.parties.filter { $0.quotas > 0 || $0.pct >= 1 }
        Section {
          VStack(alignment: .leading, spacing: 7) {
            ForEach(rows, id: \.party) { p in
                HStack {
                    Circle().fill(p.color).frame(width: 8, height: 8)
                    Text(p.name)
                    Spacer()
                    Text(p.quotas == 0 ? "–" : "\(p.quotas) \(p.quotas == 1 ? "seat" : "seats")").monospacedDigit()
                    Text("\(p.pct, specifier: "%.1f")%").monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                }
                .font(.subheadline)
            }
            HStack {
                Circle().fill(Color.gray.opacity(0.5)).frame(width: 8, height: 8)
                Text("Still to be decided by preferences").foregroundStyle(.secondary)
                Spacer()
                Text("\(council.seats - council.decidedOnQuotas) seats").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.subheadline)
          }
          .padding(.vertical, 4)
        } header: {
            Text("\(council.house): \(council.seats) seats")
        } footer: {
            Text("Seats here are ones a party has already won on its own first preferences (a full quota). The rest are decided when preferences are distributed after counting finishes, usually two to three weeks after polling day. Percentages are first-preference vote share across all regions.")
        }
    }
}

/// A region row in the Results list.
struct UpperHouseRegionRow: View {
    let region: UpperHouse.Region

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(region.name).font(.subheadline.weight(.semibold))
            Text(status).font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 2) {
                ForEach(region.groups.prefix(6)) { g in
                    Rectangle().fill(g.color).frame(width: max(2, CGFloat(g.pct) * 2.4), height: 6)
                }
            }
            .clipShape(.capsule)
        }
    }

    private var status: String {
        if region.declared { return "Declared · \(region.elected.count) elected" }
        var s = "\(region.decidedOnQuotas) of \(region.seats) seats on full quotas"
        if let c = region.counted { s += " · \(Int(c.rounded()))% counted" }
        return s
    }
}

/// One region's count: elected members (once declared), then every group with its vote and quotas.
struct UpperHouseRegionView: View {
    let region: UpperHouse.Region
    let house: String

    var body: some View {
        List {
            Section {
                LabeledContent("Seats", value: "\(region.seats)")
                if let c = region.counted { LabeledContent("Counted", value: "\(Int(c.rounded()))% of enrolled voters") }
                LabeledContent("One quota", value: String(format: "%.1f%% of the vote", region.quotaPct))
            } footer: {
                Text(region.declared ? "Declared by the VEC." : "Not yet declared. A group with a full quota has won a seat; the remaining seats go to the groups that do best once preferences are distributed.")
            }
            if !region.elected.isEmpty {
                Section("Elected") { ForEach(region.elected, id: \.self) { Text($0) } }
            }
            Section("First preferences by group") {
                ForEach(region.groups) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(g.name).font(.subheadline.weight(.medium)).lineLimit(2)
                            Spacer()
                            Text("\(g.pct, specifier: "%.1f")%").font(.subheadline.weight(.semibold)).monospacedDigit()
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.secondary.opacity(0.15))
                                Capsule().fill(g.color).frame(width: geo.size.width * min(g.pct / 50, 1))
                            }
                        }
                        .frame(height: 6)
                        Text(detail(g)).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle(region.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func detail(_ g: UpperHouse.Group) -> String {
        let base = "\(g.votes.formatted()) votes · " + String(format: "%.2f quotas", g.quotas)
        let won = region.fullQuotas(g)
        guard won > 0 else { return base }
        return base + " · \(won) seat" + (won == 1 ? "" : "s") + " won"
    }
}
