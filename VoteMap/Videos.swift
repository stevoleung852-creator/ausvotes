import SwiftUI
import WebKit

// MARK: - Data (built by tools/fetch_youtube.py from Parliament House's YouTube channel)

struct VideoData: Codable {
    let source: String
    let channel: String
    let videos: [ParliamentVideo]
}

struct ParliamentVideo: Codable, Identifiable, Hashable {
    let id: String
    /// Title without its date ("Senate [Part 2]", "Joint Committee on Law Enforcement").
    let t: String
    /// house | senate | federation | qt | committee | press | other
    let k: String
    /// Date of the sitting or event, yyyy-MM-dd (Canberra).
    let d: String
    /// When the live stream started (UTC, ISO 8601), for jumping to a moment.
    let s: String?
    let len: Int

    var kind: VideoKind { VideoKind(rawValue: k) ?? .other }
    var start: Date? { s.flatMap { ISO8601DateFormatter().date(from: $0) } }
    var thumbnail: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }

    func youtubeURL(at seconds: Int = 0) -> URL? {
        URL(string: "https://www.youtube.com/watch?v=\(id)" + (seconds > 0 ? "&t=\(seconds)s" : ""))
    }

    var dateLabel: String {
        guard let date = VideoLibrary.day.date(from: d) else { return d }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    var lengthLabel: String {
        let h = len / 3600, m = (len % 3600) / 60
        return h > 0 ? "\(h) hr \(m) min" : "\(max(m, 1)) min"
    }
}

enum VideoKind: String, CaseIterable, Identifiable {
    case house, senate, federation, qt, committee, press, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .house: "House of Representatives"
        case .senate: "Senate"
        case .federation: "Federation Chamber"
        case .qt: "Question Time"
        case .committee: "Committee"
        case .press: "Press conference"
        case .other: "Event"
        }
    }
    var symbol: String {
        switch self {
        case .house, .senate, .federation: "building.columns"
        case .qt: "questionmark.bubble"
        case .committee: "person.3"
        case .press: "mic"
        case .other: "star"
        }
    }
}

/// Lookups into the video archive.
struct VideoLibrary {
    let videos: [ParliamentVideo]
    private let byDay: [String: [ParliamentVideo]]

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let minute: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    init(_ data: VideoData?) {
        videos = data?.videos ?? []
        byDay = Dictionary(grouping: videos, by: \.d)
    }

    var isEmpty: Bool { videos.isEmpty }
    var oldestYear: String? { videos.last.map { String($0.d.prefix(4)) } }

    /// The chamber's live stream for a sitting day ("house" or "senate"), earliest part first.
    func sitting(house: String, date: String) -> [ParliamentVideo] {
        let kind = house == "senate" ? "senate" : "house"
        return (byDay[date] ?? []).filter { $0.k == kind }.sorted { ($0.s ?? "") < ($1.s ?? "") }
    }

    /// The live stream that covers a vote, and how far into it the vote happened (seconds),
    /// from They Vote For You's time of the vote (Canberra time). A minute early, to catch it being put.
    func moment(of vote: PolicyVote) -> (video: ParliamentVideo, seconds: Int)? {
        guard let time = vote.time, !time.isEmpty,
              let when = Self.minute.date(from: "\(vote.date) \(time)") else { return nil }
        let covering = sitting(house: vote.house, date: vote.date).compactMap { v -> (ParliamentVideo, Int)? in
            guard let start = v.start else { return nil }
            let t = Int(when.timeIntervalSince(start))
            return (0...(v.len + 60)).contains(t) ? (v, max(0, t - 60)) : nil
        }
        return covering.last.map { (video: $0.0, seconds: $0.1) }   // later part if two overlap
    }

    /// The chamber's stream for the day someone spoke (no time of day: it starts at the beginning).
    func sitting(for speech: Speech) -> ParliamentVideo? {
        sitting(house: speech.role.hasPrefix("Senator") ? "senate" : "house", date: speech.date).first
    }
}

// MARK: - Debates (built by tools/build_debates.py from official broadcaster uploads)

struct DebateData: Codable { let debates: [Debate] }

struct Debate: Codable, Identifiable, Hashable {
    let election: String
    let title: String
    let date: String
    let host: String
    let note: String
    let videos: [DebateVideo]
    var id: String { election + title }
    var dateLabel: String {
        VideoLibrary.day.date(from: date)?.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) ?? date
    }
}

