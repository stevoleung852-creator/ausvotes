import SwiftUI

// MARK: - Data (built by tools/build_data.py from They Vote For You)

/// Policies the person has marked as read, kept on this device ("12,45,301").
enum ReadPolicies {
    static let key = "policies.read"
    static func ids(_ raw: String) -> Set<Int> { Set(raw.split(separator: ",").compactMap { Int($0) }) }
    static func toggle(_ id: Int, in raw: String) -> String {
        var s = ids(raw)
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        return s.sorted().map(String.init).joined(separator: ",")
    }
}

struct PolicyData: Codable {
    let source: String
    let sourceURL: String
    let fetched: String
    let people: [PolicyPerson]
    let policies: [Policy]
    /// How everyone voted in each policy's newest votes, keyed by `PolicyVote.id`. Optional for older files.
    let divisionVotes: [String: DivisionVotes]?
    /// Every vote in Parliament over the last six months, newest first, linked to a policy yet or not.
    let latestVotes: [PolicyVote]?

    /// Victorian votes: some are from the parliament elected on 28 November 2026.
    var hasVotesSinceVic2026: Bool { (latestVotes?.first?.date ?? "") > "2026-11-28" }
}

/// Yes/No lists for one vote in Parliament (built by tools/build_data.py from They Vote For You).
struct DivisionVotes: Codable {
    struct Tally: Codable, Identifiable {
        let party: String
        /// Set for minor parties grouped under "Other".
        let name: String
        let a: Int
        let n: Int
        var id: String { party + name }
        var partyValue: Party { Party(rawValue: party) ?? .OTH }
        var displayName: String { name.isEmpty ? partyValue.name : name }
    }
    /// Current members (indices into `PolicyData.people`) who voted Yes / No.
    let a: [Int]
    let n: [Int]
    /// Current members who voted against most of their party.
    let r: [Int]?
    /// Former members who did: name, party key, party name, electorate, "a" or "n".
    let x: [[String]]?
    let p: [Tally]
}

struct PolicyPerson: Codable {
    let name: String
    let party: Party
    let partyName: String
    let electorate: String
    let house: String
}

struct Policy: Codable, Identifiable {
    let id: Int
    let name: String
    let description: String
    let divisions: Int
    let updated: String
    /// Dates of the first and latest parliamentary votes on this policy ("yyyy-MM-dd"), and every year it was voted on.
    let firstVote: String?
    let lastVote: String?
    let voteYears: [Int]?
    let parties: [PartyStance]
    /// Short excerpts from Hansard (OpenAustralia), most recent first. Optional for older data files.
    let speeches: [Speech]?
    /// [person index, agreement 0–100] for current MPs/senators who voted on this policy.
    let votes: [[Double]]
    /// The parliamentary votes behind this policy, newest first, with who moved each one. Optional for older files.
    let voteList: [PolicyVote]?
    /// How many of this policy's votes each party moved, most first.
    let movers: [MoverCount]?

    /// How current members split: mostly for (60%+ agreement), mixed, mostly against (under 40%).
    var split: (forCount: Int, mixed: Int, against: Int) {
        var f = 0, m = 0, a = 0
        for v in votes where v.count == 2 {
            if v[1] >= 60 { f += 1 } else if v[1] < 40 { a += 1 } else { m += 1 }
        }
        return (f, m, a)
    }

    func stance(of party: Party) -> PartyStance? {
        parties.filter { $0.party == party }.max { $0.members < $1.members }
    }
}

struct Speech: Codable, Identifiable {
    let name: String
    let party: Party
    let partyName: String
    let role: String
    let date: String
    let debate: String
    let excerpt: String
    let url: String
    var id: String { url }

    /// "2026-11-26" -> "26 Nov 2026"
    var displayDate: String {
        let inF = DateFormatter(); inF.dateFormat = "yyyy-MM-dd"; inF.locale = Locale(identifier: "en_AU")
        guard let d = inF.date(from: date) else { return date }
        let out = DateFormatter(); out.dateFormat = "d MMM yyyy"; out.locale = Locale(identifier: "en_AU")
        return out.string(from: d)
    }
}

/// One vote in Parliament that counts towards a policy.
struct PolicyVote: Codable, Identifiable {
    let date: String
    let title: String
    let house: String
    let number: Int
    let passed: Bool
    let mover: String
    let moverParty: String
    let moverPartyName: String
    /// Time of the vote, "HH:mm" Canberra time (votes since March 2024, when the video archive starts).
    let time: String?
    /// Latest votes only: They Vote For You's plain-text summary, and the policies the vote counts towards.
    var summary: String? = nil
    var policies: [String]? = nil
    /// "aph" for House votes taken from Parliament's own divisions service before They Vote For You has them.
    var source: String? = nil
    /// Latest votes only: what kind of vote it was (see VoteKind) and the bills it was about.
    var kind: String? = nil
    var bills: [VoteBill]? = nil
    /// NSW votes: the Hansard document for that sitting day.
    var hansard: String? = nil
    var id: String { "\(house)-\(date)-\(number)" }
    var isFromAPH: Bool { source == "aph" }

