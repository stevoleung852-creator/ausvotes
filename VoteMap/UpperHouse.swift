import SwiftUI

/// An upper house election: each region's party groups with first-preference votes and quotas, the seats each
/// won, and the whole chamber's make-up afterwards. Live counts (Victoria 2026) come from tools/build_data.py
/// (build_vic2026_council); final results from tools/data/upper/<election id>.json. Both ship as
/// council-<election id>.json. Tasmania's Legislative Council, elected separately, ships as council-tas.json
/// with only its make-up.
struct UpperHouse: Codable {
    struct Group: Codable, Identifiable {
        let code: String?
        let name: String
        let party: String
        /// Short display name ("Legalise Cannabis"); falls back to the party's name.
        let label: String?
        let votes: Int?
        let pct: Double
        /// How many quotas the group's first preferences make (a quota wins one seat).
        let quotas: Double
        /// Seats won once preferences were counted (final results only).
        let won: Int?
        var id: String { (code ?? "") + name }
        var partyValue: Party { Party(rawValue: party) ?? .OTH }
        var color: Color { UpperHouse.color(party) }
        var displayName: String { UpperHouse.displayName(party: party, label: label) }
    }
    struct Region: Codable, Identifiable {
        /// A media seat call for one group while counting: seats won and seats likely (ABC News for Victoria 2026).
        struct Call: Codable {
            let group: String
            let won: Int
            let likely: Int
        }
        let name: String
        let seats: Int
        let groups: [Group]
        let formal: Int?
        let counted: Double?
        let declared: Bool
        let elected: [String]
        /// Seat calls while counting, and how many seats they leave in doubt.
        let calls: [Call]?
        let inDoubt: Int?
        var id: String { name }
        /// The share of the vote that makes one quota: 1 / (seats + 1).
        var quotaPct: Double { 100 / Double(seats + 1) }
        /// Seats a group has won: the final result where known, then the seat calls (won or likely), otherwise
        /// full quotas on first preferences.
        func seatsWon(_ g: Group) -> Int {
            if let w = g.won { return w }
            if let calls { return calls.first { $0.group == g.code }.map { $0.won + $0.likely } ?? 0 }
            return Int(g.quotas.rounded(.down))
        }
        /// Of `seatsWon`, how many are only called as likely.
        func seatsLikely(_ g: Group) -> Int {
            g.won == nil ? calls?.first { $0.group == g.code }?.likely ?? 0 : 0
        }
        var hasCalls: Bool { calls != nil && !isFinal && !declared }
        var awaitingQuotas: Bool { !isFinal && formal == nil && !hasCalls && groups.allSatisfy { $0.quotas == 0 } }
        var isFinal: Bool { groups.contains { $0.won != nil } }
        var decided: Int { min(seats, groups.reduce(0) { $0 + seatsWon($1) }) }
    }
    struct Seats: Codable {
        let party: String
        let label: String?
        let seats: Int
        var color: Color { UpperHouse.color(party) }
        var displayName: String { UpperHouse.displayName(party: party, label: label) }
    }
    struct Member: Codable {
        let name: String
        let division: String?
        let party: String
    }

    let id: String
    let house: String
    let regions: [Region]
    let updated: String?
    /// The whole chamber.
    let seats: Int
    /// Seats elected at this election (half the chamber in NSW, SA and most Senate elections).
    let up: Int?
    let source: String?
    let sourceUrl: String?
    /// The whole chamber after this election (elected plus continuing members).
    let composition: [Seats]?
    /// Tasmania: when the make-up was last checked, and its members.
    let asOf: String?
    let members: [Member]?
    /// Who made the seat calls in `regions` (ABC News), a link to them, and when they were last updated.
    let callsSource: String?
    let callsUrl: String?
    let callsUpdated: String?
    var hasCalls: Bool { regions.contains(where: \.hasCalls) }
    /// "Seat calls: ABC News (updated 5:00pm, 16 Dec)."
    var callsCredit: String? {
        guard hasCalls, let callsSource else { return nil }
        return "Seat calls (won or likely): \(callsSource)" + (callsUpdated.map { ", updated \($0)" } ?? "") + "."
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        house = try c.decode(String.self, forKey: .house)
        regions = try c.decodeIfPresent([Region].self, forKey: .regions) ?? []
        updated = try c.decodeIfPresent(String.self, forKey: .updated)
        seats = try c.decode(Int.self, forKey: .seats)
        up = try c.decodeIfPresent(Int.self, forKey: .up)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        sourceUrl = try c.decodeIfPresent(String.self, forKey: .sourceUrl)
        composition = try c.decodeIfPresent([Seats].self, forKey: .composition)
        asOf = try c.decodeIfPresent(String.self, forKey: .asOf)
        members = try c.decodeIfPresent([Member].self, forKey: .members)
        callsSource = try c.decodeIfPresent(String.self, forKey: .callsSource)
        callsUrl = try c.decodeIfPresent(String.self, forKey: .callsUrl)
        callsUpdated = try c.decodeIfPresent(String.self, forKey: .callsUpdated)
    }

