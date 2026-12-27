import SwiftUI

// MARK: - Sections of the app

/// Each section of the app: a Home tile, and optionally a tab.
enum AppModule: String, CaseIterable, Identifiable, Hashable {
    case map, results, history, policies, economy, parties, watch, taxes, promises, cyber, donations, current
    var id: String { rawValue }

    var title: String {
        switch self {
        case .map: "Map"
        case .results: "Results"
        case .history: "History"
        case .policies: "Policies"
        case .economy: "Economy"
        case .parties: "Parties"
        case .watch: "Watch"
        case .taxes: "Tax changes"
        case .promises: "Promise tracker"
        case .cyber: "Cyber Security"
        case .donations: "Political Donations"
        case .current: "Current Parliament"
        }
    }

    var tabTitle: String {
        switch self {
        case .donations: "Donations"
        case .current: "Parliament"
        default: title
        }
    }

    var symbol: String {
        switch self {
        case .map: "map"
        case .results: "chart.bar.xaxis"
        case .history: "clock.arrow.circlepath"
        case .policies: "checklist"
        case .economy: "chart.line.uptrend.xyaxis"
        case .parties: "flag.2.crossed"
        case .watch: "play.rectangle.fill"
        case .taxes: "building.columns.fill"
        case .promises: "checkmark.seal.fill"
        case .cyber: "lock.shield.fill"
        case .donations: "banknote.fill"
        case .current: "person.3.fill"
        }
    }

    var color: Color {
        switch self {
        case .map: .teal
        case .results: .blue
        case .history: .indigo
        case .policies: .green
        case .economy: .orange
        case .parties: .pink
        case .watch: .red
        case .taxes: .brown
        case .promises: .mint
        case .cyber: Color(hex: 0x007B82)
        case .donations: Color(hex: 0x23754B)
        case .current: Color(hex: 0x444F9D)
        }
    }

    /// The section's screen. `embedded` means it's pushed inside Home's navigation, so it skips its own.
    @MainActor @ViewBuilder
    func screen(embedded: Bool) -> some View {
        switch self {
        case .map: MapScreen(embedded: embedded)
        case .results: ResultsScreen(embedded: embedded)
        case .history: HistoryScreen(embedded: embedded)
        case .policies: ParliamentsScreen(embedded: embedded)
        case .economy: EconomyScreen(embedded: embedded)
        case .parties: PartiesScreen(embedded: embedded)
        case .watch: WatchScreen(embedded: embedded)
        case .taxes: TaxesScreen(embedded: embedded)
        case .promises: PromisesScreen(embedded: embedded)
        case .cyber: CyberSecurityScreen(embedded: embedded)
        case .donations: DonationsScreen(embedded: embedded)
        case .current: CurrentParliamentScreen(embedded: embedded)
        }
    }
}

/// Wraps a screen in its own NavigationStack when it's a tab, or not at all when pushed from Home.
struct StackRoot<Content: View>: View {
    let embedded: Bool
    @ViewBuilder var content: Content
    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }
}

/// List + detail side by side on wide screens when it's a tab; just the list when pushed from Home.
struct SplitRoot<Content: View, Detail: View>: View {
    let embedded: Bool
    @ViewBuilder var content: Content
    @ViewBuilder var detail: Detail
    var body: some View {
        if embedded { content } else { NavigationSplitView { content } detail: { detail } }
    }
}

// MARK: - Saved layout (same approach as Family Hug)

/// Which tiles Home shows and in what order. Stored as comma-separated ids so it survives updates;
/// sections added in a later version appear at the end.
enum HomeLayout {
    static let orderKey = "home.tileOrder"
    static let hiddenKey = "home.hiddenTiles"
    /// The cards above the tiles that can be switched off.
    static let showEconomyKey = "home.showEconomyCard"
    static let showTaxesKey = "home.showTaxCard"