    var party: Party? { Party(rawValue: moverParty) }
    /// "Labor", "Greens", "Australian Democrats", "the Government"…
    var moverPartyLabel: String {
        if moverPartyName == "Government" { return "the Government" }
        if let p = party, p != .OTH, p != .IND { return p.name }
        return moverPartyName
    }
    /// "House", "Senate", "Assembly", "Council".
    var houseShort: String {
        switch house { case "senate": "Senate"; case "assembly": "Assembly"; case "council": "Council"; default: "House" }
    }
    var houseName: String {
        let state = source == "vic" ? "Victorian " : source == "qld" ? "Queensland " : source == "sa" ? "SA " : source == "tas" ? "Tasmanian " : source == "act" ? "ACT " : source == "nt" ? "NT " : "NSW "
        switch house {
        case "senate": return "Senate"
        case "assembly": return state + (source == "sa" || source == "tas" ? "House of Assembly" : "Legislative Assembly")
        case "council": return state + "Legislative Council"
        default: return "House of Representatives"
        }
    }
    var isState: Bool { source == "nsw" || source == "vic" || source == "qld" || source == "sa" || source == "tas" || source == "act" || source == "nt" }
    /// The state parliament this vote was in, for wording ("NSW", "Victorian", "Queensland").
    var stateAdjective: String {
        switch source { case "vic": "Victorian"; case "qld": "Queensland"; case "sa": "South Australian"; case "tas": "Tasmanian"; case "act": "ACT"; case "nt": "NT"; default: "NSW" }
    }

    var url: URL? {
        if source == "nsw", let h = hansard {
            return URL(string: "https://www.parliament.nsw.gov.au/Hansard/Pages/HansardResult.aspx#/docid/'\(h)'")
        }
        if source == "vic" || source == "qld" || source == "tas" || source == "act" || source == "nt", let h = hansard, !h.isEmpty { return URL(string: h) }   // the day's official record
        if source == "sa" {   // the papers' listing pages (their files have no lasting address)
            return URL(string: house == "council" ? "https://www.parliament.sa.gov.au/en/Legislative-Council/Minutes-of-the-Proceedings"
                                                  : "https://www.parliament.sa.gov.au/en/House-of-Assembly/Votes-and-Proceedings")
        }
        return isFromAPH ? URL(string: "https://www.aph.gov.au/Parliamentary_Business/Chamber_documents/HoR/Divisions")
                  : URL(string: "https://theyvoteforyou.org.au/divisions/\(house)/\(date)/\(number)")
    }
    var displayDate: String {
        let inF = DateFormatter(); inF.dateFormat = "yyyy-MM-dd"; inF.locale = Locale(identifier: "en_AU")
        guard let d = inF.date(from: date) else { return date }
        let out = DateFormatter(); out.dateFormat = "d MMM yyyy"; out.locale = Locale(identifier: "en_AU")
        return out.string(from: d)
    }
}

struct MoverCount: Codable, Identifiable {
    let party: String
    let partyName: String
    let count: Int
    var id: String { party + partyName }
    var label: String {
        if partyName == "Government" { return "Government" }
        if let p = Party(rawValue: party), p != .OTH, p != .IND, partyName.isEmpty { return p.shortName }
        return partyName.isEmpty ? (Party(rawValue: party)?.shortName ?? "Other") : partyName
    }
    var color: Color { Party(rawValue: party)?.color ?? Party.OTH.color }
}

struct PartyStance: Codable, Identifiable {
    let party: Party
    /// Set for minor parties grouped under "Other", so each keeps its own name.
    let partyName: String
    let members: Int
    let agreement: Double
    let stance: String
    var id: String { party.rawValue + partyName }
    var displayName: String { partyName.isEmpty ? party.name : partyName }
}


/// Green for "for", red for "against", grey in the middle.
func agreementColor(_ a: Double) -> Color {
    switch a {
    case 60...: .green
    case ..<40: .red
    default: .gray
    }
}

// MARK: - List