struct DebateVideo: Codable, Identifiable, Hashable {
    let id: String
    /// segment | closing | analysis | report
    let part: String
    let t: String
    /// The channel that posted it ("News24", "ABC News (Australia)").
    let ch: String
    let d: String
    let len: Int
    var asVideo: ParliamentVideo { ParliamentVideo(id: id, t: t, k: "other", d: d, s: nil, len: len) }

    static let parts: [(key: String, title: String)] = [
        ("segment", "From the debate"), ("closing", "Closing statements"), ("analysis", "Analysis"), ("report", "News reports"),
    ]
}

/// One debate's videos, grouped by part, as list sections.
struct DebateSections: View {
    let debate: Debate
    @Binding var playing: VideoToPlay?
    var showsHeading = true

    var body: some View {
        if showsHeading {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(debate.title).font(.headline)
                    Text("\(debate.dateLabel) · hosted by \(debate.host)").font(.subheadline).foregroundStyle(.secondary)
                    Text(debate.note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 2)
            }
        }
        ForEach(DebateVideo.parts, id: \.key) { part in
            let videos = debate.videos.filter { $0.part == part.key }
            if !videos.isEmpty {
                Section(part.title) {
                    ForEach(videos) { v in
                        Button { playing = VideoToPlay(video: v.asVideo, seconds: 0, channel: v.ch) } label: { DebateVideoRow(video: v) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

private struct DebateVideoRow: View {
    let video: DebateVideo
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: video.asVideo.thumbnail) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(.quaternary).overlay { Image(systemName: "play.fill").foregroundStyle(.secondary) }
            }
            .frame(width: 112, height: 63)
            .clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(video.t).font(.subheadline.weight(.medium)).lineLimit(2)
                Label("\(video.ch) · \(video.asVideo.lengthLabel)", systemImage: "tv")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Plays the video")
    }
}

/// A debate on its own page (opened from an election's results).
struct DebateView: View {
    let debate: Debate
    @State private var playing: VideoToPlay?
    var body: some View {
        List { DebateSections(debate: debate, playing: $playing) }
            .listStyle(.insetGrouped)
            .navigationTitle("Leaders' debate")
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $playing) { VideoPlayerSheet(item: $0) }
    }
}

// MARK: - Watch page

struct WatchScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @State private var filter: Filter = .all
    @State private var search = ""
    @State private var playing: VideoToPlay?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", debates = "Debates", chambers = "Chambers", qt = "Question Time", committees = "Committees", press = "Press"
        var id: String { rawValue }
        func includes(_ v: ParliamentVideo) -> Bool {
            switch self {
            case .all: true
            case .debates: false   // shown from the debates list instead
            case .chambers: ["house", "senate", "federation"].contains(v.k)
            case .qt: v.k == "qt"
            case .committees: v.k == "committee"
            case .press: v.k == "press"
            }
        }
    }

