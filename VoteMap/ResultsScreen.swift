import SwiftUI

struct ResultsScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app
    @State private var search = ""
    @State private var regionFilter = "All"
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// What's open in the right-hand column on wide screens: a seat's name, or "leaders".
    @State private var picked: String?
    /// Lower house (0) or upper house (1), where the election has an upper house count.
    @State private var house = 0
    private var sideBySide: Bool { sizeClass == .regular && !embedded }

    var body: some View {
        let election = app.electionID(in: store).flatMap(store.election)
        SplitRoot(embedded: embedded) {
            List {
                let leaders = store.leaders(of: app.jurisdiction)
                // While searching, show only the matching electorates.
                if search.isEmpty, let election, let shown = leaders.after(election: election.id, date: election.date, provisional: election.isProvisional) {
                    let now = leaders.last(where: \.isCurrent)
                    let isLatest = election.isProvisional || shown == now
                    Section {
                        pickable("leaders") {
                            leadersList
                        } label: {
                            CurrentLeaderRow(jurisdiction: app.jurisdiction, leader: shown,
                                             context: isLatest ? nil : "after the \(String(election.year)) election",
                                             now: isLatest ? nil : now)
                        }
                    }
                }
                let council = election.flatMap { store.councils[$0.id] }.flatMap { $0.regions.isEmpty ? nil : $0 }
                // Above the house tabs: it explains both houses, so it belongs to neither tab.
                if let election, search.isEmpty {
                    Section {
                        VotingGuideButton(jurisdiction: election.jurisdiction)
                        // The election's debates, in one row next to the guide (all debates are also in Watch).
                        let debates = store.debates(for: election.id)
                        if !debates.isEmpty {
                            pickable("debates") { ElectionDebatesView(debates: debates, title: "\(String(election.year)) debates") } label: {
                                HStack {
                                    Image(systemName: "play.rectangle.fill").foregroundStyle(.red)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(debates.count == 1 ? debates[0].title : "Leaders' debates").font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                        Text(debates.count == 1 ? "\(debates[0].contentsLabel) · \(debates[0].host)"
                                             : "\(debates.count) debates · " + debates.sorted { $0.date < $1.date }.map(\.host).joined(separator: ", "))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                }
                            }
                        }
                    }
                }
                if let election, let council, search.isEmpty {
                    Section {
                        Picker("House", selection: $house) {
                            Text(VotingGuide.for(election.jurisdiction).lower.name).tag(0)
                            Text(council.house).tag(1)
                        }
                        .pickerStyle(.segmented)
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                    } footer: {
                        Text(house == 0 ? "Lower house: where government is formed."
                             : "Upper house: reviews laws, elected " + (council.house == "Senate" ? "by state and territory." : council.regions.count > 1 ? "by region." : "across the whole state."))
                    }
                }
                if let election, let council, house == 1, search.isEmpty {
                    UpperHouseSummary(council: council)
                    Section(council.regions.count > 1 ? council.regionWord : "Votes by group") {
                        ForEach(council.regions) { r in
                            pickable("region:" + r.name) {
                                UpperHouseRegionView(region: r, house: council.house, council: council)
                            } label: {
                                UpperHouseRegionRow(region: r)
                            }
                        }
                    }
                }
                if let election, search.isEmpty, house == 0 || council == nil {
                    Section(election.isProvisional ? (election.allVictoriaSeatsCalled ? "Seats called" : "Seats leading (count in progress)") : "Seats won") {
                        // One row with tight lines (no list dividers) so the card stays short.
                        VStack(alignment: .leading, spacing: 7) {
                        SeatsBar(election: election).padding(.bottom, 4)
                        ForEach(election.summary.filter { $0.seats > 0 || $0.pct >= 1 }) { t in
                            HStack {
                                Circle().fill(t.party.color).frame(width: 8, height: 8)
                                Text(t.party.name)
                                Spacer()
                                Text(seatText(t, in: election)).monospacedDigit().frame(minWidth: 70, alignment: .trailing)
                                Text("\(t.pct, specifier: "%.1f")%").monospacedDigit()
                                    .foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                            }
                            .font(.subheadline)
                        }
                        let doubt = election.seats.filter(\.isInDoubt).count
                        let close = election.seats.filter(\.isTooClose).count
                        ForEach([("In doubt", doubt, Color.gray), ("Too close", close, MapScreen.tooCloseColor)], id: \.0) { label, n, color in
                            if n > 0 {
                                HStack {
                                    Circle().fill(color).frame(width: 8, height: 8)
                                    Text(label)
                                    Spacer()
                                    Text("\(n) \(n == 1 ? "seat" : "seats")").monospacedDigit().frame(minWidth: 70, alignment: .trailing)
                                    Text("").frame(width: 56)
                                }
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            }
                        }
                        Text("Percentages are first-preference vote share.").font(.caption).foregroundStyle(.secondary)
                            .padding(.top, 2)
                        if election.isProvisional {
                            if election.allVictoriaSeatsCalled {
                                Text("The VEC has declared \(election.declaredSeatCount) of \(election.seatCount) seats. Other calls are provisional.")
                                    .font(.caption).foregroundStyle(.secondary)
                                if election.seats.contains(where: { $0.abcProjection == true }) {
                                    Text("Ripon uses the ABC projection while the VEC withholds preference totals.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                Text("Seats are leading until the \(election.seats.first?.commission ?? "electoral commission") declares them. They're called from its count; news sites may call more seats sooner by predicting preferences.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        // The latest election: ABC News' results, which match these seat calls.
                        if store.elections(for: election.jurisdiction).last?.id == election.id, let abc = election.abcResultsURL {
                            Link(destination: abc) {
                                Label("ABC News lower house results", systemImage: "arrow.up.right.square").font(.subheadline)
                            }
                            .padding(.top, 2)
                        }
                        }
                        .padding(.vertical, 4)
                    }
                }
                if let election, house == 0 || council == nil || !search.isEmpty {
                    let matches = filteredSeats(election)
                    Section(search.isEmpty ? "\(app.jurisdiction.seatWord.capitalized)s"
                                           : "\(matches.count) \(matches.count == 1 ? "match" : "matches") for “\(search)”") {
                        if election.jurisdiction == .federal {
                            Picker("State", selection: $regionFilter) {
                                ForEach(["All"] + regions(election), id: \.self) { Text($0) }
                            }
                        }
                        if matches.isEmpty {
                            Text("No \(app.jurisdiction.seatWord)s or candidates match “\(search)”.").foregroundStyle(.secondary)
                        }
                        ForEach(matches) { seat in
                            pickable(seat.name) {
                                SeatDetailView(seat: seat, election: election)
                            } label: {
                                SeatRow(seat: seat, candidate: matchedCandidate(seat))
                            }
                        }
                    }
                }
            }
            // Card style everywhere: on iPad the sidebar style fills the selected row with solid blue.
            .listStyle(.insetGrouped)
            .searchable(text: $search, prompt: "Search \(app.jurisdiction.seatWord) or candidate")
            .refreshable {
                if let id = election?.id, store.isLive(id) { await store.refreshLive(id) }
            }
            .safeAreaInset(edge: .top) {
                VStack(spacing: 0) {
                    YearStrip()
                    if let election { CountingBanner(election: election) }
                }
                .background(.bar)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { JurisdictionMenu() } }
            .onChange(of: app.jurisdiction) { regionFilter = "All"; picked = nil }
            .onChange(of: election?.id) { if picked != "leaders" { picked = nil } }   // debates belong to one election too
            .navigationSplitViewColumnWidth(min: 360, ideal: 400, max: 460)
        } detail: {
            // Right-hand column on wide screens (iPhone Duo open, iPad).
            if picked == "leaders" {
                NavigationStack { leadersList }
            } else if picked == "debates", let election {
                NavigationStack { ElectionDebatesView(debates: store.debates(for: election.id), title: "\(String(election.year)) debates") }
                    .id("debates-" + election.id)
            } else if let id = picked, id.hasPrefix("region:"), let council = election.flatMap({ store.councils[$0.id] }),
                      let region = council.regions.first(where: { "region:" + $0.name == id }) {
                NavigationStack { UpperHouseRegionView(region: region, house: council.house, council: council) }.id(id)
            } else if let election, let name = picked, let seat = election.seats.first(where: { $0.name == name }) {
                NavigationStack { SeatDetailView(seat: seat, election: election) }.id("\(election.id)-\(name)")
            } else {
                ContentUnavailableView("Pick an electorate", systemImage: "list.bullet.rectangle",
                                       description: Text("Candidates, preferences and history appear here."))
            }
        }
    }

    private var leadersList: some View {
        List { LeadersSection(jurisdiction: app.jurisdiction, leaders: store.leaders(of: app.jurisdiction)) }
            .navigationTitle(app.jurisdiction.leaderTitlePlural)
            .navigationBarTitleDisplayMode(.inline)
    }

    /// Side by side: a row that opens in the right-hand column, marked in soft grey (the system's selection is
    /// solid blue on iPad). Otherwise an ordinary link that pushes.
    @ViewBuilder
    private func pickable<D: View, L: View>(_ id: String, @ViewBuilder destination: () -> D, @ViewBuilder label: () -> L) -> some View {
        if sideBySide {
            Button { picked = id } label: {
                HStack {
                    label()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .listRowBackground(picked == id ? Color.selectedRow : nil)  // nil keeps the default card colour
            .accessibilityAddTraits(picked == id ? .isSelected : [])
        } else {
            NavigationLink { destination() } label: { label() }
        }
    }

    /// A candidate (not the winner or leader) whose name matches the search, so searching for anyone who
    /// stood finds their seat.
    private func matchedCandidate(_ s: Seat) -> Candidate? {
        guard !search.isEmpty, !s.name.localizedCaseInsensitiveContains(search),
              !(s.winner?.name.localizedCaseInsensitiveContains(search) ?? false) else { return nil }
        return (s.candidates + s.tcp).first { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private func regions(_ e: Election) -> [String] {
        Array(Set(e.seats.map(\.region))).sorted()
    }

    /// "12 seats" after the count; while counting, "12 leading", "12 won" or "5 won · 7 leading".
    private func seatText(_ t: PartyTotal, in e: Election) -> String {
        guard e.isProvisional, !e.allVictoriaSeatsCalled, t.seats > 0 else { return "\(t.seats) \(t.seats == 1 ? "seat" : "seats")" }
        let won = e.declaredSeats(t.party)
        if won == 0 { return "\(t.seats) leading" }
        if won >= t.seats { return "\(t.seats) won" }
        return "\(won) won · \(t.seats - won) leading"
    }

    private func filteredSeats(_ e: Election) -> [Seat] {
        e.seats.filter { s in
            (regionFilter == "All" || s.region == regionFilter) &&
            (search.isEmpty || s.name.localizedCaseInsensitiveContains(search) ||
             (s.winner?.name.localizedCaseInsensitiveContains(search) ?? false) ||
             matchedCandidate(s) != nil)
        }
    }
}

struct SeatRow: View {
    let seat: Seat
    /// While searching: a candidate other than the leader whose name matched, shown under the seat.
    var candidate: Candidate? = nil
    var body: some View {
        HStack {
            RoundedRectangle(cornerRadius: 3).fill(seat.isTooClose ? MapScreen.tooCloseColor : seat.winner?.party.color ?? .gray)
                .frame(width: 6, height: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(seat.name).font(.subheadline.weight(.semibold))
                Group {
                    if seat.isTooClose, seat.tcpIsWrongPair {
                        Text("Too close · \(seat.candidates.prefix(2).map { $0.party.shortName }.joined(separator: " v ")) on first preferences")
                    } else if seat.isTooClose, let a = seat.tcp.first {
                        Text("Too close · \(a.party.shortName) ahead by \(a.pct - 50, specifier: "%.1f") pts")
                    } else if seat.isInDoubt, seat.tcp.count >= 3 {
                        Text("In doubt · three-way: \(seat.tcp.map { $0.party.shortName }.joined(separator: " v "))")
                    } else if seat.isInDoubt {
                        Text("In doubt · \(seat.candidates.prefix(2).map { $0.party.shortName }.joined(separator: " v ")) on first preferences")
                    } else if seat.abcProjection == true {
                        Text("\(seat.winner?.name ?? "—") · \(seat.winner?.partyName ?? "") · ABC projection")
                    } else {
                        Text("\(seat.winner?.name ?? "—") · \(seat.winner?.partyName ?? "")\(seat.isLeadOnly ? " · leading" : "")")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                if let c = candidate {
                    HStack(spacing: 5) {
                        Circle().fill(c.party.color).frame(width: 7, height: 7)
                        Text("\(c.name) · \(c.party == .OTH || c.party == .IND ? c.partyName : c.party.shortName) · \(c.pct, specifier: "%.1f")%")
                    }
                    .font(.caption.weight(.medium)).lineLimit(1)
                }
            }
            Spacer()
            // Not when the VEC's count is against someone outside the top two (data built before that rule).
            if let m = seat.margin, !seat.tcpIsWrongPair {
                Text("+\(m, specifier: "%.1f")").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
    }
}

/// Horizontal bar of every seat, grouped by party, with a majority marker.
struct SeatsBar: View {
    let election: Election
    var body: some View {
        let won = election.summary.filter { $0.seats > 0 }.sorted { order($0.party) < order($1.party) }
        let total = max(election.seatCount, 1)
        let doubt = election.seats.filter(\.isInDoubt).count
        let close = election.seats.filter(\.isTooClose).count
        // Seats not yet called sit between the crossbench and the Coalition, so whoever's block
        // crosses the middle line has a majority.
        let left = won.filter { order($0.party) < order(.CLP) }, right = won.filter { order($0.party) >= order(.CLP) }
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let w = { (n: Int) in max(geo.size.width * Double(n) / Double(total) - 1, 1) }
                HStack(spacing: 1) {
                    ForEach(left) { t in t.party.color.frame(width: w(t.seats)) }
                    if doubt > 0 { Color.gray.frame(width: w(doubt)) }
                    if close > 0 { MapScreen.tooCloseColor.frame(width: w(close)) }
                    ForEach(right) { t in t.party.color.frame(width: w(t.seats)) }
                }
                .clipShape(.rect(cornerRadius: 4))
                .overlay {
                    Rectangle().fill(.primary).frame(width: 2, height: 30)
                }
            }
            .frame(height: 22)
            Text(election.majorityCaption).font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
    }

    /// Left-to-right: Labor, Greens, crossbench, Coalition.
    private func order(_ p: Party) -> Int {
        [.ALP, .GRN, .IND, .JLN, .KAP, .CA, .SFF, .ONP, .UAP, .OTH, .CLP, .NAT, .LNP, .LIB].firstIndex(of: p) ?? 99
    }
}
