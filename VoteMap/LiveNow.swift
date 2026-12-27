import SwiftUI
import WebKit

@MainActor @Observable
final class BroadcastBoard {
    private var reports: [Jurisdiction: (time: Date, status: ChamberGuide.Report)] = [:]
    private var snapshot: ChamberBroadcast.Snapshot?
    private(set) var checked: Date?
    private(set) var checking = false

    func rows(at now: Date) -> [ChamberBroadcast] {
        let streams = snapshot?.current(at: now) ?? []
        return ChamberBroadcast.directory.compactMap { entry in
            var row = entry
            if let stream = streams.first(where: { $0.place == row.place && $0.chamber == row.chamber }) {
                row.stream = stream
                row.status = .live
            } else if row.chamber == .federation {
                // This secondary debating chamber has no separate entry on the APH calendar.
                return nil
            } else if let report = reports[row.place], (-30...180).contains(now.timeIntervalSince(report.time)),
                      ChamberGuide.calendar(row.place).isDate(report.time, inSameDayAs: now) {
                row.status = report.status[row.chamber] ?? .unknown
            } else {
                row.status = checking || checked == nil ? .checking : .unknown
            }
            return row
        }
    }

    func refresh() async {
        guard !checking, !Task.isCancelled else { return }
        checking = true
        defer { checking = false }
        let now = Date()
        enum Source: Sendable {
            case chamber(Jurisdiction, ChamberGuide.Report)
            case video(ChamberBroadcast.Snapshot?)
        }
        // A slow or unavailable parliament must not delay the other eight.
        await withTaskGroup(of: Source.self) { group in
            group.addTask { .video(await BroadcastService.snapshot(base: RemoteData.baseURL)) }
            for j in Jurisdiction.allCases {
                group.addTask { .chamber(j, await BroadcastService.check(j, now: now)) }
            }
            for await source in group {
                guard !Task.isCancelled else { return }
                switch source {
                case .video(let latest): snapshot = latest
                case .chamber(let place, let report): reports[place] = (now, report)
                }
            }
        }
        guard !Task.isCancelled else { return }
        checked = now
    }

    func monitor() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(for: .seconds(120))
        }
    }
}

struct LiveNowSection: View {
    let board: BroadcastBoard
    @State private var showAll = false
    @State private var playing: ChamberBroadcast?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { context in
            let rows = board.rows(at: context.date)
            let live = rows.filter { $0.status == .live }
            let today = rows.filter { $0.status == .today }
            let missing = Set(rows.filter { $0.status == .unknown }.map(\.place)).count
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .foregroundStyle(live.isEmpty ? Color.accentColor : .red)
                    Text("Live Now").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Button { showAll = true } label: {
                        HStack(spacing: 4) {
                            Text("All parliaments").font(.subheadline)
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }.frame(minHeight: 40)
                    }
                    .accessibilityIdentifier("live.directory")
                }
                if live.isEmpty {
                    Text(message(rows, missing: missing))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if !live.isEmpty || !today.isEmpty {
                    VStack(spacing: 0) {
                        let visible = live + Array(today.prefix(max(0, 3 - live.count)))
                        ForEach(visible) { row in
                            if row.id != visible.first?.id { Divider().padding(.leading, 14) }
                            ChamberButton(row: row, compact: true, playing: $playing)
                                .padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        if visible.count < live.count + today.count {
                            Divider()
                            Button("More sittings today (\(live.count + today.count - visible.count))") {
                                showAll = true
                            }.font(.subheadline).padding(12)
                        }
                    }
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                }
            }
            .padding(.horizontal)
        }
        .sheet(isPresented: $showAll) { ChamberDirectory(board: board) }
        .sheet(item: $playing) { LiveStreamSheet(row: $0) }
    }

    private func message(_ rows: [ChamberBroadcast], missing: Int) -> String {
        if rows.contains(where: { $0.status == .checking }) { return "Checking chamber broadcasts…" }
        if missing == Jurisdiction.allCases.count { return "Can’t check broadcasts. Open a parliament’s player or pull down to retry." }
        if missing > 0 { return "No live broadcasts confirmed. Some statuses are unavailable." }
        return "No live chamber broadcasts confirmed."
    }
}

