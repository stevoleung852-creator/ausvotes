import SwiftUI
import Charts

struct HistoryScreen: View {
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var groupCoalition = true

    private struct Point: Identifiable {
        let year: Int, party: Party, value: Double
        var id: String { "\(year)\(party.rawValue)" }
    }

    var body: some View {
        let elections = store.elections(for: app.jurisdiction).compactMap { store.election($0.id) }
        let parties = partyOrder(elections)

        NavigationStack {
            List {
                Section {
                    Toggle("Combine Liberal & Nationals as Coalition", isOn: $groupCoalition)
                }

                Section("Seats won") {
                    Chart(points(elections, parties) { $0.seats }) { pt in
                        BarMark(x: .value("Year", String(pt.year)), y: .value("Seats", pt.value))
                            .foregroundStyle(by: .value("Party", pt.party.name))
                    }
                    .chartForegroundStyleScale(domain: parties.map(\.name), range: parties.map(\.color))
                    .frame(height: 240)
                    .padding(.vertical, 6)
                }

                Section("First-preference vote share") {
                    Chart(points(elections, parties) { $0.pct }) { pt in
                        LineMark(x: .value("Year", String(pt.year)), y: .value("Vote %", pt.value))
                            .foregroundStyle(by: .value("Party", pt.party.name))
                            .symbol(by: .value("Party", pt.party.name))
                    }
                    .chartForegroundStyleScale(domain: parties.map(\.name), range: parties.map(\.color))
                    .chartYAxisLabel("%")
                    .frame(height: 240)
                    .padding(.vertical, 6)
                }

                ForEach(Array(zip(elections.dropFirst(), elections)), id: \.0.id) { now, before in
                    let changes = changedSeats(now: now, before: before)
                    Section(now.isProvisional ? "\(String(now.year)) so far: \(changes.count) \(changes.count == 1 ? "seat" : "seats") changing hands (counting)" : "\(String(now.year)): \(changes.count) \(changes.count == 1 ? "seat" : "seats") changed hands") {
                        if changes.isEmpty {
                            Text("No seats changed party.").foregroundStyle(.secondary)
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
                    }
                }
                .id(app.jurisdiction)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { JurisdictionMenu() } }
        }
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