    static func color(_ party: String) -> Color {
        switch party {
        case "COAL": Party.coalition.color
        case "OTH": Color(.systemGray)
        default: (Party(rawValue: party) ?? .OTH).color
        }
    }
    static func displayName(party: String, label: String?) -> String {
        if let label, !label.isEmpty { return label }
        switch party {
        case "COAL": return "Liberal / Nationals"
        case "OTH": return "Other"
        default: return (Party(rawValue: party) ?? .OTH).name
        }
    }

    var elected: Int { up ?? seats }
    var isFinal: Bool { !regions.isEmpty && regions.allSatisfy(\.isFinal) }
    var isHalf: Bool { elected < seats }
    /// Which word to use for the regions: states for the Senate, regions elsewhere.
    var regionWord: String { house == "Senate" ? "States and territories" : "Regions" }

    struct PartyRow: Identifiable {
        let key: String
        let name: String
        let color: Color
        let seats: Int
        let pct: Double
        var id: String { key }
    }

    /// Across all regions: each party's seats won at this election and vote share, biggest first. Minor parties
    /// count separately by name (they all share the code OTH).
    var parties: [PartyRow] {
        var by: [String: (name: String, color: Color, seats: Int, votes: Double)] = [:]
        for r in regions {
            for g in r.groups {
                // Senate: the Coalition runs as different tickets by state (joint Liberal/Nationals, Liberal,
                // LNP, CLP), so count them together as it's usually reported.
                // With seat calls (ABC News), count them together the way the calls are reported too.
                let coalition = (house == "Senate" || hasCalls) && ["COAL", "LIB", "NAT", "LNP", "CLP"].contains(g.party)
                // Named independents (David Pocock) get a row each; unnamed independent groups share one.
                let key = coalition ? "COAL" : g.party == "OTH" ? "OTH:" + g.displayName
                    : g.party == "IND" && g.label != nil ? "IND:" + g.displayName : g.party
                var e = by[key] ?? (coalition ? (house == "Senate" ? "Coalition" : "Liberal / Nationals") : g.displayName, coalition ? Party.coalition.color : g.color, 0, 0)
                e.seats += r.seatsWon(g)
                // Votes where known, otherwise the share of this region's formal vote.
                if regions.count == 1 && r.formal == nil {
                    // NSWEC gives percentages before its formal-vote check count.
                    e.votes += g.pct / 100
                } else {
                    e.votes += g.votes.map(Double.init) ?? g.pct / 100 * Double(r.formal ?? 0)
                }
                by[key] = e
            }
        }
        let formal = Double(max(regions.reduce(0) { $0 + ($1.formal ?? 0) }, 1))
        return by.map { PartyRow(key: $0.key, name: $0.value.name, color: $0.value.color, seats: $0.value.seats,
                                 pct: 100 * $0.value.votes / formal) }
            // Biggest first, with the catch-all "Others" row last.
            .sorted { ($0.key != "OTH:Others" ? 1 : 0, $0.seats, $0.pct) > ($1.key != "OTH:Others" ? 1 : 0, $1.seats, $1.pct) }
    }
    var decided: Int { regions.reduce(0) { $0 + $1.decided } }

