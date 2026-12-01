import SwiftUI

/// One vote in Parliament: the result, who voted against their own party, and every party's Yes/No
/// with its current members listed, like the division pages on They Vote For You.
struct VoteDetailView: View {
    let vote: PolicyVote
    let lists: DivisionVotes
    let data: PolicyData
    /// Off at the root of the iPad's right-hand column, where there's nothing to go back to.
    var showsBack = true
    @State private var expanded: Set<String> = []
    @Environment(\.dismiss) private var dismiss
    /// The summary starts at five lines: unedited ones are long stretches of Hansard.
    @State private var showFullSummary = false
    @State private var showAssistant = false

    /// The question for Ask AI, with this vote's result, how each party voted and the bill's progress.
    private var askPrompt: AskAIPrompt {
        let ayes = lists.p.reduce(0) { $0 + $1.a }, noes = lists.p.reduce(0) { $0 + $1.n }
        let parliament = vote.isState ? vote.houseName : "Federal Parliament, \(vote.houseName)"
        var facts = ["Vote: \(vote.title)", "Date: \(vote.displayDate), \(parliament)",
                     "Result: \(vote.passed ? "passed" : "didn't pass"), \(ayes) Yes to \(noes) No"]
        if let k = vote.voteKind { facts.append("Kind of vote: \(k.label)") }
        if !vote.mover.isEmpty { facts.append("Moved by \(vote.mover)\(vote.moverPartyLabel.isEmpty ? "" : " (\(vote.moverPartyLabel))")") }
        facts += lists.p.prefix(8).map { t in
            "\(t.partyValue == .OTH ? t.displayName : t.partyValue.name): \(t.a) Yes, \(t.n) No"
        }
        if let j = BillJourney.of(vote, in: data.latestVotes ?? []) { facts.append("Bill progress: \(j.status)") }
        if let sum = vote.summary, !sum.isEmpty { facts.append("Summary: \(sum.prefix(400))") }
        return AskAIPrompt(question: "Explain this vote: what it was about, why each party voted the way it did, and what happens to the bill next.",
                           context: facts)
    }

    var body: some View {
        let ayes = lists.p.reduce(0) { $0 + $1.a }
        let noes = lists.p.reduce(0) { $0 + $1.n }
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(vote.title).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
                    Text("\(vote.displayDate) · \(vote.houseName)")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !vote.mover.isEmpty {
                        Text("Moved by \(vote.mover)\(vote.moverPartyLabel.isEmpty ? "" : " (\(vote.moverPartyLabel))")")
                            .font(.subheadline)
                    }
                    ResultBar(ayes: ayes, noes: noes, passed: vote.passed)
                        .padding(.top, 4)
                }
                .padding(.vertical, 4)
            }

            Section {
                // Same as policy pages: the assistant, which also offers Claude, ChatGPT and copying inside it.
                Button { showAssistant = true } label: { HearEachSideRow(subtitle: "AI explains what this vote was about and why each party voted the way it did") }
                    .buttonStyle(.plain)
                WatchVoteButton(vote: vote)
            }

            if let kind = vote.voteKind { VoteKindSection(kind: kind, oneHouse: ["qld", "act", "nt"].contains(vote.source), place: vote.source == "act" ? "The ACT" : vote.source == "nt" ? "The Northern Territory" : "Queensland") }
            if let bills = vote.bills, !bills.isEmpty { BillStatusSection(bills: bills) }

