import SwiftUI

struct Chamber: Decodable {
    struct Member: Decodable, Identifiable {
        let name, electorate, partyName: String
        let party: Party
        var id: String { name + "|" + electorate }
        var label: String { party == .OTH ? partyName : party.name }
        var role: String? {
            ["Speaker", "President", "Deputy President", "Chair of Committees"].contains(partyName) ? partyName : nil
        }
    }
    struct Change: Decodable {
        let seen: String
        let added, departed: [Member]
    }
    let members: [Member]
    let checked, source: String
    let changes: [Change]?

    struct Group: Identifiable {
        let id: String
        let party: Party
        let people: [Member]
    }
    var groups: [Group] {
        Dictionary(grouping: members, by: \.label).compactMap { name, list in
            guard let first = list.first else { return nil }
            return Group(id: name, party: first.party, people: list)
        }.sorted { $0.people.count == $1.people.count ? $0.id < $1.id : $0.people.count > $1.people.count }
    }
    var colors: [Color] {
        let order: [Party] = [.ALP, .GRN, .IND, .JLN, .KAP, .CA, .SFF, .ONP, .UAP, .OTH, .CLP, .NAT, .LNP, .LIB, .coalition]
        let counts = Dictionary(grouping: members, by: \.party)
        return order.flatMap { Array(repeating: $0.color, count: counts[$0]?.count ?? 0) }
    }
    func bloc(_ party: Party) -> Int {
        let set = Party.coalitionMembers.contains(party) ? Party.coalitionMembers : [party]
        return members.count { set.contains($0.party) }
    }
}

struct CurrentParliamentScreen: View {
    let embedded: Bool
    @State var jurisdiction: Jurisdiction = .federal
    @State private var upper = false
    @State private var search = ""
    @Environment(DataStore.self) private var store

    private var key: String { jurisdiction.rawValue }
    private var hasUpper: Bool { store.chambers[key + "U"] != nil }
    private var chamber: Chamber? { store.chambers[key + (upper && hasUpper ? "U" : "")] }
    private var seats: ParliamentSeats? { ParliamentSeats.load(jurisdiction, store: store) }

