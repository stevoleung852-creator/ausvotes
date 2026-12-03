import SwiftUI

/// One current federal MP or senator: photo, how they voted on every policy (against their party),
/// their seat result, what they moved and said in Parliament, and links to their official pages.
struct MemberProfileView: View {
    @Environment(DataStore.self) private var store
    let person: PolicyPerson
    @State private var showAllPolicies = false

    private struct Record: Identifiable {
        let policy: Policy
        let agreement: Double
        let party: PartyStance?
        var id: Int { policy.id }
        /// How far they sit from their party, in points (positive: more in favour than their party).
        var gap: Double? { party.map { agreement - $0.agreement } }
    }

    var body: some View {
        if let data = store.policyData {
            content(data)
        } else if !store.policiesLoaded {
            ProgressView()
        } else {
            ContentUnavailableView("No voting records", systemImage: "person.crop.circle")
        }
    }

    private func content(_ data: PolicyData) -> some View {
        let records = records(data)
        let splits = records.filter { ($0.gap.map(abs) ?? 0) >= 30 && ($0.party?.members ?? 0) > 1 }
            .sorted { abs($0.gap ?? 0) > abs($1.gap ?? 0) }
        let moved = moved(data)
        let speeches = speeches(data)
        let seat = seat()
        let recent = recentVotes(data)

        return List {
            Section { header }

            Section {
                AskAIRow(prompt: askPrompt(records, splits),
                         subtitle: "Summarise how \(person.name.components(separatedBy: " ").first ?? person.name) has voted and where they break from \(partyLabel)")
            }

            if !records.isEmpty {
                Section {
                    LabeledContent("Policies voted on", value: "\(records.count)")
                    if let along = withParty(records) {
                        LabeledContent("Votes like their party", value: "\(along)% of the time")
                    }
                } footer: {
                    if withParty(records) != nil {
                        Text("Share of these policies where their record is within 20 points of their party's average.")
                    }
                }
            }

            if !splits.isEmpty {
                Section {
                    ForEach(splits.prefix(6)) { r in policyLink(r, data) }
                } header: {
                    Text("Where they differ from \(partyLabel)")
                } footer: {
                    Text("Policies where their record is at least 30 points away from their party's average.")
                }
            }

            if let (seat, election) = seat {
                Section("\(election.title) result") {
                    NavigationLink {
                        SeatDetailView(seat: seat, election: election)
                    } label: {
                        SeatSummary(seat: seat, name: person.name)
                    }
                }
            }

            if !records.isEmpty {
                Section {
                    ForEach(showAllPolicies ? records : Array(records.prefix(12))) { r in policyLink(r, data) }
                    if records.count > 12 {
                        Button(showAllPolicies ? "Show fewer" : "Show all \(records.count) policies") {
                            withAnimation { showAllPolicies.toggle() }
                        }
                        .font(.subheadline)
                    }
                } header: {
                    Text("How they voted")
                } footer: {
                    Text("Most recently voted on first. The bar is their record; the mark on it is \(partyLabel)'s average. Tap a policy for the full picture.")
                }
            }

            if !recent.isEmpty {
                Section {
                    ForEach(recent.prefix(10), id: \.vote.id) { item in
                        NavigationLink {
                            VoteDetailView(vote: item.vote, lists: item.lists, data: data)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.vote.title).font(.subheadline).lineLimit(2)
                                    Text("\(item.vote.displayDate) · \(item.vote.passed ? "Passed" : "Didn't pass")")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if item.rebel {
                                        Text("Against most of \(partyLabel)").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                    }
                                }
                                Spacer()
                                VoteChip(yes: item.yes, rebel: item.rebel)
                            }
                        }
                    }
                } header: {
                    Text("Recent votes")
                } footer: {
                    Text("How they voted in the latest votes behind these policies. Tap one to see how everyone voted.")
                }
            }

            if !moved.isEmpty {
                Section("Votes they brought on") {
                    ForEach(moved.prefix(10)) { v in
                        Link(destination: v.url ?? URL(string: data.sourceURL)!) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(v.title).font(.subheadline).foregroundStyle(.primary).lineLimit(3)
                                HStack {
                                    Text(v.displayDate)
                                    Text("·")
                                    Text(v.passed ? "Passed" : "Didn't pass").foregroundStyle(v.passed ? .green : .red)
                                    Spacer()
                                    Image(systemName: "arrow.up.right").foregroundStyle(.tint)
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if !speeches.isEmpty {
                Section {
                    ForEach(speeches.prefix(8)) { SpeechRow(speech: $0) }
                } header: {
                    Text("In Parliament")
                } footer: {
                    Text("Excerpts from Hansard found for the policies in this app, newest first.")
                }
            }

            Section {
                ForEach(links, id: \.0) { title, url in
                    Link(destination: url) { Label(title, systemImage: "arrow.up.right.square") }
                }
            } footer: {
                Text("Voting records from \(data.source). Current federal members only.")
            }
        }
        .wideScreenMargins()
        .navigationTitle(person.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Header

    private var header: some View {
        let photo = store.photos.photo(for: person.name)
        return HStack(spacing: 16) {
            MemberAvatar(name: person.name, party: person.party, size: 84)
            VStack(alignment: .leading, spacing: 6) {
                Text(person.name).font(.title2.bold())
                Text(role).font(.subheadline).foregroundStyle(.secondary)
                PartyChip(party: person.party, label: person.partyName.isEmpty ? person.party.name : person.partyName)
                if let photo {
                    Text(photo.creditLine).font(.caption2).foregroundStyle(.tertiary).lineLimit(2)
                }
            }
        }
        .padding(.vertical, 6)
    }

    private var role: String {
        person.house == "senate" ? "Senator for \(person.electorate)" : "Member for \(person.electorate)"
    }

    /// The question for Ask AI, with this MP's record from They Vote For You.
    private func askPrompt(_ records: [Record], _ splits: [Record]) -> AskAIPrompt {
        let role = person.house == "senate" ? "Senator for \(person.electorate)" : "Member for \(person.electorate)"
        var facts = ["\(person.name), \(person.partyName), \(role) (Federal Parliament)"]
        if let along = withParty(records) { facts.append("Votes like their party on \(along)% of policies") }
        facts += records.sorted { abs($0.agreement - 50) > abs($1.agreement - 50) }.prefix(8).map {
            "\($0.policy.name): \(Int($0.agreement.rounded()))% for" + ($0.party.map { " (party average \(Int($0.agreement.rounded()))%)" } ?? "")
        }
        facts += splits.prefix(4).map { "Differs from their party on: \($0.policy.name)" }
        return AskAIPrompt(question: "Summarise how \(person.name) has voted in federal Parliament: what they've supported and opposed, where they've broken from their party, and what they're known for.",
                           context: facts, source: "They Vote For You voting records")
    }

    private var partyLabel: String {
        switch person.party {
        case .IND: "independents"
        case .OTH: person.partyName
        default: person.party.name
        }
    }

    // MARK: Rows

    private func policyLink(_ r: Record, _ data: PolicyData) -> some View {
        NavigationLink {
            PolicyDetailView(policy: r.policy, data: data)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(r.policy.name.prefix(1).uppercased() + r.policy.name.dropFirst())
                    .font(.subheadline).lineLimit(2)
                RecordBar(value: r.agreement, partyValue: r.party?.agreement)
                HStack {
                    Text(inFavourText(r.agreement)).foregroundStyle(agreementColor(r.agreement)).fontWeight(.semibold)
                    Spacer()
                    if let p = r.party, p.members > 1 {
                        Text("\(partyLabel.prefix(1).uppercased() + partyLabel.dropFirst()) \(Int(p.agreement.rounded()))%")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption.monospacedDigit())
            }
            .padding(.vertical, 2)
        }
    }

    // MARK: Data

    private func index(in data: PolicyData) -> Int? {
        let key = MemberPhotos.key(person.name)
        return data.people.firstIndex { MemberPhotos.key($0.name) == key && $0.house == person.house }
    }

    private func records(_ data: PolicyData) -> [Record] {
        guard let i = index(in: data) else { return [] }
        return data.policies.compactMap { policy -> Record? in
            guard let v = policy.votes.first(where: { $0.count == 2 && Int($0[0]) == i }) else { return nil }
            let party = policy.parties
                .filter { $0.party == person.party && ($0.partyName.isEmpty || $0.partyName == person.partyName) }
                .max { $0.members < $1.members }
            return Record(policy: policy, agreement: v[1], party: party)
        }
        .sorted { ($0.policy.lastVote ?? "") > ($1.policy.lastVote ?? "") }
    }

    /// % of policies where they're within 20 points of their party (nil for independents / one-member parties).
    private func withParty(_ records: [Record]) -> Int? {
        let comparable = records.filter { ($0.party?.members ?? 0) > 1 }
        guard comparable.count >= 5 else { return nil }
        let close = comparable.filter { abs($0.gap ?? 0) <= 20 }.count
        return Int((Double(close) / Double(comparable.count) * 100).rounded())
    }

    private struct RecentVote {
        let vote: PolicyVote
        let lists: DivisionVotes
        let yes: Bool
        let rebel: Bool
    }

    /// Their Yes/No in recent votes that have full lists, newest first.
    private func recentVotes(_ data: PolicyData) -> [RecentVote] {
        guard let i = index(in: data), let all = data.divisionVotes else { return [] }
        var seen = Set<String>()
        return data.policies.flatMap { $0.voteList ?? [] }
            .compactMap { v -> RecentVote? in
                guard seen.insert(v.id).inserted, let lists = all[v.id] else { return nil }
                let yes = lists.a.contains(i)
                guard yes || lists.n.contains(i) else { return nil }
                return RecentVote(vote: v, lists: lists, yes: yes, rebel: lists.r?.contains(i) == true)
            }
            .sorted { $0.vote.date > $1.vote.date }
    }

    private func moved(_ data: PolicyData) -> [PolicyVote] {
        let key = MemberPhotos.key(person.name)
        var seen = Set<String>()
        return data.policies.flatMap { $0.voteList ?? [] }
            .filter { MemberPhotos.key($0.mover) == key && seen.insert($0.id).inserted }
            .sorted { $0.date > $1.date }
    }

    private func speeches(_ data: PolicyData) -> [Speech] {
        let key = MemberPhotos.key(person.name)
        var seen = Set<String>()
        return data.policies.flatMap { $0.speeches ?? [] }
            .filter { MemberPhotos.key($0.name) == key && seen.insert($0.url).inserted }
            .sorted { $0.date > $1.date }
    }

    /// Their electorate at the latest federal election (MPs only).
    private func seat() -> (Seat, Election)? {
        guard person.house != "senate",
              let info = store.elections.filter({ $0.jurisdiction == .federal }).max(by: { $0.year < $1.year }),
              let election = store.election(info.id),
              let seat = election.seats.first(where: { $0.name.caseInsensitiveCompare(person.electorate) == .orderedSame })
        else { return nil }
        return (seat, election)
    }

    private var links: [(String, URL)] {
        func slug(_ s: String) -> String { s.lowercased().replacingOccurrences(of: " ", with: "_") }
        let q = person.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        let house = person.house == "senate" ? "senate" : "representatives"
        let oa = person.house == "senate" ? "senator/\(slug(person.name))" : "mp/\(slug(person.name))/\(slug(person.electorate))"
        return [
            ("They Vote For You", URL(string: "https://theyvoteforyou.org.au/people/\(house)/\(slug(person.electorate))/\(slug(person.name))")),
            ("OpenAustralia", URL(string: "https://www.openaustralia.org.au/\(oa)")),
            ("Parliament House", URL(string: "https://www.aph.gov.au/Senators_and_Members/Parliamentarian_Search_Results?q=\(q)")),
        ].compactMap { title, url in url.map { (title, $0) } }
    }
}

/// Their agreement as a bar, with a tick for their party's average.
private struct RecordBar: View {
    let value: Double
    let partyValue: Double?
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.15))
                Capsule().fill(agreementColor(value)).frame(width: max(4, geo.size.width * value / 100))
                if let p = partyValue {
                    RoundedRectangle(cornerRadius: 1).fill(.primary)
                        .frame(width: 3, height: 12)
                        .offset(x: min(max(0, geo.size.width * p / 100 - 1.5), geo.size.width - 3))
                }
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 12)
    }
}

