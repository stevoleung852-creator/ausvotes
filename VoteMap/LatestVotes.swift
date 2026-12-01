import SwiftUI

/// Entry at the top of Policies: "Latest votes in Parliament · newest 18 Nov 2026".
struct LatestVotesRow: View {
    let count: Int
    let newest: PolicyVote
    /// How many houses the votes come from (2 = both houses).
    var houses = 1
    var title = "Latest votes in Parliament"

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "building.columns.fill")
                .font(.title3).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.indigo.gradient, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text("\(count) votes \(houses > 1 ? "in both houses " : "")over six months · newest \(newest.displayDate)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Every vote in federal Parliament over the last six months, newest first, grouped by sitting day,
/// including ones They Vote For You hasn't linked to a policy yet.
struct LatestVotesView: View {
    /// Used as the Policies split view's selection when this list is open in the right-hand column.
    static let selectionID = -1
    let data: PolicyData
    @State private var house: House = .both
    private var isNSW: Bool { (data.latestVotes ?? []).contains { $0.isState } }   // any state parliament
    private var stateName: String { data.latestVotes?.first?.stateAdjective ?? "NSW" }
    /// Queensland has one house, so there's nothing to switch between.
    private var hasTwoHouses: Bool { Set((data.latestVotes ?? []).map(\.house)).count > 1 }
    @State private var search = ""
    @AppStorage("latestVotes.lawsOnly") private var lawsOnly = false

    enum House: String, CaseIterable, Identifiable {
        case both = "Both", representatives = "House", senate = "Senate"
        var id: String { rawValue }
    }

    private func houseKey(_ h: House) -> String {
        switch h {
        case .senate: isNSW ? "council" : "senate"
        default: isNSW ? "assembly" : "representatives"
        }
    }

    private var votes: [PolicyVote] {
        (data.latestVotes ?? []).filter { v in
            (house == .both || v.house == houseKey(house))
                && (!lawsOnly || (v.voteKind?.isAboutLaw ?? false))
                && (search.isEmpty || v.title.localizedCaseInsensitiveContains(search)
                    || (v.summary ?? "").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        let days = Dictionary(grouping: votes, by: \.date).sorted { $0.key > $1.key }
        List {
            Section {
                if hasTwoHouses {
                Picker("House", selection: $house) {
                    ForEach(House.allCases) { h in
                        Text(isNSW ? (h == .both ? "Both" : h == .representatives ? "Assembly" : "Council") : h.rawValue).tag(h)
                    }
                }
                .pickerStyle(.segmented)
                }
                Toggle("Votes on laws only", isOn: $lawsOnly)
                LawGuideButton(title: "How voting works")
            } footer: {
                Text("Every recorded vote (division) in the \(isNSW ? (hasTwoHouses ? "\(stateName == "South Australian" || stateName == "Tasmanian" ? "House of Assembly" : "Legislative Assembly") and Legislative Council" : (stateName == "Tasmanian" ? "House of Assembly" : "Legislative Assembly")) : "House and Senate"). \"Passed\" means that one question was agreed to that day, not that something became law. Tap a vote for what it meant\(isNSW ? "" : " and whether its bill became law").\(isNSW ? " A bill's progress is worked out from its recorded votes: many stages pass without one, so a step shows once a later vote confirms it, and a bill shows as law once its Act appears on the state's legislation register." : "")")
            }
            if days.isEmpty {
                Text("No votes match.").foregroundStyle(.secondary)
            }
            ForEach(days, id: \.key) { day, list in
                Section(list[0].displayDate) {
                    ForEach(list) { vote in
                        if let lists = data.divisionVotes?[vote.id] {
                            NavigationLink { VoteDetailView(vote: vote, lists: lists, data: data) } label: {
                                LatestVoteRow(vote: vote, lists: lists, all: data.latestVotes)
                            }
                        } else {
                            LatestVoteRow(vote: vote, lists: nil, all: data.latestVotes)
                        }
                    }
                }
            }
            Section {
            } footer: {
                Text(isNSW
                     ? (stateName == "South Australian"
                        ? "From the Parliament of South Australia's official minutes. The Legislative Council's minutes are published later than the Assembly's, so its newest votes can lag. Parties come from the Parliament's member list."
                        : stateName == "NT"
                        ? "From the NT Legislative Assembly's Minutes of Proceedings, via the NT Library's Territory Stories archive. Draft minutes appear within days of each sitting. The minutes name members by surname; full names, parties and electorates come from the 2024 election and the 2026 by-elections."
                        : stateName == "ACT"
                        ? "From the ACT Legislative Assembly's Hansard, usually within a few days of each sitting. Most questions are decided on the voices, so only some are recorded votes. Parties come from the Assembly's member list, including members who changed party."
                        : stateName == "Tasmanian"
                        ? "From the Tasmanian House of Assembly's Votes and Proceedings, usually within a few days of each sitting. They name members by surname; full names, parties and electorates come from the 2025 election."
                        : stateName == "Queensland"
                        ? "From the Queensland Parliament's Record of Proceedings (Hansard), usually within a few days of each sitting. Hansard names members by surname; full names and electorates come from the 2024 election."
                        : stateName == "Victorian"
                        ? "From the Parliament of Victoria's official minutes (Votes and Proceedings, and Minutes of the Proceedings), usually within a day or two of each sitting. Parties come from the Parliament's member list."
                        : "From the NSW Parliament's Hansard, usually within a day or two of each sitting. Parties come from Wikidata and the 2023 election; a few members' parties aren't known.")
                     : "House votes come from Parliament's division records, usually within a day of each sitting. Senate votes come from \(data.source) once it has them, which can take a week or more. A bill's progress comes from these votes and the Federal Register of Legislation: many stages pass without a recorded vote, so a step shows once a later vote or Royal Assent confirms it.")
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search votes")
        .navigationTitle(isNSW ? "\(stateName) votes" : "Latest votes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One vote: title, house and result, and a strip showing how the biggest parties voted.
struct LatestVoteRow: View {
    let vote: PolicyVote
    let lists: DivisionVotes?
    /// Every vote in the list, to work out how far this vote's bill has got (federal bills only).
    var all: [PolicyVote]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(vote.title).font(.subheadline.weight(.medium)).lineLimit(3)
            if let kind = vote.voteKind {
                HStack(spacing: 5) {
                    Image(systemName: kind.symbol)
                    Text(kind.label)
                }
                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Text(vote.passed ? "Passed" : "Didn't pass")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((vote.passed ? Color.green : Color.red).opacity(0.2), in: .capsule)
                    .foregroundStyle(vote.passed ? .green : .red)
                Text(vote.houseShort).font(.caption).foregroundStyle(.secondary)
                if vote.becameLaw {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.seal.fill")
                        Text("Now law")
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.green)
                }
                if let p = vote.policies, !p.isEmpty {
                    Text("· \(p.count) \(p.count == 1 ? "policy" : "policies")").font(.caption).foregroundStyle(.secondary)
                }
            }
            // Every vote linked to a bill, procedural ones included, shows how far that bill has got.
            if let all, let journey = BillJourney.of(vote, in: all) {
                BillJourneyBar(journey: journey).padding(.top, 2)
            }
            if let lists {
                HStack(spacing: 10) {
                    ForEach(lists.p.prefix(4)) { t in
                        HStack(spacing: 3) {
                            Circle().fill(t.partyValue.color).frame(width: 7, height: 7)
                            Text("\(t.partyValue == .OTH ? t.displayName : t.partyValue.shortName) \(t.a > t.n ? "Yes" : t.n > t.a ? "No" : "split")")
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }
}