    var body: some View {
        StackRoot(embedded: embedded) {
            List {
                Section {
                    Picker("Parliament", selection: $jurisdiction) {
                        ForEach(Jurisdiction.allCases) { Text($0.label).tag($0) }
                    }
                    if hasUpper {
                        Picker("Chamber", selection: $upper) {
                            Text("Lower house").tag(false)
                            Text(jurisdiction == .federal ? "Senate" : "Upper house").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                }
                if jurisdiction == .nsw && search.isEmpty {
                    NavigationLink("NSW election 2027") { NSWGuide() }
                }
                if let chamber, let seats {
                    let capacity = upper && hasUpper ? (seats.upper?.seats ?? chamber.members.count) : seats.total
                    if search.isEmpty {
                        overview(chamber, seats, capacity)
                        changes(chamber, seats)
                    }
                    Section {
                        ForEach(chamber.groups) { group in
                            let matches = group.people.filter { member in
                                search.isEmpty || "\(member.name) \(member.electorate) \(member.label)".localizedStandardContains(search)
                            }
                            if !matches.isEmpty {
                                if search.isEmpty {
                                    DisclosureGroup {
                                        members(matches)
                                    } label: {
                                        HStack {
                                            Circle().fill(group.party.color).frame(width: 10, height: 10)
                                            Text(group.id).font(.body.weight(.medium))
                                            Spacer()
                                            Text("\(group.people.count)").monospacedDigit()
                                        }
                                    }
                                } else {
                                    members(matches)
                                }
                            }
                        }
                        if let url = URL(string: chamber.source), ["theyvoteforyou.org.au", "en.wikipedia.org"].contains(url.host ?? "") {
                            Link(jurisdiction == .federal ? "They Vote For You" : "Membership list · Wikipedia contributors", destination: url)
                                .font(.footnote)
                        }
                    } header: {
                        Text("Members by party")
                    } footer: {
                        Text("List checked \(chamber.checked). Membership can change between elections. " +
                             (jurisdiction == .federal ? "Includes presiding officers." : "Adapted from Wikipedia membership tables under CC BY-SA 4.0."))
                    }
                    if search.isEmpty {
                        NavigationLink("View election results and votes") {
                            ParliamentOverview(seats: seats, showsVotes: true)
                        }
                    }
                } else {
                    ContentUnavailableView("No membership data", systemImage: "person.3")
                }
            }
            .searchable(text: $search, prompt: "Name, party or electorate")
            .navigationTitle("Current Parliament")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: jurisdiction) { upper = false }
            .refreshable { await store.refreshPolicies() }
        }
    }

    private func overview(_ c: Chamber, _ seats: ParliamentSeats, _ capacity: Int) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text(upper ? seats.upper?.house ?? "Upper house" : seats.houseName).font(.headline)
                Hemicycle(colors: c.colors + Array(repeating: .secondary.opacity(0.3), count: max(0, capacity - c.members.count)),
                          majority: capacity / 2 + 1)
                    .frame(maxWidth: 440).frame(maxWidth: .infinity)
                Text("\(capacity) seats · \(capacity / 2 + 1) for an absolute majority")
                    .font(.subheadline).foregroundStyle(.secondary)
                if c.members.count < capacity {
                    Text("\(capacity - c.members.count) seats unlisted or vacant").font(.footnote)
                }
            }
            .padding(.vertical, 6)
            if !upper, let government = seats.government {
                LabeledContent("Government", value: "\(seats.governmentBloc.name) · \(c.bloc(government))")
                if jurisdiction == .vic, seats.election.year == 2026 {
                    LabeledContent("Opposition", value: "Greens · \(c.bloc(.GRN))")
                    Link("Ellen Sandell · Opposition Leader", destination: URL(string: "https://www.parliament.vic.gov.au/members/ellen-sandell")!)
                        .font(.subheadline)
                }
            }
        }
    }

    // AEC ballot tickets and parliamentary party rooms use different labels in Queensland.
    private func comparison(_ chamber: Chamber, _ election: Election) -> [String] {
        func group(_ party: Party) -> Party {
            if jurisdiction == .federal && Party.coalitionMembers.contains(party) { return .coalition }
            // Carrick and Independents for Canberra were separate tickets on the 2024 ACT ballot.
            if election.id == "act-2024" && party == .OTH { return .IND }
            return party
        }
        var then = [Party: Int](), now = [Party: Int]()
        for row in election.summary { then[group(row.party), default: 0] += row.seats }
        for member in chamber.members { now[group(member.party), default: 0] += 1 }
        return Party.allCases.compactMap { party in
            let before = then[party] ?? 0, after = now[party] ?? 0
            guard before != after else { return nil }
            return "\(party.name)  \(before) → \(after)"
        }
    }

    @ViewBuilder private func changes(_ chamber: Chamber, _ seats: ParliamentSeats) -> some View {
        if !upper && !seats.isCounting {
            let changes = comparison(chamber, seats.election)
            if !changes.isEmpty {
                Section("Seat totals since the \(String(seats.election.year)) election") {
                    ForEach(changes, id: \.self) { Text($0).monospacedDigit() }
                    if ![Jurisdiction.act, .tas].contains(jurisdiction) {
                        ForEach(seats.election.seats) { seat in
                            if let then = seat.winner, let now = chamber.members.first(where: { $0.electorate == seat.name }),
                               then.party != now.party,
                               !(jurisdiction == .federal && Party.coalitionMembers.contains(then.party) && Party.coalitionMembers.contains(now.party)) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(seat.name).font(.subheadline.bold())
                                    Text("\(then.name) · \(then.party.name) → \(now.name) · \(now.label)")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    if jurisdiction == .federal && seats.election.year == 2025 {
                        Link("Farrer by-election · 9 May 2026", destination: URL(string: "https://www.aec.gov.au/Elections/supplementary_by_elections/2026-farrer/index.htm")!)
                    }
                }
            }
        }
        if let history = chamber.changes, !history.isEmpty {
            Section {
                ForEach(history.indices, id: \.self) { index in
                    let change = history[index]
                    DisclosureGroup("Changes detected \(change.seen)") {
                        ForEach(change.added) { Text("Added · \($0.name) · \($0.label) · \($0.electorate)") }
                        ForEach(change.departed) { Text("Removed · \($0.name) · \($0.label) · \($0.electorate)") }
                    }
                }
            } footer: {
                Text("Changes compare membership lists. A change of party appears under both the previous and new affiliation.")
            }
        }
    }

    @ViewBuilder private func members(_ people: [Chamber.Member]) -> some View {
        ForEach(people) { m in
            if jurisdiction == .federal, let person = store.policyData?.people.first(where: {
                $0.name == m.name && $0.electorate == m.electorate
            }) {
                NavigationLink { MemberProfileView(person: person) } label: { row(m) }
            } else {
                row(m)
            }
        }
    }
    private func row(_ m: Chamber.Member) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(m.name).font(.body.weight(.medium))
            Text([m.electorate, m.label, m.role].compactMap { $0 }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