struct PoliciesScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @State private var search = ""
    @State private var focusParty: Party?
    @State private var sort: PolicySort = .recent
    @State private var year: Int?
    @Environment(\.horizontalSizeClass) private var sizeClass
    @AppStorage(ReadPolicies.key) private var readRaw = ""
    @AppStorage("policies.hideRead") private var hideRead = false
    /// The policy open in the right-hand column on wide screens.
    @State private var selectedPolicy: Int?
    /// A state vote open in the right-hand column (wide screens).
    @State private var selectedVote: String?
    private static let voteSelection = -2
    /// Which parliament's votes to show, chosen from its tile.
    var parliament: Jurisdiction = .federal
    /// Wide screens: goes back to the parliament tiles (narrow screens use the normal Back button).
    var onBack: (() -> Void)? = nil
    /// Data for the "Latest votes" list of the chosen parliament.
    private var votesData: PolicyData? { parliament == .federal ? data : store.stateVotes(parliament) }

    private var data: PolicyData? { store.policyData }
    private let partyChoices: [Party] = [.ALP, .LIB, .NAT, .LNP, .GRN, .IND, .ONP]

    var body: some View {
        SplitRoot(embedded: embedded) {
            Group {
                if let data {
                    List {
                        if search.isEmpty, let seats = ParliamentSeats.load(parliament, store: store) {
                            Section {
                                if sizeClass == .regular && !embedded {
                                    // Wide screens: the overview fills the right-hand column until a policy is picked.
                                    Button { selectedPolicy = nil } label: {
                                        HStack {
                                            ParliamentSummaryRow(seats: seats)
                                            Spacer(minLength: 0)
                                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(selectedPolicy == nil ? Color.selectedRow : nil)
                                } else {
                                    NavigationLink { ParliamentOverview(seats: seats) } label: { ParliamentSummaryRow(seats: seats) }
                                }
                            }
                        }
                        if parliament != .federal {
                            if search.isEmpty {
                                StateVotesSections(parliament: parliament, data: store.stateVotes(parliament),
                                                   wide: sizeClass == .regular && !embedded, selected: $selectedPolicy)
                            }
                            stateVoteRows
                        }
                        if parliament == .federal, focusParty != nil || year != nil {
                            Section {
                                if let p = focusParty {
                                    Text("How \(p.name) MPs and senators voted on each policy. Green means mostly for, red mostly against.")
                                        .font(.footnote).foregroundStyle(.secondary)
                                }
                                if let y = year {
                                    HStack {
                                        Text("\(filtered(data).count) policies voted on in Parliament in \(String(y))")
                                            .font(.footnote).foregroundStyle(.secondary)
                                        Spacer()
                                        Button("Clear") { year = nil }.font(.footnote)
                                    }
                                }
                            }
                        }
                        if parliament == .federal, search.isEmpty, focusParty == nil, year == nil, let latest = data.latestVotes, let newest = latest.first {
                            Section {
                                let label = LatestVotesRow(count: latest.count, newest: newest, houses: Set(latest.map(\.house)).count)
                                if sizeClass == .regular && !embedded {
                                    Button { selectedPolicy = LatestVotesView.selectionID } label: {
                                        HStack {
                                            label
                                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(selectedPolicy == LatestVotesView.selectionID ? Color.selectedRow : nil)
                                } else {
                                    NavigationLink { LatestVotesView(data: data) } label: { label }
                                }
                            }
                        }
                        if parliament == .federal {
                        Section {
                            ForEach(filtered(data)) { policy in
                                let row = PolicyRow(policy: policy, focusParty: focusParty,
                                                    isRead: ReadPolicies.ids(readRaw).contains(policy.id))
                                if sizeClass == .regular && !embedded {
                                    // Side by side (iPad, unfolded Duo): open it in the right-hand column and mark
                                    // the row in soft grey ourselves; the system's selection is solid blue on iPad.
                                    Button { selectedPolicy = policy.id } label: {
                                        HStack {
                                            row
                                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                                .foregroundStyle(.tertiary)
                                        }
                                        .contentShape(.rect)
                                    }
                                    .buttonStyle(.plain)
                                    .listRowBackground(selectedPolicy == policy.id ? Color.selectedRow : nil)  // nil keeps the default card colour
                                    .accessibilityAddTraits(selectedPolicy == policy.id ? .isSelected : [])
                                } else {
                                    NavigationLink { PolicyDetailView(policy: policy, data: data) } label: { row }
                                }
                            }
                        } header: {
                            Text("Each policy counts votes in both houses, the House of Representatives and the Senate. Bars show how today's MPs and senators voted: green mostly for, red mostly against, grey mixed.")
                                .font(.footnote).textCase(nil)
                        } footer: {
                            Text("Federal Parliament voting records from \(data.source), updated \(data.fetched). Current members only.")
                        }
                        }
                    }
                    // Card style everywhere: on iPad the sidebar style fills the selected row with solid blue.
                    .listStyle(.insetGrouped)
                    .searchable(text: $search, prompt: parliament == .federal ? "Search policies" : "Search votes")
                } else if !store.policiesLoaded {
                    ProgressView("Loading voting records…")
                } else {
                    ContentUnavailableView("No voting records", systemImage: "checklist",
                                           description: Text("Run tools/fetch_tvfy.py, then rebuild the data."))
                }
            }
            .task { await store.refreshPolicies() }
            .refreshable { await store.refreshPolicies() }
            .navigationTitle(parliament.shortLabel)
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: selectedPolicy) { _, p in if p != Self.voteSelection { selectedVote = nil } }
            .onChange(of: focusParty) { _, p in if p == nil && sort == .support { sort = .recent } }
            // Wide enough on big screens (iPhone Duo open, iPad) for the title and both buttons.
            .navigationSplitViewColumnWidth(min: 360, ideal: 400, max: 460)
            .toolbar {
                if let onBack {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onBack) { Image(systemName: "chevron.backward") }
                            .accessibilityLabel("All parliaments")
                    }
                }
                if parliament == .federal {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Sort", selection: $sort) {
                            ForEach(PolicySort.allCases.filter { $0 != .support || focusParty != nil }) { s in
                                Label(s.label(focusParty), systemImage: s.icon).tag(s)
                            }
                        }
                        Picker("Voted in", selection: $year) {
                            Text("Any year").tag(Int?.none)
                            ForEach(years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
                        }
                        .pickerStyle(.menu)
                        Toggle("Hide policies I've read", isOn: $hideRead)
                    } label: {
                        Label(year.map { "Sort · \(String($0))" } ?? "Sort", systemImage: "arrow.up.arrow.down")
                            .labelStyle(.titleAndIcon)
                            .font(.subheadline.weight(.medium))
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Show party", selection: $focusParty) {
                            Text("No party").tag(Party?.none)
                            ForEach(partyChoices) { Text($0.name).tag(Party?.some($0)) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if let p = focusParty { Circle().fill(p.color).frame(width: 9, height: 9) }
                            Text(focusParty?.name ?? "Show party").font(.subheadline.weight(.medium))
                        }
                    }
                }
                }
            }
        } detail: {
            // Right-hand column on wide screens (iPhone Duo open, iPad). Its own stack, so a member's profile
            // opens on top of the policy (with Back) instead of replacing it.
            if let votesData, selectedPolicy == Self.voteSelection, let id = selectedVote,
               let vote = votesData.latestVotes?.first(where: { $0.id == id }), let lists = votesData.divisionVotes?[id] {
                NavigationStack { VoteDetailView(vote: vote, lists: lists, data: votesData, showsBack: false) }
                    .id(id)
            } else if let votesData, selectedPolicy == LatestVotesView.selectionID {
                NavigationStack { LatestVotesView(data: votesData) }
                    .id("\(LatestVotesView.selectionID)-\(parliament.rawValue)")
            } else if let data, let id = selectedPolicy, let policy = data.policies.first(where: { $0.id == id }) {
                NavigationStack { PolicyDetailView(policy: policy, data: data) }
                    .id(id)
            } else if let seats = ParliamentSeats.load(parliament, store: store) {
                NavigationStack { ParliamentOverview(seats: seats, showsTitle: false) }
            } else {
                ContentUnavailableView("Pick a policy", systemImage: "checklist",
                                       description: Text("See how each party and member voted."))
            }
        }
    }

    /// A state parliament's newest votes right in the list (or the ones matching the search), each opening
    /// in the right-hand column on wide screens.
    @ViewBuilder private var stateVoteRows: some View {
        if let data = store.stateVotes(parliament), let all = data.latestVotes, !all.isEmpty {
            let shown = search.isEmpty ? Array(all.prefix(12))
                : Array(all.filter { $0.title.localizedCaseInsensitiveContains(search)
                    || ($0.summary ?? "").localizedCaseInsensitiveContains(search) }.prefix(60))
            Section {
                if shown.isEmpty {
                    Text("No votes match “\(search)”.").foregroundStyle(.secondary)
                }
                ForEach(shown) { vote in
                    let lists = data.divisionVotes?[vote.id]
                    let row = VStack(alignment: .leading, spacing: 2) {
                        Text(vote.displayDate).font(.caption).foregroundStyle(.secondary)
                        LatestVoteRow(vote: vote, lists: lists, all: data.latestVotes)
                    }
                    if let lists {
                        if sizeClass == .regular && !embedded {
                            Button { selectedVote = vote.id; selectedPolicy = Self.voteSelection } label: {
                                HStack {
                                    row
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(selectedVote == vote.id ? Color.selectedRow : nil)
                            .accessibilityAddTraits(selectedVote == vote.id ? .isSelected : [])
                        } else {
                            NavigationLink { VoteDetailView(vote: vote, lists: lists, data: data) } label: { row }
                        }
                    } else {
                        row
                    }
                }
            } header: {
                Text(search.isEmpty ? "Newest votes" : "\(shown.count) \(shown.count == 1 ? "vote" : "votes") matching “\(search)”")
            }
        }
    }

    private func filtered(_ data: PolicyData) -> [Policy] {
        var list = data.policies
        if !search.isEmpty {
            list = list.filter { $0.name.localizedCaseInsensitiveContains(search)
                || $0.description.localizedCaseInsensitiveContains(search) }
        }
        if let p = focusParty {
            list = list.filter { $0.stance(of: p) != nil }
        }
        if let y = year {
            list = list.filter { $0.voteYears?.contains(y) ?? false }
        }
        if hideRead {
            let read = ReadPolicies.ids(readRaw)
            list = list.filter { !read.contains($0.id) }
        }
        switch sort {
        case .recent: list.sort { ($0.lastVote ?? "", $1.name) > ($1.lastVote ?? "", $0.name) }
        case .oldest: list.sort { ($0.firstVote ?? "9999", $0.name) < ($1.firstVote ?? "9999", $1.name) }
        case .alphabetical: list.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .support:
            if let p = focusParty {
                list.sort { ($0.stance(of: p)?.agreement ?? 0) > ($1.stance(of: p)?.agreement ?? 0) }
            }
        }
        return list
    }

    /// Years with at least one policy vote, newest first.
    private var years: [Int] {
        Array(Set((data?.policies ?? []).flatMap { $0.voteYears ?? [] })).sorted(by: >)
    }
}

enum PolicySort: String, CaseIterable, Identifiable {
    case recent, oldest, alphabetical, support
    var id: String { rawValue }
    func label(_ party: Party?) -> String {
        switch self {
        case .recent: "Most recently voted on"
        case .oldest: "Oldest first"
        case .alphabetical: "A to Z"
        case .support: "Most support from \(party?.name ?? "party")"
        }
    }
    var icon: String {
        switch self {
        case .recent: "calendar.badge.clock"
        case .oldest: "calendar"
        case .alphabetical: "textformat"
        case .support: "hand.thumbsup"
        }
    }
}

/// One bar: green = members who mostly voted for, grey = mixed, red = mostly against.
struct SplitBar: View {
    let split: (forCount: Int, mixed: Int, against: Int)

    var body: some View {
        let total = max(split.forCount + split.mixed + split.against, 1)
        let f = Double(split.forCount) / Double(total), m = Double(split.mixed) / Double(total)
        let pct = { (n: Int) in Int((100 * Double(n) / Double(total)).rounded()) }
        VStack(alignment: .leading, spacing: 3) {
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle().fill(.green).frame(width: geo.size.width * f)
                    Rectangle().fill(Color.gray.opacity(0.5)).frame(width: geo.size.width * m)
                    Rectangle().fill(.red)
                }
                .clipShape(.capsule)
            }
            .frame(height: 8)
            // "for" under the left end, "mixed" centred, "against" under the right end of the bar.
            ZStack {
                Text("\(pct(split.forCount))% for").foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if split.mixed > 0 {
                    Text("\(pct(split.mixed))% mixed").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                Text("\(pct(split.against))% against").foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .font(.caption2.weight(.medium).monospacedDigit())
            .lineLimit(1)
        }
        .padding(.top, 2)
        .accessibilityElement()
        .accessibilityLabel("Members of Parliament: \(pct(split.forCount)) percent mostly for, \(pct(split.mixed)) percent mixed, \(pct(split.against)) percent mostly against")
    }
}

private struct PolicyRow: View {
    let policy: Policy
    let focusParty: Party?
    var isRead = false

    /// "Voted on 2011–2021 · last 18 Mar 2021"
    private var voteRange: String {
        let years = policy.voteYears ?? []
        let span = years.isEmpty ? "" : (years.first == years.last ? String(years[0]) : "\(years.first!)–\(years.last!)")
        let inF = DateFormatter(); inF.dateFormat = "yyyy-MM-dd"; inF.locale = Locale(identifier: "en_AU")
        let out = DateFormatter(); out.dateFormat = "d MMM yyyy"; out.locale = Locale(identifier: "en_AU")
        let last = policy.lastVote.flatMap(inF.date(from:)).map(out.string(from:)) ?? ""
        return "Voted on \(span) · last \(last)"
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    if isRead {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).font(.caption)
                            .accessibilityLabel("Read")
                    }
                    Text(policy.name.prefix(1).uppercased() + policy.name.dropFirst())
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isRead ? .secondary : .primary)
                }
                if let last = policy.lastVote, !last.isEmpty {
                    Text(voteRange)
                        .font(.caption2).foregroundStyle(.secondary)
                }
                if let p = focusParty, let s = policy.stance(of: p) {
                    Text(s.stance).font(.caption).foregroundStyle(agreementColor(s.agreement))
                } else {
                    SplitBar(split: policy.split)
                }
            }
            Spacer()
            if let p = focusParty, let s = policy.stance(of: p) {
                Text(inFavourText(s.agreement))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(agreementColor(s.agreement))
            }
        }
    }
}