private struct ChamberDirectory: View {
    let board: BroadcastBoard
    @Environment(\.dismiss) private var dismiss
    @State private var playing: ChamberBroadcast?
    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 20)) { context in
                let rows = board.rows(at: context.date)
                List {
                    Section {
                        Text("Live means the parliament reports a broadcast or active proceedings. Sitting today follows the local calendar and can include breaks. Tap a chamber for its official player.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let checked = board.checked {
                            Label("Last check \(checked.formatted(date: .omitted, time: .shortened))", systemImage: "clock")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    forPlace(rows)
                    Section {
                        Text("Status refreshes every two minutes while Watch is open. YouTube updates can take longer. SA and NT show scheduled sittings only. Some services ask you to choose a chamber or accept viewing terms.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .refreshable { await board.refresh() }
            }
            .navigationTitle("All parliaments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { Task { await board.refresh() } } label: {
                        if board.checking { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    }
                    .accessibilityLabel("Refresh broadcasts").disabled(board.checking)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sheet(item: $playing) { LiveStreamSheet(row: $0) }
    }

    private func forPlace(_ rows: [ChamberBroadcast]) -> some View {
        ForEach(Jurisdiction.allCases) { place in
            Section(place.label) {
                ForEach(rows.filter { $0.place == place }) { row in
                    ChamberButton(row: row, compact: false, playing: $playing)
                }
            }
        }
    }
}

private struct ChamberButton: View {
    let row: ChamberBroadcast
    let compact: Bool
    @Binding var playing: ChamberBroadcast?

    var body: some View {
        Group {
            if row.place != .federal || row.stream?.embed == true {
                Button { playing = row } label: { content }
            } else {
                Link(destination: row.playerURL) { content }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("live." + row.id)
        .accessibilityHint("Opens the official broadcast in AusVotes")
    }

    private var content: some View {
        HStack(spacing: 12) {
            let live = row.status == .live
            if compact {
                Image(systemName: "play.circle.fill")
                    .font(.title).foregroundStyle(live ? Color.red : Color.accentColor)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(compact ? "\(row.place.shortLabel) · \(row.name)" : row.name)
                    .font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Label(row.status.label, systemImage: live ? "dot.radiowaves.left.and.right" :
                        row.status == .today ? "calendar" : "circle")
                    .font(.caption.weight(live ? .bold : .regular))
                    .foregroundStyle(live ? .red : row.status == .today ? Color.accentColor : Color.secondary)
            }
            Spacer(minLength: 2)
            Image(systemName: compact ? "chevron.right" : "play.circle")
                .font(compact ? .caption.bold() : .title2)
                .foregroundStyle(compact ? Color.secondary : Color.accentColor)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private extension ChamberBroadcast {
    var playerURL: URL {
        if let id = stream?.video, let watch = URL(string: "https://www.youtube.com/watch?v=" + id) { return watch }
        return url
    }
}

private struct LiveStreamSheet: View {
    let row: ChamberBroadcast
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false
    var body: some View {
        NavigationStack {
            if row.place == .federal {
                federal
            } else {
                ChamberPage(row: row)
            }
        }
    }

    private var federal: some View {
        ScrollView {
            if let video = row.stream?.video, !failed {
                YouTubePlayer(id: video, start: nil) { failed = true }
                    .aspectRatio(16 / 9, contentMode: .fit)
            } else {
                ContentUnavailableView("Stream unavailable", systemImage: "tv.slash")
            }
            VStack(alignment: .leading, spacing: 14) {
                Text(row.name).font(.title2.bold())
                Text("Australian Parliament House").foregroundStyle(.secondary)
                Link("Watch on YouTube", destination: row.playerURL)
                Link("All federal streams", destination: row.url)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .navigationTitle("Federal Parliament")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

/// Display the parliament's own site. Leave all sign-in, consent and playback
/// decisions to the viewer, with an independent in-app Safari option.
private struct ChamberPage: View {
    let row: ChamberBroadcast
    @Environment(\.dismiss) private var dismiss
    @State private var state = PlayerPage.State.loading
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            if state == .failed {
                ContentUnavailableView {
                    Label("Couldn’t load the player", systemImage: "tv.slash")
                } description: {
                    Text("The broadcast may be offline. Try again or use the official page.")
                } actions: {
                    Button("Try again") { state = .loading; attempt += 1 }
                }
            } else {
                if state == .loading { ProgressView().padding(.vertical, 8) }
                PlayerPage(row: row, state: $state).id(attempt)
            }
            Divider()
            Link(destination: row.url) {
                Label("Open official page", systemImage: "safari").font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
        }
        .navigationTitle("\(row.place.shortLabel) · \(row.name)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

private struct PlayerPage: UIViewRepresentable {
    enum State { case loading, ready, failed }
    let row: ChamberBroadcast
    @Binding var state: State

    func makeCoordinator() -> Coordinator { Coordinator(row, $state) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.allowsInlineMediaPlayback = true
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: row.url, timeoutInterval: 25))
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}

    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.pauseAllMediaPlayback()
        view.uiDelegate = nil
        view.navigationDelegate = nil
    }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let row: ChamberBroadcast
        @Binding var state: State
        init(_ row: ChamberBroadcast, _ binding: Binding<State>) {
            self.row = row
            _state = binding
        }

        func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
            state = .ready
            guard web.url?.host == row.url.host else { return }
            // Scroll past site navigation only. Don't click, extract or replace any player content.
            let target: String
            switch row.place {
            case .vic: target = #"document.querySelector('[aria-label="main menu"]')?.parentElement?.nextElementSibling"#
            case .wa: target = row.chamber == .assembly ? "document.querySelector('.live_watch_box.la')" : "document.querySelector('.live_watch_box.lc')"
            case .tas:
                // The public page sizes the iframe at 748 × 420 even on a phone.
                web.evaluateJavaScript("""
                    document.querySelectorAll('main iframe[src*="youtube.com/embed/"]').forEach(frame => {
                        frame.style.width = "100%";
                        frame.style.height = "auto";
                        frame.style.aspectRatio = "16 / 9";
                    });
                    """, completionHandler: nil)
                target = "document.querySelector('main .content__title')"
            case .nt, .act: target = "document.querySelector('#main')"
            case .nsw: target = "document.querySelector('.whats-on__card')"
            case .qld: target = "Array.from(document.querySelectorAll('h4')).find(h => h.innerText.includes('Assembly Live Broadcasts'))"
            default: return
            }
            web.evaluateJavaScript("(\(target))?.scrollIntoView({block:'start'})", completionHandler: nil)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if action.targetFrame == nil, action.request.url?.scheme == "https" { webView.load(action.request) }
            return nil
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { state = .failed }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { state = .failed }
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { state = .failed }
    }
}
