import SwiftUI

/// Entry at the top of Policies: "Latest votes in Parliament · newest 18 Nov 2026".
struct LatestVotesRow: View {
    let count: Int
    let newest: PolicyVote

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "building.columns.fill")
                .font(.title3).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.indigo.gradient, in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Latest votes in Parliament").font(.headline)
                Text("\(count) votes over six months · newest \(newest.displayDate)")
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
    @State private var search = ""

    enum House: String, CaseIterable, Identifiable {
        case both = "Both", representatives = "House", senate = "Senate"
        var id: String { rawValue }
    }

    private var votes: [PolicyVote] {
        (data.latestVotes ?? []).filter { v in
            (house == .both || v.house == (house == .senate ? "senate" : "representatives"))
                && (search.isEmpty || v.title.localizedCaseInsensitiveContains(search)
                    || (v.summary ?? "").localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        let days = Dictionary(grouping: votes, by: \.date).sorted { $0.key > $1.key }
        List {
            Section {
                Picker("House", selection: $house) {
                    ForEach(House.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("Every recorded vote (division) in the House and Senate. Tap one to see what it was about and how each party and member voted.")
            }
            if days.isEmpty {
                Text("No votes match.").foregroundStyle(.secondary)
            }
            ForEach(days, id: \.key) { day, list in
                Section(list[0].displayDate) {
                    ForEach(list) { vote in
                        if let lists = data.divisionVotes?[vote.id] {
                            NavigationLink { VoteDetailView(vote: vote, lists: lists, data: data) } label: {
                                LatestVoteRow(vote: vote, lists: lists)
                            }
                        } else {
                            LatestVoteRow(vote: vote, lists: nil)
                        }
                    }
                }
            }
            Section {
            } footer: {
                Text("From \(data.source), updated daily. Votes appear here straight away; volunteers then link them to policies, which can take weeks.")
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $search, prompt: "Search votes")
        .navigationTitle("Latest votes")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// One vote: title, house and result, and a strip showing how the biggest parties voted.
private struct LatestVoteRow: View {
    let vote: PolicyVote
    let lists: DivisionVotes?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(vote.title).font(.subheadline.weight(.medium)).lineLimit(3)
            HStack(spacing: 6) {
                Text(vote.passed ? "Passed" : "Didn't pass")
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background((vote.passed ? Color.green : Color.red).opacity(0.2), in: .capsule)
                    .foregroundStyle(vote.passed ? .green : .red)
                Text(vote.house == "senate" ? "Senate" : "House").font(.caption).foregroundStyle(.secondary)
                if let p = vote.policies, !p.isEmpty {
                    Text("· \(p.count) \(p.count == 1 ? "policy" : "policies")").font(.caption).foregroundStyle(.secondary)
                }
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