// MARK: - Detail

struct PolicyDetailView: View {
    let policy: Policy
    let data: PolicyData
    @State private var expanded: Set<String> = []
    @State private var showAllVotes = false
    @State private var showAssistant = false
    @State private var playingVideo: VideoToPlay?
    @AppStorage(ReadPolicies.key) private var readRaw = ""
    private var isRead: Bool { ReadPolicies.ids(readRaw).contains(policy.id) }

    var body: some View {
        List {
            Section {
                // Full name here (the top bar truncates long names).
                Text(title)
                    .font(.title2.bold())
                    .fixedSize(horizontal: false, vertical: true)
                Text("Supporters of this policy believe \(description).")
                    .font(.subheadline)
            }

            Section {
                Button { showAssistant = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                        in: .rect(cornerRadius: 9))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Hear each side").font(.headline).foregroundStyle(.primary)
                            Text("AI explains what each party stood for and why it voted that way")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }

            PolicyVideosSection(policy: policy, playing: $playingVideo)

            Section {
                ForEach(policy.parties) { s in
                    DisclosureGroup(isExpanded: binding(for: s.id)) {
                        ForEach(Array(members(of: s).enumerated()), id: \.offset) { _, row in
                            NavigationLink {
                                MemberProfileView(person: row.person)
                            } label: {
                                MemberRow(person: row.person, agreement: row.agreement)
                            }
                        }
                        if let url = s.party.policiesPage ?? s.party.website, s.partyName.isEmpty {
                            Link(destination: url) {
                                Label("\(s.party.name) policies on its own website", systemImage: "arrow.up.right.square")
                                    .font(.subheadline)
                            }
                        }
                    } label: {
                        PartyStanceRow(stance: s)
                    }
                }
            } header: {
                Text("How each party voted")
            } footer: {
                Text("Tap a party to see its members.")
            }

            if let list = policy.voteList, !list.isEmpty {
                Section {
                    if let movers = policy.movers, !movers.isEmpty {
                        MoversSummary(movers: movers)
                    }
                    ForEach(showAllVotes ? list : Array(list.prefix(5))) { vote in
                        if let lists = data.divisionVotes?[vote.id] {
                            NavigationLink { VoteDetailView(vote: vote, lists: lists, data: data) } label: {
                                PolicyVoteRow(vote: vote, opensLink: false)
                            }
                        } else {
                            PolicyVoteRow(vote: vote)
                        }
                    }
                    if list.count > 5 {
                        Button(showAllVotes ? "Show fewer" : "Show all \(list.count) votes") {
                            withAnimation { showAllVotes.toggle() }
                        }
                        .font(.subheadline)
                    }
                } header: {
                    Text("Who brought these votes")
                } footer: {
                    Text("Who moved each motion, bill or amendment, with their party at the time. Some votes, like procedural ones, don't name anyone. Tap a recent vote to see how every member voted; older ones open on They Vote For You.")
                }
            }

            if let speeches = policy.speeches, !speeches.isEmpty {
                Section {
                    ForEach(speeches) { SpeechRow(speech: $0) }
                } header: {
                    Text("In Parliament")
                } footer: {
                    Text("Short excerpts from Hansard, the official record of Parliament, found by searching for this topic. Tap one to read the full debate on OpenAustralia.")
                }
            }

            Section("What the percentage means") {
                Text("Parliament voted \(policy.divisions) \(policy.divisions == 1 ? "time" : "times") on this policy. The percentage is how often a party's members voted **in favour** of it: 100% means they always backed it, 0% means they always voted against it, and 50% means half and half.")
                    .font(.footnote)
                Text("Votes where a member was absent count halfway, and some key votes count more than others. A party's figure is the average of its members.")
                    .font(.footnote).foregroundStyle(.secondary)
            }

            Section {
                Link(destination: URL(string: "\(data.sourceURL)/policies/\(policy.id)")!) {
                    Label("See the votes on They Vote For You", systemImage: "arrow.up.right.square")
                }
            } footer: {
                Text("Current federal MPs and senators only. Data from \(data.source). Photos from Wikimedia Commons: touch and hold a photo for its credit.")
            }
        }
        .wideScreenMargins()
        .sheet(isPresented: $showAssistant) { PolicyAssistantView(policy: policy) }
        .sheet(item: $playingVideo) { VideoPlayerSheet(item: $0) }
        .navigationTitle(title)
        .toolbar(removing: .title)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { withAnimation { readRaw = ReadPolicies.toggle(policy.id, in: readRaw) } } label: {
                    Label(isRead ? "Read" : "Mark as read", systemImage: isRead ? "checkmark.circle.fill" : "checkmark.circle")
                        .labelStyle(.titleAndIcon)
                }
                .tint(isRead ? .green : nil)
                .accessibilityHint(isRead ? "Marks this policy as not read" : "Marks this policy as read")
            }
        }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var title: String { policy.name.prefix(1).uppercased() + policy.name.dropFirst() }
    /// Without a trailing full stop, so the sentence doesn't end in "..".
    private var description: String {
        var d = policy.description.trimmingCharacters(in: .whitespaces)
        while d.hasSuffix(".") { d.removeLast() }
        return d
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }

    /// Members belonging to this party row, strongest supporters first.
    private func members(of s: PartyStance) -> [(person: PolicyPerson, agreement: Double)] {
        policy.votes.compactMap { v -> (person: PolicyPerson, agreement: Double)? in
            guard v.count == 2, Int(v[0]) < data.people.count else { return nil }
            let p = data.people[Int(v[0])]
            let matches = p.party == s.party && (s.partyName.isEmpty || p.partyName == s.partyName)
            return matches ? (p, v[1]) : nil
        }
        .sorted { ($0.agreement, $1.person.name) > ($1.agreement, $0.person.name) }
    }
}