            if let summary = vote.summary, !summary.isEmpty {
                Section("What it was about") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(summary).font(.subheadline)
                            .lineLimit(showFullSummary ? nil : 5)
                            .fixedSize(horizontal: false, vertical: true)
                        if summary.count > 260 {
                            Button(showFullSummary ? "Show less" : "Show more") {
                                withAnimation { showFullSummary.toggle() }
                            }
                            .font(.subheadline)
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            if !rebels.isEmpty || !(lists.x ?? []).isEmpty {
                Section {
                    ForEach(rebels, id: \.self) { i in memberRow(i, rebel: true) }
                    ForEach(Array((lists.x ?? []).enumerated()), id: \.offset) { _, row in formerRow(row) }
                } header: {
                    Text("Voted against their party")
                } footer: {
                    Text("Members who voted the other way from most of their own party.")
                }
            }

            Section {
                ForEach(lists.p) { tally in
                    DisclosureGroup(isExpanded: binding(tally.id)) {
                        let members = members(of: tally)
                        ForEach(members, id: \.self) { i in memberRow(i, rebel: rebels.contains(i)) }
                        let former = tally.a + tally.n - members.count
                        if former > 0 {
                            Text("\(former) former \(former == 1 ? "member" : "members") not listed")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } label: {
                        HStack {
                            Circle().fill(tally.partyValue.color).frame(width: 10, height: 10)
                            Text(tally.displayName).font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("\(tally.a) Yes").foregroundStyle(tally.a > 0 ? .green : .secondary)
                            Text("–").foregroundStyle(.secondary)
                            Text("\(tally.n) No").foregroundStyle(tally.n > 0 ? .red : .secondary)
                        }
                        .font(.subheadline.monospacedDigit())
                    }
                }
            } header: {
                Text("How each party voted")
            } footer: {
                Text(vote.isState ? "Tap a party to see its members." : "Party at the time of the vote. Tap a party to see its members; members still in Parliament open their profile.")
            }

            // The policies this vote counts towards, when They Vote For You has linked it to any.
            if let policies = vote.policies, !policies.isEmpty {
                Section("Counts towards") {
                    ForEach(policies, id: \.self) { name in
                        if let policy = data.policies.first(where: { $0.name == name }) {
                            NavigationLink { PolicyDetailView(policy: policy, data: data) } label: {
                                Text(name).font(.subheadline)
                            }
                        } else {
                            Text(name).font(.subheadline)
                        }
                    }
                }
            }

            if let url = vote.url {
                Section {
                    Link(destination: url) {
                        Label(vote.source == "vic" ? "Read the minutes for this day" : vote.source == "qld" ? "Read the Record of Proceedings for this day" : vote.source == "sa" ? "Find this day's minutes" : vote.source == "tas" ? "Read the Votes and Proceedings for this day" : vote.source == "act" ? "Read the Hansard for this day" : vote.source == "nt" ? "Read the minutes for this day" : vote.isState ? "Read the Hansard for this day" : vote.isFromAPH ? "See House votes on aph.gov.au" : "See this vote on They Vote For You",
                              systemImage: "arrow.up.right.square")
                    }
                } footer: {
                    Text(vote.source == "vic" ? "From the Parliament of Victoria's official minutes."
                         : vote.source == "qld" ? "From the Queensland Parliament's Record of Proceedings."
                         : vote.source == "sa" ? "From the Parliament of South Australia's official minutes."
                         : vote.source == "tas" ? "From the Tasmanian House of Assembly's Votes and Proceedings."
                         : vote.source == "act" ? "From the ACT Legislative Assembly's Hansard."
                         : vote.source == "nt" ? "From the NT Legislative Assembly's Minutes of Proceedings, kept by the Library & Archives NT (Territory Stories)."
                         : vote.isState ? "From the NSW Parliament's Hansard (CC BY 4.0)."
                         : vote.isFromAPH ? "From the House of Representatives' division records (Parliament of Australia)."
                                        : "Votes from \(data.source).")
                }
            }
        }
        .sheet(isPresented: $showAssistant) { PolicyAssistantView(vote: vote, lists: lists, data: data) }
        .wideScreenMargins()
        .navigationTitle(vote.displayDate)
        .navigationBarTitleDisplayMode(.inline)
        // Our own Back button: in the iPad's right-hand column the system one sometimes doesn't appear
        // (seen with NSW votes), which left no way back to the list.
        .navigationBarBackButtonHidden(true)
        .toolbar {
            if showsBack {
            ToolbarItem(placement: .topBarLeading) {
                Button { dismiss() } label: { Image(systemName: "chevron.backward") }
                    .accessibilityLabel("Back")
            }
            }
        }
    }

    private var rebels: [Int] { (lists.r ?? []).filter { $0 < data.people.count } }

    private func votedYes(_ i: Int) -> Bool { lists.a.contains(i) }

    /// Current members in this party's tally, Yes voters first.
    private func members(of tally: DivisionVotes.Tally) -> [Int] {
        (lists.a + lists.n).filter { i in
            guard i < data.people.count else { return false }
            let p = data.people[i]
            return p.party == tally.partyValue && (tally.name.isEmpty || p.partyName == tally.name)
        }
    }

    @ViewBuilder
    private func memberRow(_ i: Int, rebel: Bool) -> some View {
        if vote.isState {
            memberLabel(i, rebel: rebel)   // state members have no profile page yet
        } else {
            NavigationLink { MemberProfileView(person: data.people[i]) } label: { memberLabel(i, rebel: rebel) }
        }
    }

    private func memberLabel(_ i: Int, rebel: Bool) -> some View {
        let person = data.people[i]
        return Group {
            HStack(spacing: 12) {
                MemberAvatar(name: person.name, party: person.party)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.name).font(.subheadline)
                    Text(person.house == "senate" ? "Senator for \(person.electorate)"
                         : person.house == "council" ? "Legislative Council · \(person.partyName.isEmpty ? person.party.name : person.partyName)"
                         : ["Queensland", "Victoria", "New South Wales", "South Australia", "Tasmania", "ACT", "NT"].contains(person.electorate)   // electorate not known
                            ? "Legislative Assembly · \(person.partyName.isEmpty ? person.party.name : person.partyName)"
                            : "Member for \(person.electorate)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VoteChip(yes: votedYes(i), rebel: rebel)
            }
        }
    }

    private func formerRow(_ row: [String]) -> some View {
        let name = row.count > 0 ? row[0] : ""
        let party = Party(rawValue: row.count > 1 ? row[1] : "") ?? .OTH
        let partyName = row.count > 2 ? row[2] : ""
        let electorate = row.count > 3 ? row[3] : ""
        return HStack(spacing: 12) {
            MemberAvatar(name: name, party: party)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.subheadline)
                Text("\(partyName) · \(electorate) · former member").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VoteChip(yes: row.count > 4 && row[4] == "a", rebel: true)
        }
    }

