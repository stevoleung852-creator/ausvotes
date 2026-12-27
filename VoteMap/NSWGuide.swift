import SwiftUI
import UserNotifications

struct NSWBallot: Decodable {
    struct Entry: Decodable, Identifiable {
        let name, partyName: String
        let party: Party
        var id: String { name + "|" + partyName }
    }
    let districts: [String: [Entry]]
    let checked: String?
}

struct NSWGuide: View {
    @Environment(DataStore.self) private var store
    @AppStorage("nsw.first") private var first = "Sydney"
    @AppStorage("nsw.second") private var second = "Parramatta"
    private let source = URL(string: "https://elections.nsw.gov.au/elections/state-elections/2027-nsw-state-election")!
    private var past: Election? { store.election("nsw-2023") }
    private var result: Election? { store.election("nsw-2027") }
    private var council: UpperHouse? { store.councils["nsw-2027"] }

    var body: some View {
        List {
            Section {
                Label("Saturday 13 March 2027", systemImage: "calendar").font(.headline)
                Text("Voting from 8 am to 6 pm · NSW time").foregroundStyle(.secondary)
                NavigationLink("Key dates and reminders") { NSWReminders() }
                Link("Check enrolment", destination: URL(string: "https://roll.elections.nsw.gov.au/NSWLookUp/")!)
                Link("Postal voting", destination: URL(string: "https://elections.nsw.gov.au/voters/voting-options/postal-voting")!)
                Link("Early voting and election day locations", destination: source)
            } footer: {
                Text("Early voting runs from 6 to 12 March. Postal vote applications close at 6 pm on 8 March. Check eligibility and local opening hours with the NSW Electoral Commission.")
            }
            Section {
                if let result {
                    NavigationLink {
                        List {
                            SeatsBar(election: result)
                            ForEach(result.seats) { seat in
                                NavigationLink(seat.name) { SeatDetailView(seat: seat, election: result) }
                            }
                        }.navigationTitle("Assembly 2027")
                    } label: {
                        VStack(alignment: .leading) {
                            Text("Legislative Assembly").font(.headline)
                            SeatsBar(election: result)
                            Text(result.isProvisional ? result.leadingCaption : "Final result").font(.caption)
                        }
                    }
                } else {
                    LabeledContent("Legislative Assembly", value: "93 seats")
                }
                if let council {
                    NavigationLink("Legislative Council · \(council.isFinal ? "Final" : "Counting")") {
                        UpperHouseElectionView(council: council, year: 2027)
                    }
                } else {
                    LabeledContent("Legislative Council", value: "21 of 42 seats")
                }
                NavigationLink("Majority calculator") { NSWMajority() }
            } header: { Text("2027 count") } footer: {
                Text("Results appear as the NSW Electoral Commission publishes counts for each house. Twenty-one councillors continue their terms.")
            }
            if let past {
                Section {
                    districtPicker("First district", $first, past)
                    districtPicker("Second district", $second, past)
                    if let a = past.seats.first(where: { $0.name == first }),
                       let b = past.seats.first(where: { $0.name == second }) {
                        Grid(alignment: .trailing, horizontalSpacing: 12, verticalSpacing: 12) {
                            comparison("2023", a.name, b.name).fontWeight(.semibold)
                            comparison("Won by", a.winner?.party.shortName, b.winner?.party.shortName)
                            comparison("Margin", a.margin.map { percent($0) }, b.margin.map { percent($0) })
                            ForEach([Party.ALP, .coalition, .GRN]) { party in
                                comparison(party.name, percent(a.share(of: party)), percent(b.share(of: party)))
                            }
                        }.font(.subheadline.monospacedDigit()).frame(maxWidth: .infinity)
                    }
                    Link("Find my electorate", destination: URL(string: "https://elections.nsw.gov.au/elections/find-my-electorate")!)
                } header: { Text("Compare districts") } footer: {
                    Text("2023 first preferences. The margin shows how far the winner finished above 50% after preferences.")
                }
                district(first, past)
                if second != first { district(second, past) }
            }
            Section {
                Link("NSW Electoral Commission", destination: source)
                Link("Register of candidates", destination: URL(string: "https://registers.elections.nsw.gov.au/s/registers-of-candidates")!)
            } footer: {
                Text("Registration to campaign does not guarantee a place on the ballot. The ballot draw is scheduled for 10 am on 25 February 2027.")
            }
        }
        .navigationTitle("NSW election 2027")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await update() }
        .task {
            guard let close = LiveSource.byElectionID["nsw-2027"]?.upcoming?.pollsClose else { return }
            while !Task.isCancelled && Date.now >= close && Date.now < close.addingTimeInterval(70 * 86400) {
                if result?.isProvisional == false && council?.isFinal == true { return }
                await update()
                try? await Task.sleep(for: LiveResults.refreshInterval)
            }
        }
    }

    private func update() async {
        if result == nil { await store.discoverLiveElections() }
        else if store.isLive("nsw-2027") { await store.refreshLive("nsw-2027") }
        await store.refreshNSWGuide()
    }

    private func percent(_ number: Double) -> String { String(format: "%.1f%%", number) }
    private func comparison(_ title: String, _ a: String?, _ b: String?) -> some View {
        GridRow {
            Text(title).gridColumnAlignment(.leading)
            Text(a ?? "–")
            Text(b ?? "–")
        }
    }
    private func districtPicker(_ title: String, _ selection: Binding<String>, _ election: Election) -> some View {
        Picker(title, selection: selection) {
            ForEach(election.seats) { seat in Text(seat.name).tag(seat.name) }
        }.pickerStyle(.navigationLink)
    }

    private func district(_ name: String, _ past: Election) -> some View {
        let member = store.chambers["nsw"]?.members.first { $0.electorate == name }
        let previous = past.seats.first { $0.name == name }
        let live = result?.seats.first { $0.name == name }
        let ballots = store.nswGuide?.districts.first { $0.key.localizedCaseInsensitiveCompare(name) == .orderedSame }?.value ?? []
        let votes = live?.candidates ?? []
        let entries = votes.isEmpty ? ballots : votes.map { NSWBallot.Entry(name: $0.name, partyName: $0.partyName, party: $0.party) }
        return Section {
            if let member { LabeledContent("Current MP", value: "\(member.name) · \(member.label)") }
            if entries.isEmpty {
                Text("Awaiting the 2027 ballot list").foregroundStyle(.secondary)
            } else {
                ForEach(entries) { entry in
                    NavigationLink {
                        List {
                            Section(name) {
                                Text(entry.name).font(.title2.bold())
                                Label(entry.partyName, systemImage: "circle.fill").foregroundStyle(entry.party.color)
                                if member?.name == entry.name { Text("Current member for \(name)") }
                            }
                            if let vote = votes.first(where: { $0.name == entry.name && $0.party == entry.party }), (live?.formal ?? 0) > 0 {
                                LabeledContent("2027 first preferences", value: "\(vote.votes.formatted()) · \(percent(vote.pct))")
                            }
                            if let vote = previous?.candidates.first(where: { $0.name == entry.name }) {
                                LabeledContent("2023 first preferences", value: "\(vote.votes.formatted()) · \(percent(vote.pct))")
                                Text("Matched by name and district. Stood for \(vote.partyName) in 2023.").font(.footnote).foregroundStyle(.secondary)
                            }
                            Link("Election information", destination: source)
                        }.navigationTitle("2027 candidate")
                    } label: {
                        VStack(alignment: .leading) {
                            Text(entry.name)
                            Text(entry.partyName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let live, let result {
                NavigationLink("2027 count") { SeatDetailView(seat: live, election: result) }
            }
            if let previous {
                NavigationLink("2023 candidates and results") { SeatDetailView(seat: previous, election: past) }
            }
        } header: { Text("\(name) · 2027 candidates") }
    }
}

private struct NSWMajority: View {
    @State private var upper = false
    @State private var continuing = 10
    @State private var won = 40
    private var capacity: Int { upper ? 42 : 93 }
    private var need: Int { capacity / 2 + 1 }
    private var total: Int { won + (upper ? continuing : 0) }
    var body: some View {
        Form {
            Picker("Chamber", selection: $upper) {
                Text("Assembly").tag(false)
                Text("Council").tag(true)
            }.pickerStyle(.segmented)
            Section("Seats supporting your scenario") {
                if upper { Stepper("Continuing · \(continuing)", value: $continuing, in: 0...21) }
                Stepper("Elected · \(won)", value: $won, in: 0...(upper ? 21 : 93))
                Slider(value: Binding(get: { Double(won) }, set: { won = Int($0) }), in: 0...(upper ? 21 : 93), step: 1)
                    .accessibilityLabel("Elected seats")
                Hemicycle(colors: Array(repeating: .accentColor, count: total) +
                          Array(repeating: .secondary.opacity(0.25), count: max(0, capacity - total)), majority: need)
                Text("\(total) of \(capacity) · \(total >= need ? "Absolute majority" : "\(need - total) more needed")").font(.headline)
            }
            Text("An absolute majority requires \(need) of all \(capacity) seats. This is a hypothetical calculation. Individual votes depend on attendance and voting rules.")
        }
        .onChange(of: upper) { won = upper ? 11 : 40 }
        .navigationTitle("Majority calculator")
    }
}