/// Plain-English summary of a percentage.
func inFavourText(_ a: Double) -> String {
    "\(Int(a.rounded()))% in favour"
}

private struct PartyStanceRow: View {
    let stance: PartyStance
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Circle().fill(stance.party.color).frame(width: 10, height: 10)
                Text(stance.displayName).font(.subheadline.weight(.semibold))
                Text("\(stance.members) \(stance.members == 1 ? "member" : "members")")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            AgreementBar(value: stance.agreement)
            HStack {
                Text(stance.stance).foregroundStyle(agreementColor(stance.agreement))
                Spacer()
                Text(inFavourText(stance.agreement)).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

struct SpeechRow: View {
    let speech: Speech
    var body: some View {
        VStack(alignment: .leading, spacing: 6) { content }
    }

    @ViewBuilder private var content: some View {
        Link(destination: URL(string: speech.url) ?? URL(string: "https://www.openaustralia.org.au")!) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Circle().fill(speech.party.color).frame(width: 8, height: 8)
                    Text(speech.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Spacer()
                    Text(speech.displayDate).font(.caption).foregroundStyle(.secondary)
                }
                Text("\(speech.partyName) · \(speech.role)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("\u{201C}\(speech.excerpt.trimmingCharacters(in: CharacterSet(charactersIn: ". ")))\u{201D}")
                    .font(.footnote).italic().foregroundStyle(.primary)
                    .lineLimit(5)
                HStack(alignment: .top) {
                    if !speech.debate.isEmpty {
                        Label(speech.debate, systemImage: "building.columns")
                            .font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Spacer(minLength: 4)
                    Text("Full debate").font(.caption2.weight(.semibold)).foregroundStyle(.tint)
                    Image(systemName: "arrow.up.right").font(.caption2).foregroundStyle(.tint)
                }
            }
            .padding(.vertical, 3)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.primary)
        .accessibilityHint("Opens the full debate on OpenAustralia")
        // Own button (borderless) so it can be tapped separately from the rest of the row.
        WatchSittingButton(speech: speech)
    }
}

private struct MemberRow: View {
    let person: PolicyPerson
    let agreement: Double
    var body: some View {
        HStack(spacing: 12) {
            MemberAvatar(name: person.name, party: person.party)
            VStack(alignment: .leading, spacing: 1) {
                Text(person.name).font(.subheadline)
                Text(person.house == "senate" ? "Senator for \(person.electorate)" : "Member for \(person.electorate)")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(inFavourText(agreement))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(agreementColor(agreement))
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AgreementBar: View {
    let value: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.gray.opacity(0.15))
                Capsule().fill(agreementColor(value)).frame(width: max(4, geo.size.width * value / 100))
                Rectangle().fill(.secondary).frame(width: 1).offset(x: geo.size.width / 2)
            }
        }
        .frame(height: 6)
    }
}


/// "Moved by: Greens 12 · Labor 5 · Democrats 2" as coloured chips.
private struct MoversSummary: View {
    let movers: [MoverCount]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Moved by").font(.caption).foregroundStyle(.secondary)
            FlowChips(items: movers)
        }
        .padding(.vertical, 2)
    }
}

