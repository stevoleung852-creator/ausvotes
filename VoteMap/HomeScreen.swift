import SwiftUI

// MARK: - Sections of the app

/// Each section of the app: a Home tile, and optionally a tab.
enum AppModule: String, CaseIterable, Identifiable, Hashable {
    case map, results, history, policies, economy, parties, watch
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
    @State private var fullScreen: AppModule?
    @State private var customizing = false
    @State private var path: [AppModule] = []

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
                    nextElectionCard
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(visible) { module in
                            // A section that's in the tab bar opens its tab, so it looks exactly the same
                            // (two columns on iPad); other sections open inside Home.
                            Button {
                                if TabBarLayout.tabs(savedTabs).contains(module) {
                                    app.selectedTab = module
                                } else if sizeClass == .regular, [.results, .policies].contains(module) {
                                    // Two-column screens can't sit inside Home's stack; show them full screen.
                                    fullScreen = module
                                } else {
                                    path.append(module)
                                }
                            } label: {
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
            .animation(.snappy, value: visible)
        }
    }

    // MARK: Cards

    /// Shown while an election is being counted.
    @ViewBuilder private var liveCard: some View {
        if let live = store.elections.first(where: \.isProvisional) {
            Button {
                app.jurisdiction = live.jurisdiction
                app.select(live.id)
                if TabBarLayout.tabs(savedTabs).contains(.map) { app.selectedTab = .map } else { path.append(.map) }
            } label: {
                HStack(spacing: 12) {
                    Text("LIVE").font(.caption.weight(.heavy))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.orange, in: .capsule).foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(live.title).font(.headline).foregroundStyle(.primary)
                        Text(liveSubtitle(live)).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .padding()
                .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private func liveSubtitle(_ e: ElectionInfo) -> String {
        var parts = ["Counting in progress"]
        if let c = e.counted { parts.append("about \(Int(c.rounded()))% counted") }
        if let full = store.election(e.id), let lead = full.summary.max(by: { $0.seats < $1.seats }) {
            parts.append("\(lead.party.name) leading \(lead.seats)")
        }
        return parts.joined(separator: " · ")
    }

    /// The soonest fixed-date election coming up.
    @ViewBuilder private var nextElectionCard: some View {
        if let (j, date) = Jurisdiction.upcoming.first {
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now),
                                                       to: Calendar.current.startOfDay(for: date)).day ?? 0
            HStack(spacing: 12) {
                Image(systemName: "calendar").font(.title3).foregroundStyle(.blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next election: \(j.label)").font(.headline)
                    Text("\(date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())) · in \(days) days")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding()
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 20, style: .continuous))
        }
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
        case .policies:
            return "\(store.policyData?.policies.count ?? 0) policies"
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

private struct ModuleTile: View {
    let module: AppModule
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: module.symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(module.color.gradient, in: .rect(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(module.title).font(.headline).foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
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

    var body: some View {
        List {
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
                    withAnimation { savedOrder = ""; savedHidden = ""; load() }
                }
                .disabled(savedOrder.isEmpty && savedHidden.isEmpty)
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