    /// The whole chamber by party, for a half circle: the stored make-up, or while counting, the seats decided
    /// so far (nil for the rest).
    var makeup: [(name: String, party: String, color: Color, seats: Int)] {
        if let composition {
            // Rows with the same name (two independents listed separately) count together.
            var merged: [(name: String, party: String, color: Color, seats: Int)] = []
            for c in composition where c.seats > 0 {
                if let i = merged.firstIndex(where: { $0.name == c.displayName }) { merged[i].seats += c.seats }
                else { merged.append((c.displayName, c.party, c.color, c.seats)) }
            }
            return merged.sorted { $0.seats > $1.seats }
        }
        return parties.filter { $0.seats > 0 }.map { ($0.name, $0.key, $0.color, $0.seats) }
    }
    var undecided: Int { max(0, seats - makeup.reduce(0) { $0 + $1.seats }) }

    /// One colour per seat, left to right: Labor, Greens, crossbench, undecided, then the Coalition parties.
    var seatColors: [Color] {
        let order = ["ALP", "GRN", "IND", "JLN", "KAP", "CA", "SFF", "ONP", "UAP", "OTH", "CLP", "NAT", "LNP", "COAL", "LIB"]
        let rank = { (p: String) in order.firstIndex(of: p.hasPrefix("OTH") ? "OTH" : p.hasPrefix("IND") ? "IND" : p) ?? 9 }
        let rows = makeup.sorted { rank($0.party) < rank($1.party) }
        let split = order.firstIndex(of: "CLP")!
        var colors: [Color] = []
        for r in rows where rank(r.party) < split { colors += Array(repeating: r.color, count: r.seats) }
        colors += Array(repeating: Hemicycle.uncalledColor, count: undecided)
        for r in rows where rank(r.party) >= split { colors += Array(repeating: r.color, count: r.seats) }
        return Array(colors.prefix(seats))
    }
    var majority: Int { seats / 2 + 1 }
}

/// Results list: the upper house at a glance. Final results show the seats each party won; a live count shows
/// seats already won on full quotas and how many are still to be decided.
struct UpperHouseSummary: View {
    let council: UpperHouse