    static func ordered(_ saved: String) -> [AppModule] {
        var seen = Set<AppModule>()
        var list = ids(saved).compactMap(AppModule.init(rawValue:)).filter { seen.insert($0).inserted }
        list += AppModule.allCases.filter { !seen.contains($0) }
        return list
    }
    static func hidden(_ saved: String) -> Set<AppModule> { Set(ids(saved).compactMap(AppModule.init(rawValue:))) }
    static func visible(order: String, hidden: String) -> [AppModule] {
        let h = Self.hidden(hidden)
        return ordered(order).filter { !h.contains($0) }
    }
    static func encode(_ modules: [AppModule]) -> String { modules.map(\.rawValue).joined(separator: ",") }
    static func encode(_ modules: Set<AppModule>) -> String { encode(AppModule.allCases.filter(modules.contains)) }
    static func ids(_ saved: String) -> [String] { saved.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }
}

/// Which sections are tabs after Home, in order.
enum TabBarLayout {
    static let key = "tabs.order"
    /// Up to 4 tabs after Home, so iPhone never hides any behind "More".
    static let maximum = 4
    static let defaults: [AppModule] = [.map, .results, .policies, .economy]

    static func tabs(_ saved: String) -> [AppModule] {
        guard !saved.isEmpty else { return defaults }
        var seen = Set<AppModule>()
        return Array(HomeLayout.ids(saved).compactMap(AppModule.init(rawValue:)).filter { seen.insert($0).inserted }.prefix(maximum))
    }
}

// MARK: - Home

struct HomeScreen: View {
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app
    @AppStorage(HomeLayout.orderKey) private var tileOrder = ""
    @AppStorage(HomeLayout.hiddenKey) private var hiddenTiles = ""
    @AppStorage(TabBarLayout.key) private var savedTabs = ""
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Australia ("") or a state, shared with the Economy page so both show the same place.
    @AppStorage("economy.region") private var econRegion = ""
    @AppStorage(HomeLayout.showEconomyKey) private var showEconomyCard = true
    @AppStorage(HomeLayout.showTaxesKey) private var showTaxCard = true
    @State private var fullScreen: AppModule?
    /// A parliament (seats and votes, and policies federally) opened from "Who governs" on a wide screen.
    @State private var openParliament: Jurisdiction?
    @State private var customizing = false
    @State private var path: [AppModule] = []
    /// Searching federal MPs and senators by name or electorate.
    @State private var memberSearch = ""