    var body: some View {
        StackRoot(embedded: embedded) {
            let shown = filtered
            let days = Dictionary(grouping: shown, by: \.d).sorted { $0.key > $1.key }
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Filter.allCases) { f in
                                Button { filter = f } label: {
                                    Text(f.rawValue)
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14).padding(.vertical, 7)
                                        .background(filter == f ? Color.accentColor : Color.secondary.opacity(0.15), in: .capsule)
                                        .foregroundStyle(filter == f ? .white : .primary)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityAddTraits(filter == f ? .isSelected : [])
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                } footer: {
                    Text(filter == .debates ? "Election debates, from the broadcasters' own YouTube uploads. Videos and their pictures load from YouTube." : "Recordings from Australian Parliament House's YouTube channel\(store.videos.oldestYear.map { ", since \($0)" } ?? ""). Videos and their pictures load from YouTube.")
                }
                if filter == .debates {
                    if store.debates.isEmpty {
                        ContentUnavailableView("No debates yet", systemImage: "person.2.wave.2",
                                               description: Text("Election debates appear here when broadcasters post them."))
                    }
                    ForEach(store.debates) { d in DebateSections(debate: d, playing: $playing) }
                } else if store.videos.isEmpty {
                    ContentUnavailableView("No videos yet", systemImage: "play.rectangle",
                                           description: Text("They'll appear after the next data update."))
                } else if shown.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
                ForEach(filter == .debates ? [] : Array(days.prefix(120)), id: \.key) { day, videos in
                    Section(videos[0].dateLabel) {
                        ForEach(videos) { v in
                            Button { playing = VideoToPlay(video: v, seconds: 0) } label: { VideoRow(video: v) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search videos")
            .navigationTitle("Watch")
            .navigationBarTitleDisplayMode(.inline)
            .task { await store.refreshPolicies() }
            .refreshable { await store.refreshPolicies() }
            .sheet(item: $playing) { VideoPlayerSheet(item: $0) }
        }
    }

    private var filtered: [ParliamentVideo] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.videos.videos.filter {
            filter.includes($0) && (q.isEmpty || $0.t.localizedCaseInsensitiveContains(q) || $0.kind.label.localizedCaseInsensitiveContains(q))
        }
    }
}

struct VideoRow: View {
    let video: ParliamentVideo
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: video.thumbnail) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(.quaternary).overlay { Image(systemName: "play.fill").foregroundStyle(.secondary) }
            }
            .frame(width: 112, height: 63)
            .clipShape(.rect(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(video.t).font(.subheadline.weight(.medium)).lineLimit(2)
                Label(subtitle, systemImage: video.kind.symbol)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Plays the video")
    }

    private var subtitle: String {
        video.t.hasPrefix(video.kind.label) ? video.lengthLabel : "\(video.kind.label) · \(video.lengthLabel)"
    }
}

// MARK: - Player

struct VideoToPlay: Identifiable {
    let video: ParliamentVideo
    let seconds: Int
    var note: String?
    /// The channel that posted it, when it isn't Parliament's own (debates).
    var channel: String? = nil
    var id: String { "\(video.id)@\(seconds)" }
}

/// The official YouTube player (privacy-enhanced, no cookies until it plays), starting at a moment.
struct VideoPlayerSheet: View {
    let item: VideoToPlay
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            List {
                Section {
                    YouTubePlayer(id: item.video.id, start: item.seconds)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.video.t).font(.headline)
                        Text(item.channel.map { "\($0) · \(item.video.dateLabel)" }
                             ?? (item.video.t.hasPrefix(item.video.kind.label) ? item.video.dateLabel : "\(item.video.kind.label) · \(item.video.dateLabel)"))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let note = item.note { Text(note).font(.footnote).padding(.top, 2) }
                    }
                    if let url = item.video.youtubeURL(at: item.seconds) {
                        Button { openURL(url) } label: { Label("Open in YouTube", systemImage: "arrow.up.right.square") }
                    }
                } footer: {
                    Text("From \(item.channel ?? "Australian Parliament House")'s YouTube channel. Playing a video connects to YouTube.")
                }
            }
            .navigationTitle("Watch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

private struct YouTubePlayer: UIViewRepresentable {
    let id: String
    let start: Int

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        guard context.coordinator.loaded != "\(id)@\(start)" else { return }
        context.coordinator.loaded = "\(id)@\(start)"
        let src = "https://www.youtube-nocookie.com/embed/\(id)?playsinline=1&rel=0&start=\(start)"
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000}iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style>
        </head><body><iframe src="\(src)" allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
        allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe></body></html>
        """
        // A real origin, so YouTube's embed accepts the request (it refuses players without a referrer).
        web.loadHTMLString(html, baseURL: URL(string: "https://stevoleung852-creator.github.io/votemap/"))
    }

    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var loaded = "" }
}

// MARK: - "Watch" buttons used elsewhere

/// "Watch this vote": jumps to roughly when the vote was taken.
struct WatchVoteButton: View {
    @Environment(DataStore.self) private var store
    let vote: PolicyVote
    @State private var playing: VideoToPlay?

    var body: some View {
        if let m = store.videos.moment(of: vote) {
            Button {
                playing = VideoToPlay(video: m.video, seconds: m.seconds,
                                      note: "Starts a minute before the vote was recorded (\(vote.time ?? "") Canberra time). Votes take a few minutes while members move to either side of the chamber.")
            } label: {
                Label("Watch this vote", systemImage: "play.rectangle.fill")
            }
            .sheet(item: $playing) { VideoPlayerSheet(item: $0) }
        }
    }
}

/// "Watch this sitting": the chamber's stream for the day of a speech (from the start of the day).
struct WatchSittingButton: View {
    @Environment(DataStore.self) private var store
    let speech: Speech
    @State private var playing: VideoToPlay?

    var body: some View {
        if let v = store.videos.sitting(for: speech) {
            Button {
                playing = VideoToPlay(video: v, seconds: 0,
                                      note: "The whole sitting day: Hansard doesn't record what time this speech was given.")
            } label: {
                Label("Watch this sitting", systemImage: "play.rectangle")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .sheet(item: $playing) { VideoPlayerSheet(item: $0) }
        }
    }
}

// MARK: - On a policy page

/// "Watch in Parliament": the policy's votes that were filmed (playing from the moment of the vote),
/// then the sitting days of its Hansard speeches. Hidden when nothing is on video (before March 2024).
struct PolicyVideosSection: View {
    @Environment(DataStore.self) private var store
    let policy: Policy
    @State private var playing: VideoToPlay?
    @State private var showAll = false

    private struct Item: Identifiable {
        let id: String
        let play: VideoToPlay
        let heading: String
        let detail: String
    }

    var body: some View {
        let items = self.items
        if !items.isEmpty {
            Section {
                ForEach(showAll ? items : Array(items.prefix(4))) { item in
                    Button { playing = item.play } label: {
                        HStack(spacing: 12) {
                            AsyncImage(url: item.play.video.thumbnail) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Rectangle().fill(.quaternary)
                            }
                            .frame(width: 112, height: 63)
                            .clipShape(.rect(cornerRadius: 8))
                            .overlay {
                                Image(systemName: "play.fill")
                                    .font(.title3).foregroundStyle(.white)
                                    .shadow(radius: 3)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.heading).font(.subheadline.weight(.semibold)).lineLimit(1)
                                Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plays the video")
                }
                if items.count > 4 {
                    Button(showAll ? "Show fewer" : "Show all \(items.count) videos") { withAnimation { showAll.toggle() } }
                        .font(.subheadline)
                }
            } header: {
                Text("Watch in Parliament")
            } footer: {
                Text("Recordings from Parliament House's YouTube channel (from March 2024). Votes play from the moment they were taken; speeches open at the start of that day's sitting.")
            }
            .sheet(item: $playing) { VideoPlayerSheet(item: $0) }
        }
    }

    private var items: [Item] {
        var list: [Item] = []
        var seen = Set<String>()
        for vote in policy.voteList ?? [] {
            guard let m = store.videos.moment(of: vote), seen.insert(vote.id).inserted else { continue }
            let chamber = vote.house == "senate" ? "Senate" : "House"
            let time = Self.clock(vote.time)
            list.append(Item(
                id: "vote-\(vote.id)",
                play: VideoToPlay(video: m.video, seconds: m.seconds,
                                  note: "Starts a minute before the vote was recorded (\(time) Canberra time)."),
                heading: "Vote · \(chamber) · \(vote.displayDate)",
                detail: "\(vote.title) — \(vote.passed ? "passed" : "didn't pass")"))
        }
        for speech in policy.speeches ?? [] {
            guard let v = store.videos.sitting(for: speech), seen.insert("day-\(v.id)").inserted else { continue }
            list.append(Item(
                id: "speech-\(speech.id)",
                play: VideoToPlay(video: v, seconds: 0,
                                  note: "\(speech.name) spoke on this day. Hansard doesn't record the time, so this is the whole sitting."),
                heading: "Speech · \(speech.name) · \(speech.displayDate)",
                detail: speech.debate.isEmpty ? v.t : speech.debate))
        }
        return list
    }

    /// "16:30" -> "4:30 pm"
    private static func clock(_ hhmm: String?) -> String {
        let parts = (hhmm ?? "").split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return hhmm ?? "" }
        let h = parts[0] % 12 == 0 ? 12 : parts[0] % 12
        return String(format: "%d:%02d %@", h, parts[1], parts[0] < 12 ? "am" : "pm")
    }
}

// MARK: - Layout

/// On wide screens (iPad, unfolded iPhone Duo) the detail column sits right next to the tab buttons on the
/// right edge: keep its cards clear of them.
private struct WideScreenMargins: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    func body(content: Content) -> some View {
        content.safeAreaPadding(.trailing, sizeClass == .regular ? 24 : 0)
    }
}

extension View {
    func wideScreenMargins() -> some View { modifier(WideScreenMargins()) }
}