    private func binding(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }
}

/// "Yes" or "No", filled in when the member voted against their party.
struct VoteChip: View {
    let yes: Bool
    let rebel: Bool
    var body: some View {
        Text(yes ? "Yes" : "No")
            .font(.caption.weight(.bold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background((yes ? Color.green : Color.red).opacity(rebel ? 0.9 : 0.2), in: .capsule)
            .foregroundStyle(rebel ? .white : (yes ? .green : .red))
            .accessibilityLabel(rebel ? "Voted \(yes ? "yes" : "no"), against their party" : "Voted \(yes ? "yes" : "no")")
    }
}

/// Yes against No for the whole chamber.
private struct ResultBar: View {
    let ayes: Int
    let noes: Int
    let passed: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geo in
                let total = max(1, ayes + noes)
                HStack(spacing: 2) {
                    Color.green.frame(width: geo.size.width * CGFloat(ayes) / CGFloat(total))
                    Color.red
                }
                .clipShape(.capsule)
            }
            .frame(height: 12)
            HStack {
                Text("\(ayes) Yes").foregroundStyle(.green)
                Spacer()
                Text(passed ? "Passed" : "Didn't pass").fontWeight(.semibold)
                Spacer()
                Text("\(noes) No").foregroundStyle(.red)
            }
            .font(.subheadline.monospacedDigit())
        }
    }
}


/// The "Hear each side" button row (policy and vote pages).
struct HearEachSideRow: View {
    var subtitle = "AI explains what each party stood for and why it voted that way"
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: .rect(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text("Hear each side").font(.headline).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .contentShape(.rect)
    }
}
