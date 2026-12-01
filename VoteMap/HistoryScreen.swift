import SwiftUI
import Charts

struct HistoryScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var groupCoalition = true

    private struct Point: Identifiable {
        let year: Int, party: Party, value: Double
        var id: String { "\(year)\(party.rawValue)" }
    }

    private enum ChartKind: String, CaseIterable, Identifiable {
        case seats = "Seats won", votes = "Vote share"
        var id: String { rawValue }
    }
    @State private var chart: ChartKind = .seats
    @State private var expanded: Set<String> = []
    @State private var selectedYear: String?
    /// Lower house (0) or upper house (1), where the parliament has upper house results.
    @State private var house = 0

    /// Marker line plus a card listing every party's figure for the selected election.
    @ChartContentBuilder
    private func readout(_ pts: [Point], isPercent: Bool) -> some ChartContent {
        if let y = selectedYear {
            let rows = pts.filter { String($0.year) == y && $0.value > 0 }.sorted { $0.value > $1.value }
            RuleMark(x: .value("Year", y))
                .foregroundStyle(isPercent ? Color.secondary : Color.clear)
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .annotation(position: .topTrailing, spacing: 6,
                            overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                    ChartReadout {
                        Text("\(y) election").fontWeight(.semibold)
                        ForEach(rows) { r in
                            ReadoutRow(color: r.party.color, label: r.party.shortName,
                                       value: isPercent ? String(format: "%.1f%%", r.value) : "\(Int(r.value))")
                        }
                    }
                }
        }
    }

    var body: some View {
        let elections = store.elections(for: app.jurisdiction).compactMap { store.election($0.id) }
        // Upper house results by election, oldest first.
        let councils = elections.compactMap { e in store.councils[e.id].flatMap { $0.regions.isEmpty ? nil : (e, $0) } }
        let upper = house == 1 && !councils.isEmpty
        let parties = upper ? upperPartyOrder(councils.map(\.1)) : partyOrder(elections)

        StackRoot(embedded: embedded) {
            List {
                if let first = councils.first?.1 {
                    Section {
                        Picker("House", selection: $house) {
                            Text(VotingGuide.for(app.jurisdiction).lower.name).tag(0)
                            Text(first.house).tag(1)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    Picker("Chart", selection: $chart) {
                        ForEach(ChartKind.allCases) { Text(upper && $0 == .seats ? "Seats held" : $0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    VStack(alignment: .leading, spacing: 10) {
                    Group {
                        if chart == .seats {
                            let pts = upper ? upperPoints(councils, parties) { Double($0.chamberSeats[$1] ?? 0) }
                                            : points(elections, parties) { $0.seats }
                            Chart {
                                ForEach(pts) { pt in
                                    BarMark(x: .value("Year", String(pt.year)), y: .value("Seats", pt.value))
                                        .foregroundStyle(by: .value("Party", pt.party.name))
                                        .opacity(selectedYear == nil || selectedYear == String(pt.year) ? 1 : 0.4)
                                }
                                readout(pts, isPercent: false)
                            }
                        } else {
                            let pts = upper ? upperPoints(councils, parties) { $0.voteShare[$1] ?? 0 }
                                            : points(elections, parties) { $0.pct }
                            Chart {
                                ForEach(pts) { pt in
                                    LineMark(x: .value("Year", String(pt.year)), y: .value("Vote %", pt.value))
                                        .foregroundStyle(by: .value("Party", pt.party.name))
                                        .symbol(by: .value("Party", pt.party.name))
                                }
                                readout(pts, isPercent: true)
                            }
                            .chartYAxisLabel("First-preference %")
                        }
                    }
                    .pressAndHoldSelection($selectedYear)
                    .chartForegroundStyleScale(domain: parties.map(\.name), range: parties.map(\.color))
                    .chartLegend(.hidden)
                    .frame(height: 240)
                    .padding(.top, 4)

                    PartyLegend(parties: parties)
                    if upper && chart == .seats {
                        Text("Seats held in the whole \(first(councils).house == "Senate" ? "Senate" : "council") after each election, including members elected at the election before where only half the seats were up.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    PressHint()
                    }
                }

                LeadersSection(jurisdiction: app.jurisdiction, leaders: store.leaders(of: app.jurisdiction))

                if upper {
                    Section {
                        ForEach(councils.reversed(), id: \.0.id) { e, c in
                            NavigationLink { UpperHouseElectionView(council: c, year: e.year) } label: {
                                UpperElectionRow(year: e.year, council: c)
                            }
                        }
                    } header: {
                        Text("\(councils[0].1.house) results")
                    } footer: {
                        Text("Tap an election for its results by \(councils[0].1.house == "Senate" ? "state" : "region").")
                    }
                    .id("upper-" + app.jurisdiction.rawValue)
                } else {
                Section {
                    ForEach(Array(zip(elections.dropFirst(), elections)).reversed(), id: \.0.id) { now, before in
                        let changes = changedSeats(now: now, before: before)
                        DisclosureGroup(isExpanded: binding(now.id)) {
                            if changes.isEmpty {
                                Text("No seats changed party.").font(.subheadline).foregroundStyle(.secondary)
                            }
                            ForEach(changes, id: \.0.id) { seat, from in
                                NavigationLink {
                                    SeatDetailView(seat: seat, election: now)
                                } label: {
                                    HStack {
                                        Text(seat.name).font(.subheadline)
                                        Spacer()
                                        Circle().fill(from.color).frame(width: 10, height: 10)
                                        Image(systemName: "arrow.right").font(.caption2).foregroundStyle(.secondary)
                                        Circle().fill(seat.winner?.party.color ?? .gray).frame(width: 10, height: 10)
                                        Text(seat.winner?.party.name ?? "").font(.caption).foregroundStyle(.secondary)
                                            .frame(width: 80, alignment: .leading)
                                    }
                                }
                            }
                        } label: {
                            ElectionChangeRow(year: now.year, provisional: now.isProvisional,
                                              count: changes.count, net: netChange(changes))
                        }
                    }
                } header: {
                    Text("Seats that changed hands")
                } footer: {
                    Text("Tap an election to see which seats changed.")
                }
                .id(app.jurisdiction)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { JurisdictionMenu() }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Toggle("Combine Liberal & Nationals as Coalition", isOn: $groupCoalition)
                    } label: {
                        Label("Options", systemImage: "slider.horizontal.3")
                    }
                }
            }
        }
    }

    private func first(_ councils: [(Election, UpperHouse)]) -> UpperHouse { councils[0].1 }

    /// Parties that matter in the upper house over these elections (at least 3% summed share, or any seats).
    private func upperPartyOrder(_ councils: [UpperHouse]) -> [Party] {
        var share: [Party: Double] = [:], seats: [Party: Int] = [:]
        for c in councils {
            for (p, v) in c.voteShare { share[mapParty(p), default: 0] += v }
            for (p, n) in c.chamberSeats { seats[mapParty(p), default: 0] += n }
        }
        return Set(share.keys).union(seats.keys)
            .filter { (share[$0] ?? 0) >= 3 || (seats[$0] ?? 0) > 0 }
            .sorted { (share[$0] ?? 0) > (share[$1] ?? 0) }
    }

    private func upperPoints(_ councils: [(Election, UpperHouse)], _ parties: [Party],
                             _ metric: (UpperHouse, Party) -> Double) -> [Point] {
        councils.flatMap { e, c in
            var agg: [Party: Double] = [:]
            for p in Set(c.voteShare.keys).union(c.chamberSeats.keys) { agg[mapParty(p), default: 0] += metric(c, p) }
            return parties.map { Point(year: e.year, party: $0, value: agg[$0] ?? 0) }
        }
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    /// Net seats gained/lost per party from the seats that changed hands, biggest movers first.
    private func netChange(_ changes: [(Seat, Party)]) -> [(Party, Int)] {
        var net: [Party: Int] = [:]
        for (seat, from) in changes {
            net[mapParty(from), default: 0] -= 1
            if let w = seat.winner?.party { net[mapParty(w), default: 0] += 1 }
        }
        return net.filter { $0.value != 0 }.sorted { abs($0.value) > abs($1.value) }.map { ($0.key, $0.value) }
    }

    private func mapParty(_ p: Party) -> Party {
        groupCoalition && Party.coalitionMembers.contains(p) ? .coalition : p
    }

    private func partyOrder(_ elections: [Election]) -> [Party] {
        var totals: [Party: Double] = [:]
        for e in elections { for t in e.summary { totals[mapParty(t.party), default: 0] += t.pct } }
        return totals.filter { $0.value >= 3 }.sorted { $0.value > $1.value }.map(\.key)
    }

    private func points(_ elections: [Election], _ parties: [Party], _ metric: (PartyTotal) -> Double) -> [Point] {
        elections.flatMap { e in
            var agg: [Party: Double] = [:]
            for t in e.summary { agg[mapParty(t.party), default: 0] += metric(t) }
            return parties.map { Point(year: e.year, party: $0, value: agg[$0] ?? 0) }
        }
    }

    private func points(_ elections: [Election], _ parties: [Party], _ metric: (PartyTotal) -> Int) -> [Point] {
        points(elections, parties) { Double(metric($0)) }
    }

    private func changedSeats(now: Election, before: Election) -> [(Seat, Party)] {
        let prev = Dictionary(before.seats.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        return now.seats.compactMap { s in
            guard let w = s.winner?.party, let old = prev[s.key]?.winner?.party, mapParty(old) != mapParty(w) else { return nil }
            return (s, old)
        }
    }
}

/// An upper house election in History: the year, how many seats were up, and the biggest winners.
private struct UpperElectionRow: View {
    let year: Int
    let council: UpperHouse

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(String(year)).font(.subheadline.weight(.semibold).monospacedDigit())
                if !council.isFinal {
                    Text("COUNTING").font(.caption2.weight(.heavy))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.orange, in: .capsule).foregroundStyle(.white)
                }
                Spacer()
                Text(council.isHalf ? "\(council.elected) of \(council.seats) seats up" : "All \(council.seats) seats up")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                ForEach(council.parties.filter { $0.seats > 0 }.prefix(4)) { p in
                    HStack(spacing: 3) {
                        Circle().fill(p.color).frame(width: 7, height: 7)
                        Text("\(ParliamentTile.short(p.key, p.name)) \(p.seats)")
                    }
                }
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .accessibilityElement(children: .combine)
    }
}

/// "2025 · 20 seats" with the net gains/losses underneath.
private struct ElectionChangeRow: View {
    let year: Int
    let provisional: Bool
    let count: Int
    let net: [(Party, Int)]

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(String(year)).font(.subheadline.weight(.semibold).monospacedDigit())
                if provisional {
                    Text("COUNTING").font(.caption2.weight(.heavy))
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.orange, in: .capsule).foregroundStyle(.white)
                }
                Spacer()
                Text("\(count) \(count == 1 ? "seat" : "seats") changed")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !net.isEmpty {
                HStack(spacing: 10) {
                    ForEach(net.prefix(3), id: \.0) { party, n in
                        HStack(spacing: 3) {
                            Circle().fill(party.color).frame(width: 7, height: 7)
                            Text("\(party.shortName) \(n > 0 ? "+" : "−")\(abs(n))")
                                .foregroundStyle(n > 0 ? .green : .red)
                        }
                    }
                }
                .font(.caption2.weight(.medium).monospacedDigit())
                .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Chart legend that wraps onto as many lines as needed (the built-in one clips long names).
struct PartyLegend: View {
    let parties: [Party]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 6, alignment: .leading)],
                  alignment: .leading, spacing: 6) {
            ForEach(parties) { p in
                HStack(spacing: 5) {
                    Circle().fill(p.color).frame(width: 8, height: 8)
                    Text(p.name).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
        }
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }
}
