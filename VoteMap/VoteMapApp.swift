import SwiftUI
import Observation
import BackgroundTasks

@main
struct VoteMapApp: App {
    @State private var store = DataStore()
    @State private var app = AppState()
    @State private var showSplash = true

    var body: some Scene {
        WindowGroup {
            RootView()
                .opensLinksInApp()
                .environment(store)
                .environment(app)
                .overlay {
                    if showSplash { SplashView(isShowing: $showSplash) }
                }
        }
        .backgroundTask(.appRefresh(NSWCountAlerts.identifier)) {
            await NSWCountAlerts.refresh()
        }
    }
}

/// Which jurisdiction and election the user is looking at; shared across tabs.
@MainActor
@Observable
final class AppState {
    var jurisdiction: Jurisdiction = .federal
    /// The open tab; nil is Home. Home's tiles switch tabs through this.
    var selectedTab: AppModule? = nil
    /// A parliament to open in Policies when it next appears (Home's "Who governs" strip sets it).
    var openParliament: Jurisdiction? = nil
    private var selected: [Jurisdiction: String] = [:]

    func electionID(in store: DataStore) -> String? {
        selected[jurisdiction] ?? store.elections(for: jurisdiction).last?.id
    }

    func select(_ id: String) { selected[jurisdiction] = id }
}

struct RootView: View {
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(TabBarLayout.key) private var savedTabs = ""

    /// The election on screen, if it's a live count the app can refresh.
    private var liveID: String? {
        guard scenePhase == .active, let id = app.electionID(in: store), store.isLive(id) else { return nil }
        return id
    }

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.selectedTab) {
            Tab("Home", systemImage: "house", value: AppModule?.none) { HomeScreen() }
            ForEach(TabBarLayout.tabs(savedTabs)) { module in
                Tab(module.tabTitle, systemImage: module.symbol, value: Optional(module)) {
                    module.screen(embedded: false)
                }
            }
        }
        // If the open tab is removed in Customise Tab Bar, go back to Home.
        .onChange(of: savedTabs) {
            if let t = app.selectedTab, !TabBarLayout.tabs(savedTabs).contains(t) { app.selectedTab = nil }
        }
        .task {
            await store.loadLocalData()
            // Home shows economy figures, tax changes and both houses of every parliament, so check for newer
            // data at launch instead of waiting for the Economy or Policies tab (a copy downloaded by an older
            // version can be missing newer sections, like tax changes). Cheap when nothing has changed.
            await store.refreshEconomy()
            await store.refreshPolicies()
        }
        // A new election's live count (one the app doesn't bundle) appears once results are up. Checked at launch
        // and whenever the app comes back to the foreground; does nothing before polls close.
        .task(id: scenePhase) {
            if scenePhase == .active { await store.discoverLiveElections() }
        }
        // While a live count is on screen and the app is in the foreground, refresh it every few minutes.
        // Leaving the election, backgrounding the app, or the count finishing cancels the loop.
        .task(id: liveID) {
            guard let id = liveID else { return }
            while !Task.isCancelled {
                let recent = store.lastLiveFetch[id].map { Date.now.timeIntervalSince($0) < 60 } ?? false
                if !recent { await store.refreshLive(id) }
                let failures = store.liveFailures[id] ?? 0
                try? await Task.sleep(for: failures > 0 ? LiveResults.retryDelay(afterFailures: failures)
                                                        : LiveResults.refreshInterval)
            }
        }
        .overlay(alignment: .top) {
            if let err = store.loadError {
                Text(err).font(.footnote).padding(8)
                    .background(.red.opacity(0.9), in: .rect(cornerRadius: 8))
                    .foregroundStyle(.white).padding()
            }
        }
    }
}

/// Toolbar dropdown for Federal / each state. Scales to any number of jurisdictions.
struct JurisdictionMenu: View {
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app

