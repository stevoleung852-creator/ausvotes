import SwiftUI
import Charts

struct SeatDetailView: View {
    @Environment(DataStore.self) private var store
    let seat: Seat
    let election: Election
    /// Off in the map's side panel, which shows the name in its own header.
    var setsNavigationTitle = true
    /// Off where the full map is already on screen (the Map tab).
    var showsMiniMap = true

    /// The question for Ask AI, with this seat's figures.
    private var askPrompt: AskAIPrompt {
        let place = "\(seat.name), \(election.jurisdiction.label)"
        let undecided = seat.isInDoubt || seat.isTooClose || seat.tcpIsWrongPair || seat.winner == nil
        var facts = ["Election: \(election.title) (\(election.date))\(election.isProvisional ? ", still being counted" : "")"]
        if let c = seat.counted { facts.append("Counted so far: about \(Int(c.rounded()))% of enrolled voters") }
        facts += seat.candidates.prefix(8).map { "First preferences: \($0.name) (\($0.partyName)) \(String(format: "%.1f", $0.pct))%" }
        if !seat.tcp.isEmpty {
            facts.append((seat.tcp.count >= 3 ? "Three-candidate count: " : "Two-candidate count: ")
                         + seat.tcp.map { "\($0.name) (\($0.partyName)) \(String(format: "%.1f", $0.pct))%" }.joined(separator: " v "))
        }
        if seat.tcpIsWrongPair { facts.append("The two-candidate count isn't between the top two on first preferences, so it may not show the real contest") }
        if seat.isInDoubt { facts.append("Status in the app: in doubt") } else if seat.isTooClose { facts.append("Status in the app: too close to call") }
        if let w = seat.winner, !undecided {
            let status = seat.abcProjection == true ? "ABC projection, awaiting VEC preferences" : (seat.isLeadOnly ? "Provisional leader" : "Winner")
            facts.append("\(status): \(w.name) (\(w.partyName))")
        }
        if let m = seat.margin, !seat.tcpIsWrongPair { facts.append("Margin: \(String(format: "%.1f", m)) points") }
        let q = undecided
            ? "Why is the seat of \(place) still undecided, and how could preferences decide who wins?"
            : seat.isLeadOnly ? "Explain the provisional result in \(place) and what the swing tells us. Make clear that the seat is awaiting declaration."
            : "Explain the result in the seat of \(place) at the \(String(election.year)) election: who won, why, and what the swing tells us."
        return AskAIPrompt(question: q, context: facts, source: "electoral commission's results")
    }