private struct FlowChips: View {
    let items: [MoverCount]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) { chips }
        }
    }
    @ViewBuilder private var chips: some View {
        ForEach(items.prefix(6)) { m in
            HStack(spacing: 5) {
                Circle().fill(m.color).frame(width: 8, height: 8)
                Text(m.label).lineLimit(1)
                Text("\(m.count)").monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.quaternary.opacity(0.6), in: .capsule)
        }
    }
}

private struct PolicyVoteRow: View {
    let vote: PolicyVote
    /// Off when the row sits inside a link to the in-app Yes/No screen.
    var opensLink = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        if opensLink {
            Button { if let u = vote.url { openURL(u) } } label: { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(vote.title).font(.subheadline).foregroundStyle(.primary).lineLimit(3)
            Text("\(vote.displayDate) · \(vote.houseShort) · \(vote.passed ? "Passed" : "Failed")")
                .font(.caption).foregroundStyle(.secondary)
            if !vote.mover.isEmpty || vote.moverPartyName == "Government" {
                HStack(spacing: 5) {
                    Circle().fill(vote.party?.color ?? Party.OTH.color).frame(width: 7, height: 7)
                    Text(vote.mover.isEmpty ? "Moved by the Government"
                         : "Moved by \(vote.mover)\(vote.moverPartyLabel.isEmpty ? "" : " (\(vote.moverPartyLabel))")")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.primary)
                }
            }
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

extension Color {
    /// Background for the row whose page is open beside the list (iPad, open Duo). Lighter than the card in
    /// dark mode and darker in light mode, so it always stands out instead of sinking into the sidebar.
    static let selectedRow = Color(UIColor { $0.userInterfaceStyle == .dark ? .systemGray2 : .systemGray4 })
}

// MARK: - Parliaments

/// A state or territory parliament: NSW's latest votes, or for the others why there's nothing yet.
private struct StateVotesSections: View {
    let parliament: Jurisdiction
    let data: PolicyData?
    /// Side by side (iPad, unfolded Duo). Passed in, not read here: inside the left-hand column the size
    /// class reads compact, which pushed the votes over the right-hand column where nothing could replace them.
    let wide: Bool
    @Binding var selected: Int?

    private var footer: String {
        if parliament == .sa {
            return "Every recorded vote in the House of Assembly and Legislative Council, from the Parliament of South Australia's official minutes (Votes and Proceedings, and Minutes of the Proceedings). Policy report cards like the federal ones aren't available for state parliaments: nobody tracks state votes by topic the way They Vote For You does federally."
        }
        if parliament == .nt {
            return "Every recorded vote in the Legislative Assembly (the NT's only house of parliament), from its Minutes of Proceedings as kept by the NT Library. Some older minutes are scanned pages whose names can't be read reliably, so a few votes may be missing. Policy report cards like the federal ones aren't available for state and territory parliaments."
        }
        if parliament == .act {
            return "Every recorded vote in the Legislative Assembly (the ACT's only house of parliament), from its Hansard. Most questions are decided on the voices, so recorded votes are fewer than in other parliaments. Policy report cards like the federal ones aren't available for state and territory parliaments."
        }
        if parliament == .tas {
            return "Every recorded vote in the House of Assembly, from its official Votes and Proceedings. Tasmania's Legislative Council isn't included yet. Policy report cards like the federal ones aren't available for state parliaments: nobody tracks state votes by topic the way They Vote For You does federally."
        }
        if parliament == .qld {
            return "Every recorded vote in the Legislative Assembly (Queensland's only house of parliament), from the Queensland Parliament's Record of Proceedings. Policy report cards like the federal ones aren't available for state parliaments: nobody tracks state votes by topic the way They Vote For You does federally."
        }
        let source = parliament == .vic
            ? "from the Parliament of Victoria's official minutes. " + (data?.hasVotesSinceVic2026 == true
                ? "Votes before the 28 November 2026 election are from the parliament elected in 2022"
                : "These are votes of the parliament elected in 2022; none are recorded yet from the one elected in November 2026")
            : "from the NSW Parliament's Hansard"
        return "Every recorded vote in the Legislative Assembly and Legislative Council, \(source). Policy report cards like the federal ones aren't available for state parliaments: nobody tracks state votes by topic the way They Vote For You does federally."
    }

    var body: some View {
        if let data, let latest = data.latestVotes, let newest = latest.first {
            Section {
                let label = LatestVotesRow(count: latest.count, newest: newest,
                                           houses: Set(latest.map(\.house)).count,
                                           title: "Latest votes in \(parliament == .vic ? "Victorian" : parliament == .qld ? "Queensland" : parliament == .sa ? "South Australian" : parliament == .tas ? "Tasmanian" : parliament == .act ? "ACT" : parliament == .nt ? "NT" : parliament.shortLabel) \(parliament == .act || parliament == .nt ? "Assembly" : "Parliament")")
                if wide {
                    Button { selected = LatestVotesView.selectionID } label: {
                        HStack {
                            label
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(selected == LatestVotesView.selectionID ? Color.selectedRow : nil)
                } else {
                    NavigationLink { LatestVotesView(data: data) } label: { label }
                }
            } footer: {
                Text(footer)
            }
        } else {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Not available yet", systemImage: "clock").font(.headline)
                    Text("The \(parliament.label) Parliament doesn't publish its votes in a form the app can read automatically yet, so they can't be shown here. You can read its records on its own website.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 4)
                if let url = parliament.parliamentURL {
                    Link(destination: url) {
                        Label("\(parliament.label) Parliament Hansard", systemImage: "arrow.up.right.square")
                    }
                }
            }
        }
    }
}

extension Jurisdiction {
    /// Where each parliament publishes its debates and votes.
    var parliamentURL: URL? {
        switch self {
        case .federal: URL(string: "https://www.aph.gov.au/Parliamentary_Business/Hansard")
        case .nsw: URL(string: "https://www.parliament.nsw.gov.au/hansard")
        case .vic: URL(string: "https://www.parliament.vic.gov.au/parliamentary-activity/hansard")
        case .qld: URL(string: "https://www.parliament.qld.gov.au/Work-of-the-Assembly/Hansard")
        case .wa: URL(string: "https://www.parliament.wa.gov.au/hansard")
        case .sa: URL(string: "https://hansardsearch.parliament.sa.gov.au")
        case .tas: URL(string: "https://www.parliament.tas.gov.au/hansard")
        case .act: URL(string: "https://www.hansard.act.gov.au")
        case .nt: URL(string: "https://parliament.nt.gov.au/business/hansard")
        }
    }
}