    var body: some View {
        let rows = council.parties.filter { $0.seats > 0 || $0.pct >= 1 }
        Section {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(rows) { p in
                    HStack {
                        Circle().fill(p.color).frame(width: 8, height: 8)
                        Text(p.name).lineLimit(1)
                        Spacer()
                        Text(p.seats == 0 ? "–" : "\(p.seats) \(p.seats == 1 ? "seat" : "seats")").monospacedDigit()
                        Text("\(p.pct, specifier: "%.1f")%").monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                    }
                    .font(.subheadline)
                }
                if !council.isFinal {
                    HStack {
                        Circle().fill(Color.gray.opacity(0.5)).frame(width: 8, height: 8)
                        Text(council.hasCalls ? "In doubt" : "Still to be decided by preferences").foregroundStyle(.secondary)
                        Spacer()
                        Text("\(council.elected - council.decided) seats").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.subheadline)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(council.isHalf ? "\(council.house): \(council.elected) of \(council.seats) seats elected"
                                : "\(council.house): \(council.seats) seats")
        } footer: {
            Text(footer)
        }
        if council.isHalf, council.composition != nil {
            UpperHouseMakeupSection(council: council, title: "Whole \(council.house == "Senate" ? "Senate" : "council") after the election")
        }
    }

    private var footer: String {
        var parts: [String] = []
        if council.isFinal {
            parts.append("Seats won at this election, after preferences.")
            if council.isHalf {
                parts.append("Members serve two terms, so only \(council.elected) of the \(council.seats) seats were up for election.")
            }
        } else if council.regions.first?.awaitingQuotas == true {
            parts.append("Initial count. Quotas and seats will appear when formal vote totals are available.")
        } else if let credit = council.callsCredit {
            parts.append("Still counting. Seats are ones each party has won or is likely to win. \(credit) The VEC declares the final result once preferences are distributed.")
        } else {
            parts.append("Seats here are ones a party has already won on its own first preferences (a full quota). The rest are decided when preferences are distributed after counting finishes, usually two to three weeks after polling day.")
        }
        parts.append(council.regions.count > 1 ? "Percentages are first-preference vote share across all \(council.regionWord.lowercased())." : "Percentages are first-preference vote share.")
        if let s = council.source { parts.append("Source: \(s).") }
        return parts.joined(separator: " ")
    }
}

/// The whole chamber: a half circle and each party's seats.
struct UpperHouseMakeupSection: View {
    let council: UpperHouse
    let title: String

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 7) {
                Hemicycle(colors: council.seatColors, majority: council.majority)
                    .frame(maxWidth: 360).frame(maxWidth: .infinity)
                    .padding(.bottom, 4)
                ForEach(council.makeup, id: \.name) { p in
                    HStack {
                        Circle().fill(p.color).frame(width: 8, height: 8)
                        Text(p.name).lineLimit(1)
                        Spacer()
                        Text("\(p.seats)").monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
            .padding(.vertical, 4)
        } header: {
            Text(title)
        } footer: {
            Text("\(council.majority) seats are a majority.")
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
            // Across the full row: the six biggest groups, then everyone else as one grey segment.
            let top = Array(region.groups.filter { $0.party != "OTH" || $0.name != "Others" }.prefix(6))
            let rest = max(0, 100 - top.reduce(0) { $0 + $1.pct })
            GeometryReader { geo in
                let gaps = CGFloat(top.count - (rest > 0 ? 0 : 1)) * 2
                let unit = max(0, geo.size.width - gaps) / 100
                HStack(spacing: 2) {
                    ForEach(top) { g in
                        Rectangle().fill(g.color).frame(width: max(2, CGFloat(g.pct) * unit))
                    }
                    if rest > 0 {
                        Rectangle().fill(Color(.systemGray4)).frame(width: max(2, CGFloat(rest) * unit))
                    }
                }
            }
            .frame(height: 6)
            .clipShape(.capsule)
        }
    }

    private var status: String {
        if region.isFinal {
            let winners = region.groups.filter { region.seatsWon($0) > 0 }
                .map { "\($0.displayName) \(region.seatsWon($0))" }
            return winners.joined(separator: " · ")
        }
        if region.declared { return "Declared · \(region.elected.count) elected" }
        if region.hasCalls {
            let called = region.groups.filter { region.seatsWon($0) > 0 }.map { g in
                let l = region.seatsLikely(g), w = region.seatsWon(g) - l
                return "\(g.displayName) " + (l == 0 ? "\(w)" : w == 0 ? "\(l) likely" : "\(w) + \(l) likely")
            }
            var s = (called + ((region.inDoubt ?? 0) > 0 ? ["\(region.inDoubt!) in doubt"] : [])).joined(separator: " · ")
            if let c = region.counted { s += " · \(Int(c.rounded()))% counted" }
            return s
        }
        if region.awaitingQuotas { return "Initial count · awaiting formal totals" }
        var s = "\(region.decided) of \(region.seats) seats on full quotas"
        if let c = region.counted { s += " · \(Int(c.rounded()))% counted" }
        return s
    }
}

/// One region's count: elected members, then every group with its vote, quotas and seats.
struct UpperHouseRegionView: View {
    let region: UpperHouse.Region
    let house: String
    /// For the seat calls' credit and link.
    var council: UpperHouse? = nil