/// Short version of an electorate result for the profile.
private struct SeatSummary: View {
    let seat: Seat
    let name: String
    var body: some View {
        let mine = seat.candidates.first { MemberPhotos.key($0.name) == MemberPhotos.key(name) }
        VStack(alignment: .leading, spacing: 4) {
            Text(seat.name).font(.headline)
            if let mine {
                Text("\(mine.pct, specifier: "%.1f")% first preferences · \(mine.votes.formatted()) votes")
                    .font(.subheadline)
            }
            if let m = seat.margin {
                Text("Won by \(m, specifier: "%.1f") points after preferences")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Home search results: current federal MPs and senators whose name, electorate or state matches.
struct MemberSearchResults: View {
    @Environment(DataStore.self) private var store
    let search: String

    private func matches(_ data: PolicyData) -> [PolicyPerson] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return data.people
            .filter { $0.name.localizedStandardContains(q) || $0.electorate.localizedStandardContains(q) }
            // Names first (searching "Watson" finds Senator Watson before the Member for Watson), then House before Senate.
            .sorted { a, b in
                let an = a.name.localizedStandardContains(q), bn = b.name.localizedStandardContains(q)
                if an != bn { return an }
                if a.house != b.house { return a.house != "senate" }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    var body: some View {
        List {
            if let data = store.policyData {
                let found = matches(data)
                Section {
                    if found.isEmpty {
                        Text("No current MP or senator matches “\(search)”.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(found.enumerated()), id: \.offset) { _, person in
                        NavigationLink { MemberProfileView(person: person) } label: {
                            HStack(spacing: 12) {
                                MemberAvatar(name: person.name, party: person.party)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(person.name).font(.subheadline)
                                    Text("\(person.house == "senate" ? "Senator for" : "Member for") \(person.electorate) · \(person.party.shortName)")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    Text(found.isEmpty ? "Federal MPs and senators"
                                       : "\(found.count) federal \(found.count == 1 ? "member" : "members") matching “\(search)”")
                } footer: {
                    Text("Current members of the House of Representatives and the Senate.")
                }
            } else if !store.policiesLoaded {
                ProgressView("Loading members…").frame(maxWidth: .infinity)
            } else {
                Text("Member list isn't available.").foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }
}