    var body: some View {
        let history = store.history(of: seat.key, in: election.jurisdiction)
        List {
            Section {
                // The winner of a federal seat who's a current MP: tap for their profile.
                if let member = currentMember {
                    NavigationLink { MemberProfileView(person: member) } label: { header(history) }
                } else {
                    header(history)
                }
            }

            if showsMiniMap, let shape = store.shapes(election.boundarySet).first(where: { $0.name == seat.mapName }) {
                Section {
                    SeatMiniMap(shape: shape, color: seat.isTooClose ? MapScreen.tooCloseColor
                                                 : seat.winner?.party.color ?? .gray)
                        .id("\(election.id)-\(seat.name)")
                        .listRowInsets(EdgeInsets())
                }
            }

            if let members = seat.members, !members.isEmpty, seat.isLeadOnly {
                ProjectedMembersSection(seat: seat, members: members)
            } else if let members = seat.members, !members.isEmpty {
                Section("\(members.count) members elected") {
                    MemberSplitBar(members: members)
                    ForEach(Array(members.enumerated()), id: \.offset) { i, m in
                        HStack {
                            Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                .frame(width: 18, alignment: .leading)
                            Circle().fill(m.party.color).frame(width: 10, height: 10)
                            Text(m.name).font(.subheadline)
                            Spacer()
                            Text(m.partyName).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    Text("Elected by proportional representation (Hare-Clark), listed in order of election.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if seat.tcp.count >= 3 {
                Section {
                    ForEach(seat.tcp) { c in
                        VoteRow(title: c.name, subtitle: c.partyName, party: c.party, pct: c.pct, votes: c.votes, swing: nil)
                    }
                } header: {
                    Text("Three-candidate count")
                } footer: {
                    Text("The \(seat.commission)'s early count between the likely final three. It doesn't decide the result: whoever is knocked out third has their preferences passed on to the other two.")
                }
            } else if seat.tcp.count == 2 {
                if seat.isTCPPending {
                    Section("Two-candidate preferred") {
                        Text("The \(seat.commission) is redoing this count between \(seat.tcp[0].name) (\(seat.tcp[0].party.name)) and \(seat.tcp[1].name) (\(seat.tcp[1].party.name)). Totals will appear as it rechecks the votes.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                Section {
                    TwoCandidateBar(a: seat.tcp[0], b: seat.tcp[1])
                } header: {
                    Text(seat.preferencesDistributed == true ? "After preference distribution" :
                         seat.isInDoubt || seat.tcpIsWrongPair ? "Two-candidate count (not the leading pair)" : "Two-candidate preferred")
                } footer: {
                    if seat.tcpIsWrongPair, seat.candidates.count >= 2 {
                        let a = seat.candidates[0], b = seat.candidates[1]
                        Text("The \(seat.commission) picked this pair before polling day. On first preferences the top two are \(a.name) (\(a.party.name)) and \(b.name) (\(b.party.name)), so the real contest is between them and the lead may be much smaller than this count shows.")
                    }
                }
                }
            }

            // Multi-member electorates have several candidates per party: add up each party's votes.
            let totals = partyTotals
            if totals.count < seat.candidates.count {
                Section("Votes by party") {
                    ForEach(totals, id: \.name) { t in
                        VoteRow(title: t.name, subtitle: "\(t.candidates) candidate\(t.candidates == 1 ? "" : "s")",
                                party: t.party, pct: t.pct, votes: t.votes, swing: nil)
                    }
                }
            }

            Section {
                AskAIRow(prompt: askPrompt,
                         subtitle: seat.isInDoubt || seat.isTooClose || seat.tcpIsWrongPair
                            ? "Why it's still undecided and how preferences could settle it"
                            : "Explain this result, the swing and what decided it")
            }

            Section {
                VotingGuideButton(jurisdiction: election.jurisdiction)
            } footer: {
                Text("This is a \(VotingGuide.for(election.jurisdiction).lower.name) seat\(VotingGuide.for(election.jurisdiction).upper == nil ? "" : ", the lower house, where government is formed").")
            }
            Section("First preferences") {
                ForEach(seat.candidates) { c in
                    VoteRow(title: c.name, subtitle: c.partyName, party: c.party, pct: c.pct,
                            votes: c.votes, swing: c.swing, elected: c.elected == true)
                }
                LabeledContent("Formal votes", value: seat.formal.formatted())
                    .font(.footnote)
            }

            if history.count > 1 {
                Section("History of \(seat.name)") {
                    ForEach(history, id: \.0.id) { info, s in
                        HStack {
                            Text(String(info.year)).font(.subheadline.monospacedDigit()).frame(width: 44, alignment: .leading)
                            Circle().fill(s.winner?.party.color ?? .gray).frame(width: 10, height: 10)
                            VStack(alignment: .leading) {
                                Text(s.winner?.name ?? "—").font(.subheadline)
                                Text(s.winner?.partyName ?? "").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if let m = s.margin {
                                Text(String(format: "%.1f%%", 50 + m)).font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    SeatTrendChart(history: history)
                        .frame(height: 250)
                        .padding(.vertical, 6)
                }
            }
        }
        .navigationTitle(setsNavigationTitle ? seat.name : "")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func header(_ history: [(ElectionInfo, Seat)]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(seat.region) · \(election.title)").font(.caption).foregroundStyle(.secondary)
            SeatStatusExplainer(seat: seat)
            if let w = seat.winner {
                // Photos are of federal members, so only look them up for federal elections.
                let photo = election.jurisdiction == .federal ? store.photos.photo(for: w.name) : nil
                HStack(spacing: 12) {
                    if photo != nil { MemberAvatar(name: w.name, party: w.party, size: 56) }
                    Text(w.name).font(.title3.bold())
                    Spacer()
                    PartyChip(party: w.party, label: w.partyName)
                }
                if let photo {
                    Text(photo.creditLine).font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
                }
                HStack(spacing: 12) {
                    if let status = status(history) { Text(status).font(.subheadline.weight(.semibold)) }
                    if let m = seat.margin, !seat.tcpIsWrongPair {
                        Text(seat.isLeadOnly ? "Ahead by \(m, specifier: "%.1f") pts"
                                             : "Margin \(m, specifier: "%.1f") pts (\(marginLabel(m)))")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    /// The winner as a current federal member in the voting records, if they are one.
    private var currentMember: PolicyPerson? {
        guard election.jurisdiction == .federal, let w = seat.winner,
              let latest = store.elections.filter({ $0.jurisdiction == .federal }).map(\.year).max(),
              election.year == latest else { return nil }
        let key = MemberPhotos.key(w.name)
        return store.policyData?.people.first { $0.house != "senate" && MemberPhotos.key($0.name) == key }
    }

    /// First-preference votes added up per party (by party name, so independents count together), largest first.
    private struct PartyTotal {
        let name: String
        let party: Party
        let votes: Int
        let pct: Double
        let candidates: Int
    }

    private var partyTotals: [PartyTotal] {
        let groups: [String: [Candidate]] = Dictionary(grouping: seat.candidates, by: { $0.partyName })
        var result: [PartyTotal] = []
        for (name, list) in groups {
            let votes: Int = list.reduce(0) { $0 + $1.votes }
            let pct: Double = list.reduce(0) { $0 + $1.pct }
            result.append(PartyTotal(name: name, party: list[0].party, votes: votes, pct: pct, candidates: list.count))
        }
        return result.sorted { $0.votes > $1.votes }
    }

    /// "Retained" / "Gained from Liberal" compared with the previous election for this seat.
    private func status(_ history: [(ElectionInfo, Seat)]) -> String? {
        if seat.members != nil {
            return "Largest party\(seat.isLeadOnly ? " so far" : ""): \(seat.winner?.party.name ?? "—")"
        }
        if seat.isLeadOnly {
            if seat.abcProjection == true { return "ABC projection · awaiting VEC preferences" }
            let counted = seat.counted.map { ", \(Int($0.rounded()))% counted" } ?? ""
            return "Leading\(counted)"
        }
        guard let idx = history.firstIndex(where: { $0.0.id == election.id }), idx > 0,
              let now = seat.winner?.party, let before = history[idx - 1].1.winner?.party else { return nil }
        return now == before ? "\(now.name) retain" : "\(now.name) gain from \(before.name)"
    }

    private func marginLabel(_ m: Double) -> String {
        switch m {
        case ..<6: "marginal"
        case ..<10: "fairly safe"
        default: "safe"
        }
    }
}

/// A multi-member electorate (ACT) still being counted: each party's seats projected from its first-preference
/// quotas, until preferences are distributed and the members are elected.
struct ProjectedMembersSection: View {
    let seat: Seat
    let members: [Winner]

    private struct Line: Identifiable {
        let partyName: String
        let party: Party
        let seats: Int
        let quotas: Double
        var id: String { partyName }
    }

    private var lines: [Line] {
        let quota = 100 / Double(members.count + 1)
        let shares = Dictionary(grouping: seat.candidates, by: \.partyName).mapValues { $0.reduce(0) { $0 + $1.pct } }
        return Dictionary(grouping: members, by: \.partyName).map { name, list in
            Line(partyName: name, party: list[0].party, seats: list.count, quotas: (shares[name] ?? 0) / quota)
        }
        .sorted { ($0.seats, $0.quotas) > ($1.seats, $1.quotas) }
    }

    var body: some View {
        Section {
            MemberSplitBar(members: members)
            ForEach(lines) { l in
                HStack {
                    Circle().fill(l.party.color).frame(width: 10, height: 10)
                    Text(l.partyName).font(.subheadline)
                    Spacer()
                    Text("\(l.seats) seat\(l.seats == 1 ? "" : "s")").font(.subheadline.monospacedDigit())
                    Text(String(format: "%.2f quotas", l.quotas))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .frame(width: 76, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
            if elected.isEmpty {
                Text("Leading: " + members.map(\.name).joined(separator: ", "))
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Elected: " + elected.joined(separator: ", "))
                    .font(.caption)
                let rest = members.map(\.name).filter { !elected.contains($0) }
                if !rest.isEmpty {
                    Text("Leading for the rest: " + rest.joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(elected.isEmpty ? "\(members.count) seats, projected" : "\(elected.count) of \(members.count) seats elected")
        } footer: {
            Text(footer)
        }
    }

    /// Members the distribution of preferences has elected so far, in the order they were elected.
    private var elected: [String] {
        let done = Set(seat.candidates.filter { $0.elected == true }.map(\.name))
        return members.map(\.name).filter(done.contains)
    }

    private var footer: String {
        let n = members.count
        if !elected.isEmpty {
            return "\(seat.commission) is distributing preferences: \(elected.count) of the \(n) members are elected so far."
                + " The rest are projected from where the count has got to: each party's votes now, one seat per full"
                + " quota and the rest to the largest remainders, filled by its highest-polling candidates still in the count."
        }
        let quota = String(format: "%.1f%%", 100 / Double(n + 1))
        let full = min(seat.quotaSeats ?? 0, n)
        let onQuotas = full == 0 ? "No seats are won on full quotas yet"
            : full == n ? "All \(n) seats are won on full quotas"
            : "\(full) of the \(n) seats \(full == 1 ? "is" : "are") won on full quotas"
        return "\(onQuotas) (a quota is \(quota) of first preferences)."
            + (full < n ? " The rest go to the largest remainders here; preferences can change them." : "")
            + " Each party's seats go to its highest-polling candidates for now. \(seat.commission) distributes preferences about a week after polling day, which decides who is elected."
    }
}

/// One block per elected member, grouped by party, for multi-member electorates.
struct MemberSplitBar: View {
    let members: [Winner]
    var body: some View {
        let grouped = Dictionary(grouping: members, by: \.party)
            .sorted { $0.value.count > $1.value.count }
        HStack(spacing: 3) {
            ForEach(grouped, id: \.key) { party, list in
                ForEach(0..<list.count, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 3).fill(party.color).frame(height: 16)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(grouped.map { "\($0.value.count) \($0.key.name)" }.joined(separator: ", "))
        .padding(.vertical, 4)
    }
}

struct PartyChip: View {
    let party: Party
    let label: String
    var body: some View {
        Text(label)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(party.color, in: .capsule)
            .foregroundStyle(.white)
    }
}

struct VoteRow: View {
    let title: String
    let subtitle: String
    let party: Party
    let pct: Double
    let votes: Int
    let swing: Double?
    var elected = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(title).font(.subheadline.weight(elected ? .bold : .regular))
                        if elected { Image(systemName: "checkmark.seal.fill").foregroundStyle(party.color).font(.caption) }
                    }
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(pct, specifier: "%.1f")%").font(.subheadline.monospacedDigit().weight(.semibold))
                    HStack(spacing: 6) {
                        Text("\(votes.formatted()) votes")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let swing {
                            Text("\(swing >= 0 ? "+" : "")\(swing, specifier: "%.1f")")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(swing >= 0 ? .green : .red)
                        }
                    }
                }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.gray.opacity(0.15))
                    Capsule().fill(party.color).frame(width: geo.size.width * min(pct / 100, 1))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

struct TwoCandidateBar: View {
    let a: Candidate
    let b: Candidate
    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text(a.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(b.name).font(.subheadline)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    a.party.color.frame(width: geo.size.width * a.pct / 100)
                    b.party.color
                }
                .clipShape(.capsule)
                .overlay { Rectangle().fill(.primary).frame(width: 1.5, height: 18) }
            }
            .frame(height: 14)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(a.pct, specifier: "%.1f")% · \(a.partyName)")
                    Text("\(a.votes.formatted()) votes")
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(b.partyName) · \(b.pct, specifier: "%.1f")%")
                    Text("\(b.votes.formatted()) votes")
                }
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

/// First-preference share of the main parties in one seat over time.
struct SeatTrendChart: View {
    let history: [(ElectionInfo, Seat)]

    private struct Point: Identifiable {
        let year: Int, party: Party, pct: Double
        var id: String { "\(year)\(party.rawValue)" }
    }

    var body: some View {
        let parties = topParties
        let points = history.flatMap { info, seat in
            parties.map { p in Point(year: info.year, party: p, pct: seat.share(of: p)) }
        }
        VStack(alignment: .leading, spacing: 8) {
        Chart(points) { pt in
            LineMark(x: .value("Year", String(pt.year)), y: .value("First preference %", pt.pct))
                .foregroundStyle(by: .value("Party", pt.party.name))
                .symbol(by: .value("Party", pt.party.name))
        }
        .chartForegroundStyleScale(domain: parties.map(\.name), range: parties.map(\.color))
        .chartYAxisLabel("First preference %")
        .chartLegend(.hidden)
        PartyLegend(parties: parties)
        }
    }

    /// The four parties with the most votes over the years, plus any that reached 15% at one election (a new party
    /// surging, like One Nation in 2026, has a small total but belongs on the chart). At most six.
    private var topParties: [Party] {
        var totals: [Party: Double] = [:], best: [Party: Double] = [:]
        for (_, s) in history {
            for c in s.candidates {
                totals[c.party, default: 0] += c.pct
                best[c.party] = max(best[c.party] ?? 0, s.share(of: c.party))
            }
        }
        let ranked = totals.filter { $0.key != .OTH }.sorted { $0.value > $1.value }.map(\.key)
        let top = Array(ranked.prefix(4))
        let surging = ranked.dropFirst(4).filter { (best[$0] ?? 0) >= 15 }
        return Array((top + surging).prefix(6))
    }
}