    var body: some View {
        List {
            if region.hasCalls {
                Section {
                    ForEach(region.groups.filter { region.seatsWon($0) > 0 }) { g in
                        let l = region.seatsLikely(g), w = region.seatsWon(g) - l
                        HStack {
                            Circle().fill(g.color).frame(width: 8, height: 8)
                            Text(g.displayName)
                            Spacer()
                            Text(l == 0 ? "\(w) won" : w == 0 ? "\(l) likely" : "\(w) won, \(l) likely")
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    if let d = region.inDoubt, d > 0 {
                        LabeledContent("In doubt", value: "\(d)")
                    }
                } header: {
                    Text("Seats called so far")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(council?.callsCredit ?? "Seat calls are a projection until the VEC declares the region.")
                        if let s = council?.callsSource, let url = council?.callsUrl.flatMap(URL.init(string:)) {
                            Link("\(s) upper house results", destination: url)
                        }
                    }
                }
            }
            Section {
                LabeledContent("Seats", value: "\(region.seats)")
                if let c = region.counted, !region.isFinal { LabeledContent("Counted", value: "\(Int(c.rounded()))% of enrolled voters") }
                if let f = region.formal, region.isFinal { LabeledContent("Formal votes", value: f.formatted()) }
                LabeledContent("One quota", value: String(format: "%.1f%% of the vote", region.quotaPct))
            } footer: {
                Text(region.awaitingQuotas ? "The initial count does not establish quotas. All seats remain undecided." :
                     region.isFinal || region.declared
                     ? "A group wins a seat for each full quota of votes; the rest go to whoever does best once preferences from smaller groups are counted."
                     : "Not yet declared. A group with a full quota has won a seat; the remaining seats go to the groups that do best once preferences are distributed.")
            }
            if !region.elected.isEmpty {
                Section("Elected") { ForEach(region.elected, id: \.self) { Text($0) } }
            }
            Section {
                AskAIRow(prompt: askPrompt,
                         subtitle: region.isFinal || region.declared
                            ? "Explain how these \(region.seats) seats were decided"
                            : "How the remaining seats could be decided by preferences")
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

    /// The question for Ask AI, with this region's figures.
    private var askPrompt: AskAIPrompt {
        let where_ = house == "Senate" ? "the Senate in \(region.name)" : "the \(house) in \(region.name)"
        var facts = ["Seats elected here: \(region.seats); one quota is \(String(format: "%.1f", region.quotaPct))% of the vote"]
        if let c = region.counted, !region.isFinal { facts.append("Counted so far: about \(Int(c.rounded()))%") }
        if region.awaitingQuotas { facts.append("Initial count only. No quotas established or seats declared.") }
        facts += region.groups.prefix(12).map { g in
            if region.awaitingQuotas { return "\(g.name) · \(g.pct)%" }
            return "\(g.name): \(String(format: "%.1f", g.pct))% (\(String(format: "%.2f", g.quotas)) quotas)" + (g.won.map { ", won \($0)" } ?? "")
        }
        if !region.elected.isEmpty { facts.append("Elected: " + region.elected.joined(separator: ", ")) }
        let q = region.isFinal || region.declared
            ? "Explain how the \(region.seats) seats in \(where_) were decided: who won, and how quotas and preferences worked."
            : "In \(where_), which groups have already won seats, and how could preferences decide the remaining ones?"
        return AskAIPrompt(question: q, context: facts)
    }

    private func detail(_ g: UpperHouse.Group) -> String {
        if region.awaitingQuotas { return (g.votes.map { "\($0.formatted()) votes · " } ?? "") + "Awaiting quota" }
        var s = (g.votes.map { "\($0.formatted()) votes · " } ?? "") + String(format: "%.2f quotas", g.quotas)
        let won = region.seatsWon(g)
        if won > 0 { s += " · \(won) seat" + (won == 1 ? "" : "s") + " won" }
        return s
    }
}

/// One upper house election on its own page (opened from History): the summary, the whole chamber after it,
/// and each region's count.
struct UpperHouseElectionView: View {
    let council: UpperHouse
    let year: Int

    var body: some View {
        List {
            UpperHouseSummary(council: council)
            if !council.isHalf, council.isFinal {
                UpperHouseMakeupSection(council: council, title: "Whole \(council.house == "Senate" ? "Senate" : "council")")
            }
            Section(council.regions.count > 1 ? council.regionWord : "Votes by group") {
                ForEach(council.regions) { r in
                    NavigationLink { UpperHouseRegionView(region: r, house: council.house, council: council) } label: {
                        UpperHouseRegionRow(region: r)
                    }
                }
            }
        }
        .navigationTitle("\(String(year)) \(council.house)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension UpperHouse {
    /// The app's party for a party code, for charts: minor parties count as Other, joint tickets as Coalition.
    static func chartParty(_ code: String) -> Party {
        code == "COAL" ? .coalition : (Party(rawValue: code) ?? .OTH)
    }
    /// Seats each party held in the whole chamber after this election (seats decided so far while counting).
    var chamberSeats: [Party: Int] {
        var out: [Party: Int] = [:]
        if let composition {
            for c in composition { out[Self.chartParty(c.party), default: 0] += c.seats }
        } else {
            for r in regions { for g in r.groups { out[Self.chartParty(g.party), default: 0] += r.seatsWon(g) } }
        }
        return out
    }
    /// First-preference share per party across all regions.
    var voteShare: [Party: Double] {
        var votes: [Party: Double] = [:]
        var formal = 0.0
        for r in regions {
            let f = Double(r.formal ?? 0)
            formal += f
            for g in r.groups { votes[Self.chartParty(g.party), default: 0] += g.votes.map(Double.init) ?? g.pct / 100 * f }
        }
        guard formal > 0 else { return [:] }
        return votes.mapValues { 100 * $0 / formal }
    }
}