    private var visible: [AppModule] { HomeLayout.visible(order: tileOrder, hidden: hiddenTiles) }
    /// Two tiles across on iPhone; three or more when there's room (iPhone Duo open, iPad).
    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 12)]

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                        .font(.subheadline).foregroundStyle(.secondary)
                    liveCard
                    governsStrip
                    HStack(alignment: .top, spacing: 12) {
                        if Jurisdiction.upcoming.first?.0 == .nsw {
                            NavigationLink { NSWGuide() } label: { nextElectionCard }
                                .buttonStyle(.plain)
                        } else {
                            nextElectionCard
                        }
                        latestVoteCard
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    if showEconomyCard { economyGlance }
                    if showTaxCard, let taxes = store.economyData?.taxChanges, !taxes.changes.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            SectionHeader(title: "Tax changes", action: "See all") { open(.taxes) }
                            TaxChangesCard(taxes: taxes, state: econRegion.isEmpty ? nil : econRegion) { open(.taxes) }
                        }
                    }
                    SectionHeader(title: "Explore")
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(visible) { module in
                            // A section that's in the tab bar opens its tab, so it looks exactly the same
                            // (two columns on iPad); other sections open inside Home.
                            Button { open(module) } label: {
                                ModuleTile(module: module, subtitle: subtitle(module))
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Hide from Home", systemImage: "eye.slash") { hide(module) }
                                    .disabled(visible.count <= 1)
                                Button("Customise Home", systemImage: "square.grid.2x2") { customizing = true }
                            }
                        }
                    }
                    Button { customizing = true } label: {
                        Label("Customise Home", systemImage: "square.grid.2x2").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .overlay {
                if !memberSearch.trimmingCharacters(in: .whitespaces).isEmpty {
                    MemberSearchResults(search: memberSearch)
                }
            }
            .searchable(text: $memberSearch, prompt: "Search MPs and senators")
            .navigationTitle("AusVotes")
            .navigationDestination(for: AppModule.self) { $0.screen(embedded: true) }
            .sheet(isPresented: $customizing) {
                NavigationStack {
                    HomeCustomizeView()
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { customizing = false }
                            }
                        }
                }
            }
            .fullScreenCover(item: $fullScreen) { module in
                module.screen(embedded: false)
                    .overlay(alignment: .topTrailing) {
                        Button("Done") { fullScreen = nil }
                            .buttonStyle(.borderedProminent)
                            .padding()
                    }
            }
            .fullScreenCover(item: $openParliament) { j in
                PoliciesScreen(parliament: j, onBack: { openParliament = nil })
            }
            .animation(.snappy, value: visible)
        }
    }

    /// Opens a section: its tab if it has one (so it looks the same), otherwise inside Home.
    private func open(_ module: AppModule) {
        if TabBarLayout.tabs(savedTabs).contains(module) {
            app.selectedTab = module
        } else if sizeClass == .regular, [.results, .policies].contains(module) {
            // Two-column screens can't sit inside Home's stack; show them full screen.
            fullScreen = module
        } else {
            path.append(module)
        }
    }

    // MARK: Cards

    /// While an election is being counted: a big card with the seat bar and the leading parties.
    @ViewBuilder private var liveCard: some View {
        if let live = store.elections.filter(\.isProvisional).max(by: { $0.year < $1.year }), let full = store.election(live.id) {
            // Every party with a seat so far (no one left off for being small); on a phone, the smallest share a cell.
            let all = full.summary.filter { $0.seats > 0 }.sorted { $0.seats > $1.seats }
            let room = sizeClass == .regular ? 7 : 5
            let top = all.count > room ? Array(all.prefix(room - 1)) : all
            let others = all.count > room ? all.dropFirst(room - 1).reduce(0) { $0 + $1.seats } : 0
            Button {
                app.jurisdiction = live.jurisdiction
                app.select(live.id)
                open(.map)
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        Text("LIVE").font(.caption.weight(.heavy))
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(.orange, in: .capsule).foregroundStyle(.white)
                        Text(full.allVictoriaSeatsCalled ? "Awaiting final declarations" :
                             live.counted.map { "About \(Int($0.rounded()))% counted" } ?? "Counting in progress")
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    Text(live.title).font(.title3.bold()).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    SeatsBar(election: full)
                    Text(full.leadingCaption).font(.caption).foregroundStyle(.secondary)
                    if sizeClass == .compact {
                        // Phones: three columns, two rows, so names have room. Past six parties, the smallest share a cell.
                        let cells = all.count > 6 ? Array(all.prefix(5)) : all
                        let rest = all.count > 6 ? all.dropFirst(5).reduce(0) { $0 + $1.seats } : 0
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                            ForEach(Array(cells.enumerated()), id: \.offset) { _, t in
                                SeatCell(color: t.party.color, seats: t.seats, name: t.party.shortName)
                            }
                            if rest > 0 {
                                SeatCell(color: .gray, seats: rest, name: "\(all.count - cells.count) others")
                            }
                        }
                    } else {
                    HStack(spacing: 0) {
                        ForEach(Array(top.enumerated()), id: \.offset) { i, t in
                            if i > 0 { Divider().frame(height: 34) }
                            VStack(spacing: 2) {
                                Text("\(t.seats)").font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
                                HStack(spacing: 4) {
                                    Circle().fill(t.party.color).frame(width: 7, height: 7)
                                    Text(t.party.shortName).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                                }
                                .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        if others > 0 {
                            Divider().frame(height: 34)
                            VStack(spacing: 2) {
                                Text("\(others)").font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
                                Text("+\(all.count - top.count) others").font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .foregroundStyle(.primary)
                    }
                }
                .padding()
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.orange.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(live.title), live. \(full.majorityCaption). \(full.leadingCaption). " + all.map { "\($0.party.name) \($0.seats)" }.joined(separator: ", "))
        }
    }

    /// Who governs each parliament, in a strip you can scroll sideways (like a scores ticker).
    @ViewBuilder private var governsStrip: some View {
        let all = Jurisdiction.allCases.compactMap { ParliamentSeats.load($0, store: store) }
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Who governs", action: "All parliaments") { open(.policies) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(all) { p in
                            if sizeClass == .regular {
                                // Wide screens: the parliament in two columns (votes on the left, seats on the right),
                                // as from its tile in Policies. Two columns can't sit inside Home's stack, so it shows
                                // over Home, and Back comes straight back here.
                                Button { openParliament = p.id } label: { GovernsChip(seats: p) }
                                    .buttonStyle(.plain)
                            } else if p.id == .federal {
                                NavigationLink { PoliciesScreen(embedded: true, parliament: .federal) } label: { GovernsChip(seats: p) }
                                    .buttonStyle(.plain)
                            } else {
                                // A state: its seats and newest votes on one page.
                                NavigationLink { ParliamentOverview(seats: p, showsVotes: true) } label: { GovernsChip(seats: p) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 1)
                }
                .scrollClipDisabled()
            }
        }
    }

    /// The soonest fixed-date election coming up, as a countdown.
    @ViewBuilder private var nextElectionCard: some View {
        if let (j, date) = Jurisdiction.upcoming.first {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now),
                                                       to: Calendar.current.startOfDay(for: date)).day ?? 0
            VStack(alignment: .leading, spacing: 6) {
                Label(j == .nsw ? "NSW election ›" : "Next election", systemImage: "calendar").font(.caption.weight(.semibold)).foregroundStyle(.blue)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(days)").font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                    Text(days == 1 ? "day" : "days").font(.subheadline).foregroundStyle(.secondary)
                }
                Text(j.label).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year()))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    /// The newest recorded vote in any parliament, federal or state (federal wins a tie on the same day).
    private var newestVote: (jurisdiction: Jurisdiction, data: PolicyData, vote: PolicyVote)? {
        var newest: (jurisdiction: Jurisdiction, data: PolicyData, vote: PolicyVote)?
        for j in [Jurisdiction.federal] + Jurisdiction.allCases.filter({ $0 != .federal }) {
            guard let data = j == .federal ? store.policyData : store.stateVotes(j),
                  let vote = data.latestVotes?.first else { continue }   // each list is newest first
            if newest.map({ vote.date > $0.vote.date }) ?? true { newest = (j, data, vote) }
        }
        return newest
    }

    /// The newest recorded vote across every parliament, saying which one it was in.
    @ViewBuilder private var latestVoteCard: some View {
        if let (j, data, vote) = newestVote {
            NavigationLink {
                if let lists = data.divisionVotes?[vote.id] {
                    VoteDetailView(vote: vote, lists: lists, data: data)
                } else {
                    LatestVotesView(data: data)
                }
            } label: {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Latest vote", systemImage: "building.columns").font(.caption.weight(.semibold)).foregroundStyle(.green)
                    Text(vote.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .lineLimit(3).multilineTextAlignment(.leading)
                    // What was voted on: "Passed" on a debate motion doesn't mean the bill in the title passed.
                    if let kind = vote.voteKind {
                        Text(kind.label).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                    Text(vote.passed ? "Passed" : "Didn't pass").font(.caption2.weight(.bold))
                        .foregroundStyle(vote.passed ? .green : .red)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((vote.passed ? Color.green : .red).opacity(0.15), in: .capsule)
                        .fixedSize()
                    Text("\(j == .federal ? "Federal" : j.shortLabel) \(vote.houseShort) · \(vote.displayDate)")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding()
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    /// Headline economy figures (and two crime rates) with the direction on a year earlier, for Australia or
    /// the state picked here or on the Economy page.
    @ViewBuilder private var economyGlance: some View {
        let ids = ["cashRate", "inflation", "unemployment", "wages", "homicide", "carTheft"]
        let national = store.econSeries
        let region = Jurisdiction(rawValue: econRegion).flatMap { $0 == .federal ? nil : $0 }
        let local = region.flatMap { j in store.economyData.map { StateEconomy.series($0, j, national: national) } }
        // In a state: its own figures, plus the cash rate (set nationally). Figures a state doesn't publish drop out.
        let series = ids.compactMap { id in local.map { $0[id] ?? (id == "cashRate" ? national[id] : nil) } ?? national[id] }
        if !national.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: "Economy", action: "See all") { open(.economy) }
                glanceRegionPicker(region)
                Button { open(.economy) } label: {
                    VStack(alignment: .leading, spacing: 12) {
                        LazyVGrid(columns: sizeClass == .regular ? Array(repeating: GridItem(.flexible(), spacing: 0), count: max(series.count, 1))
                                                          : [GridItem(.adaptive(minimum: 140), spacing: 0)], spacing: 14) {
                            ForEach(series) { s in GlanceFigure(series: s) }
                        }
                        if let region {
                            Text("Cash rate is national; inflation is for \(StateEconomy.capital[region] ?? "the capital city").")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .padding()
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// Australia or one state, as small chips.
    private func glanceRegionPicker(_ region: Jurisdiction?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach([Jurisdiction.federal] + Jurisdiction.allCases.filter { $0 != .federal }) { j in
                    let selected = (region ?? .federal) == j
                    Button { withAnimation(.snappy) { econRegion = j == .federal ? "" : j.rawValue } } label: {
                        Text(j == .federal ? "Australia" : j.shortLabel)
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 11).padding(.vertical, 5)
                            .background(selected ? Color.accentColor : Color(.secondarySystemGroupedBackground), in: .capsule)
                            .foregroundStyle(selected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(j == .federal ? "Australia" : j.label)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .scrollClipDisabled()
    }

    // MARK: Tiles

    private func subtitle(_ m: AppModule) -> String {
        switch m {
        case .map:
            return "\(app.jurisdiction.label) by electorate"
        case .results:
            if let e = store.election("fed-2025"), let lead = e.summary.max(by: { $0.seats < $1.seats }) {
                return "Federal 2025: \(lead.party.name) \(lead.seats)"
            }
            return "Seats and votes"
        case .history:
            return "\(store.elections.count) elections since 2006"
        case .taxes:
            return "\(store.economyData?.taxChanges?.changes.count ?? 0) changes"
        case .donations:
            return "Donors and spending"
        case .current:
            return "Seats and changes"
        case .cyber:
            return "Alerts and help"
        case .promises:
            // Only promises the app can check against its figures are shown, so count those.
            let govs = store.economyData?.promiseGovernments ?? (store.economyData?.promises.map { [$0] } ?? [])
            let n = govs.reduce(0) { sum, g in sum + g.promises.filter { PromiseChecker.check($0, store: store, own: g.series ?? [:], ended: g.to) != nil }.count }
            return n == 0 ? "Governments' promises" : "\(n) promises · \(govs.count) \(govs.count == 1 ? "government" : "governments")"
        case .policies:
            // The tile opens every parliament's seats and votes, so say that (the old count was federal
            // policy topics only, which read like a total for all nine).
            return "\(Jurisdiction.allCases.count) parliaments"
        case .economy:
            if let r = store.economyData?.cashRate.latest {
                return "Cash rate \(String(format: "%.2f", r.rate))%"
            }
            return "Rates, migration, insolvencies"
        case .parties:
            return "Official websites"
        case .watch:
            return store.videos.isEmpty ? "Parliament on video" : "\(store.videos.videos.count.formatted()) videos"
        }
    }

    private func hide(_ m: AppModule) {
        var h = HomeLayout.hidden(hiddenTiles)
        h.insert(m)
        hiddenTiles = HomeLayout.encode(h)
    }
}

/// A section title with an optional link on the right ("See all").
private struct SectionHeader: View {
    let title: String
    var action: String? = nil
    var perform: () -> Void = {}

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.bold())
            Spacer()
            if let action {
                Button(action, action: perform).font(.subheadline)
            }
        }
        .padding(.top, 6)
    }
}

/// One parliament in the "Who governs" strip: who governs, then both houses' seat charts side by side
/// (or a note where there's only one house).
private struct GovernsChip: View {
    let seats: ParliamentSeats
    @Environment(DataStore.self) private var store

    var body: some View {
        let g = seats.governmentBloc
        let current = seats.isCounting ? nil : store.chambers[seats.jurisdiction.rawValue]
        let government = seats.government.flatMap { current?.bloc($0) } ?? g.seats
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                // Place and government at the same size; the place in grey so the government stands out.
                Text(seats.jurisdiction.shortLabel).foregroundStyle(.secondary)
                Circle().fill(g.color).frame(width: 7, height: 7)
                Text(seats.isCounting ? "Counting" : g.name).lineLimit(1)
            }
            .font(.subheadline.weight(.semibold))
            HStack(alignment: .top, spacing: 10) {
                house(seats.upper == nil ? "One house" : "Lower",
                      Hemicycle(colors: current?.colors ?? seats.seatColors, majority: seats.majority),
                      "\(government)/\(seats.total)", g.color)
                if let u = seats.upper, let top = u.makeup.first {
                    let counting = u.undecided > 0 && u.composition == nil
                    let chamber = counting ? nil : store.chambers[seats.jurisdiction.rawValue + "U"]
                    let upperSeats = seats.government.flatMap { chamber?.bloc($0) }
                    house("Upper",
                          Hemicycle(colors: chamber?.colors ?? u.seatColors, majority: u.majority),
                          counting ? "counting" : "\(upperSeats ?? top.seats)/\(u.seats)",
                          counting ? Hemicycle.uncalledColor : (upperSeats == nil ? top.color : g.color))
                } else {
                    Text("No upper house")
                        .font(.caption2).foregroundStyle(.tertiary)
                        .frame(width: 64, height: 32)
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }

    /// A house's chart with its biggest party's seats underneath ("● Senate 29/76").
    private func house(_ name: String, _ chart: Hemicycle, _ line: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            chart.frame(width: 64).allowsHitTesting(false)
            HStack(spacing: 3) {
                Circle().fill(color).frame(width: 5, height: 5)
                Text("\(name) \(line)").font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    .lineLimit(1).fixedSize()
            }
        }
    }
}

/// A headline economy figure: latest value and whether it's up or down on a year earlier.
private struct GlanceFigure: View {
    let series: EconSeries

    var body: some View {
        let last = series.points.last
        let target = last.flatMap { Calendar.current.date(byAdding: .day, value: -350, to: $0.date) }
        let then = target.flatMap { t in series.points.last { $0.date <= t } }
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle().fill(series.color).frame(width: 7, height: 7)
                Text(series.chip).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(last.map { series.format($0.value) } ?? "–")
                .font(.system(.title2, design: .rounded).weight(.bold)).monospacedDigit()
                .foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.7)
            if let last, let then {
                let d = last.value - then.value
                let same = series.format(last.value) == series.format(then.value)
                let arrow = same || abs(d) < 0.05 ? "arrow.right" : d > 0 ? "arrow.up.right" : "arrow.down.right"
                Label(same ? "No change on a year ago" : "\(series.format(abs(d)).replacingOccurrences(of: "-", with: "")) on a year ago", systemImage: arrow)
                    .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ModuleTile: View {
    let module: AppModule
    let subtitle: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: module.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(module.color.gradient, in: .rect(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(module.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                // Wraps rather than cutting off with "…" (the tiles in a row stay the same height).
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
        .contentShape(.rect(cornerRadius: 20))
        .accessibilityElement(children: .combine)
    }
}

private struct IconBadge: View {
    let module: AppModule
    var body: some View {
        Image(systemName: module.symbol)
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(module.color.gradient, in: .rect(cornerRadius: 7, style: .continuous))
    }
}

// MARK: - Customise Home

struct HomeCustomizeView: View {
    @AppStorage(HomeLayout.orderKey) private var savedOrder = ""
    @AppStorage(HomeLayout.hiddenKey) private var savedHidden = ""
    @State private var order: [AppModule] = []
    @State private var hidden: Set<AppModule> = []
    /// Switches can't be flipped while rows are draggable, so reordering is its own mode.
    @State private var editMode = EditMode.inactive
    @AppStorage(HomeLayout.showEconomyKey) private var showEconomyCard = true
    @AppStorage(HomeLayout.showTaxesKey) private var showTaxCard = true

    var body: some View {
        List {
            Section {
                Toggle(isOn: $showEconomyCard) {
                    Label("Economy at a glance", systemImage: "chart.line.uptrend.xyaxis")
                }
                Toggle(isOn: $showTaxCard) {
                    Label("Tax changes", systemImage: "building.columns")
                }
            } header: {
                Text("Cards on Home")
            } footer: {
                Text("The live count, Who governs and the next election always show.")
            }
            Section {
                ForEach(order) { module in
                    if editMode.isEditing {
                        Label { Text(module.title).foregroundStyle(hidden.contains(module) ? .secondary : .primary) }
                              icon: { IconBadge(module: module).opacity(hidden.contains(module) ? 0.4 : 1) }
                    } else {
                        Toggle(isOn: binding(module)) {
                            Label { Text(module.title) } icon: { IconBadge(module: module) }
                        }
                    }
                }
                .onMove(perform: editMode.isEditing ? { order.move(fromOffsets: $0, toOffset: $1); savedOrder = HomeLayout.encode(order) } : nil)
            } header: {
                Text("Tiles on Home")
            } footer: {
                Text(editMode.isEditing ? "Drag the handles to change the order, then tap Done Reordering."
                                        : "Switch off what you don't use. Tabs at the bottom of the screen are set separately.")
            }

            Section {
                NavigationLink {
                    TabBarCustomizeView()
                } label: {
                    Label("Customise Tab Bar", systemImage: "dock.rectangle")
                }
            } footer: {
                Text("Choose which sections are tabs at the bottom of the screen.")
            }

            Section {
                Button(editMode.isEditing ? "Done Reordering" : "Reorder Tiles",
                       systemImage: editMode.isEditing ? "checkmark" : "arrow.up.arrow.down") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                }
                Button("Show All and Reset Order", systemImage: "arrow.counterclockwise") {
                    withAnimation { savedOrder = ""; savedHidden = ""; showEconomyCard = true; showTaxCard = true; load() }
                }
                .disabled(savedOrder.isEmpty && savedHidden.isEmpty && showEconomyCard && showTaxCard)
            }
        }
        .environment(\.editMode, $editMode)
        .navigationTitle("Customise Home")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private func load() {
        order = HomeLayout.ordered(savedOrder)
        hidden = HomeLayout.hidden(savedHidden)
    }

    private func binding(_ m: AppModule) -> Binding<Bool> {
        Binding(get: { !hidden.contains(m) }, set: { on in
            // Keep at least one tile so Home is never empty.
            if on { hidden.remove(m) } else if hidden.count < AppModule.allCases.count - 1 { hidden.insert(m) }
            savedHidden = HomeLayout.encode(hidden)
        })
    }
}

// MARK: - Customise Tab Bar

struct TabBarCustomizeView: View {
    @AppStorage(TabBarLayout.key) private var saved = ""
    @State private var tabs: [AppModule] = []

    private var others: [AppModule] { AppModule.allCases.filter { !tabs.contains($0) } }
    private var isFull: Bool { tabs.count >= TabBarLayout.maximum }

    var body: some View {
        List {
            Section {
                Label {
                    Text("Home")
                } icon: {
                    Image(systemName: "house.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(Color.blue.gradient, in: .rect(cornerRadius: 7))
                }
                .foregroundStyle(.secondary)
                .moveDisabled(true)
                ForEach(tabs) { tab in
                    HStack(spacing: 12) {
                        Button {
                            withAnimation { tabs.removeAll { $0 == tab }; save() }
                        } label: {
                            Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.white, .red)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(tab.title)")
                        Label { Text(tab.title) } icon: { IconBadge(module: tab) }
                    }
                }
                .onMove { tabs.move(fromOffsets: $0, toOffset: $1); save() }
            } header: {
                Text("In the Tab Bar")
            } footer: {
                Text("Home is always first. Drag the handles to reorder. Up to \(TabBarLayout.maximum) tabs after Home.")
            }

            Section {
                ForEach(others) { tab in
                    Button {
                        withAnimation { tabs.append(tab); save() }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus.circle.fill").font(.title3)
                                .foregroundStyle(isFull ? Color.secondary : Color.green)
                            Label { Text(tab.title).foregroundStyle(.primary) } icon: { IconBadge(module: tab) }
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isFull)
                }
            } header: {
                Text("More Tabs")
            } footer: {
                Text(isFull ? "Remove a tab above to add another." : "Sections not in the tab bar are always on Home.")
            }

            Section {
                Button("Reset to Default", systemImage: "arrow.counterclockwise") {
                    withAnimation { saved = ""; tabs = TabBarLayout.tabs("") }
                }
                .disabled(saved.isEmpty)
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Customise Tab Bar")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { tabs = TabBarLayout.tabs(saved) }
    }

    private func save() { saved = HomeLayout.encode(tabs) }
}


/// One party's seats on the live card, on one line: "● 51 Liberal".
private struct SeatCell: View {
    let color: Color
    let seats: Int
    let name: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text("\(seats)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
            Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