    var body: some View {
        Menu {
            ForEach(store.availableJurisdictions) { j in
                let live = isCounting(j)
                // Menu rows take a title Text, a subtitle Text and an optional icon.
                Button { app.jurisdiction = j } label: {
                    Text(live ? "\(j.label) · LIVE" : j.label)
                    Text(live ? "Counting now · \(j.nextElection)" : j.nextElection)
                    // Selected gets the tick; otherwise mark a live count.
                    if j == app.jurisdiction {
                        Image(systemName: "checkmark")
                    } else if live {
                        Image(systemName: "dot.radiowaves.left.and.right")
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(app.jurisdiction.label).font(.headline)
                if isCounting(app.jurisdiction) {
                    Text("LIVE")
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.orange, in: .capsule)
                        .foregroundStyle(.white)
                }
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .fixedSize()
        }
        .accessibilityLabel("Election: \(app.jurisdiction.label)\(isCounting(app.jurisdiction) ? ", live count" : "")")
    }

    /// True when this jurisdiction has an election still being counted.
    private func isCounting(_ j: Jurisdiction) -> Bool {
        store.elections(for: j).contains(where: \.isProvisional)
    }
}

/// Shown under the year strip while an election is still being counted.
struct CountingBanner: View {
    @Environment(DataStore.self) private var store
    let election: Election

    var body: some View {
        if election.isProvisional {
            let status = store.liveStatus[election.id] ?? .idle
            HStack(alignment: .top, spacing: 6) {
                Circle().fill(.orange).frame(width: 8, height: 8).padding(.top, 4)
                VStack(alignment: .leading, spacing: 2) {
                    Text(summary).font(.caption.weight(.medium))
                    if case .failed(let why) = status {
                        Text("Couldn't update: \(why) Showing the last results we have; will try again shortly.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if LiveSource.forElection(election.id) != nil {
                    if status == .updating {
                        ProgressView().controlSize(.small).accessibilityLabel("Checking for new results")
                    } else {
                        Button {
                            Task { await store.refreshLive(election.id) }
                        } label: {
                            Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold))
                        }
                        .accessibilityLabel("Refresh results")
                    }
                }
            }
            .padding(.horizontal).padding(.bottom, 6)
        }
    }

    private var summary: String {
        var parts = [election.allVictoriaSeatsCalled ? election.leadingCaption : "Counting in progress: seats show who's leading"]
        if let c = election.counted { parts.append("about \(Int(c.rounded()))% of enrolled voters counted") }
        if let u = Self.shortTime(election.updated) { parts.append("\((election.seats.first?.commission ?? "electoral commission")) update \(u)") }
        return parts.joined(separator: " · ")
    }

    /// "Saturday, 28 November 2026 23:20:16" -> "Sat 28 Nov, 11:20 pm" (falls back to the raw text).
    static func shortTime(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let inFmt = DateFormatter()
        inFmt.locale = Locale(identifier: "en_AU")
        inFmt.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
        guard let date = inFmt.date(from: raw) else { return raw }
        let out = DateFormatter()
        out.locale = Locale(identifier: "en_AU")
        out.dateFormat = "EEE d MMM, h:mm a"
        return out.string(from: date)
    }
}

/// One horizontally scrolling row of election years; scrolls to keep the selected year visible.
struct YearStrip: View {
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app

    var body: some View {
        let list = store.elections(for: app.jurisdiction)
        let selected = app.electionID(in: store)
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(list) { e in
                        let isOn = e.id == selected
                        Button { app.select(e.id) } label: {
                            HStack(spacing: 4) {
                                if e.isProvisional {
                                    Circle().fill(.orange).frame(width: 7, height: 7)
                                }
                                Text(String(e.year))
                            }
                                .font(.subheadline.weight(.semibold).monospacedDigit())
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(isOn ? Color.accentColor : Color.secondary.opacity(0.15), in: .capsule)
                                .foregroundStyle(isOn ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .accessibilityHint(e.isProvisional ? "Counting in progress" : "")
                        .id(e.id)
                    }
                }
                .padding(.horizontal)
            }
            .onAppear { proxy.scrollTo(selected, anchor: .trailing) }
            .onChange(of: selected) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .padding(.vertical, 6)
    }
}
