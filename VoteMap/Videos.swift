import SwiftUI
import WebKit

// MARK: - Data (built by tools/fetch_youtube.py from official parliamentary channels)

struct VideoData: Codable {
    let source: String
    let channel: String
    let videos: [ParliamentVideo]
    let jurisdiction: Jurisdiction?
}

struct RecordingChannel: Identifiable, Hashable {
    let id: String
    let name: String
    let jurisdiction: Jurisdiction

    var url: URL { URL(string: "https://www.youtube.com/channel/")!.appending(path: id) }
}

struct ParliamentVideo: Codable, Identifiable, Hashable {
    let id: String
    /// Title without its date ("Senate [Part 2]", "Joint Committee on Law Enforcement").
    let t: String
    /// house | senate | federation | sitting | qt | committee | press | other
    let k: String
    /// Federal sitting date or the state publisher’s local upload date, yyyy-MM-dd.
    let d: String
    /// When the live stream started (UTC, ISO 8601), for jumping to a moment.
    let s: String?
    let len: Int

    var published: String? = nil
    var externalOnly: Bool? = nil
    var channel: RecordingChannel? = nil
    enum CodingKeys: String, CodingKey { case id, t, k, d, s, len, published, externalOnly }
    var jurisdiction: Jurisdiction { channel?.jurisdiction ?? .federal }
    var publisher: String { channel?.name ?? "Australian Parliament House" }

    func matches(_ query: String) -> Bool {
        if query.isEmpty || query.contains(id) { return true }
        return publisher.localizedCaseInsensitiveContains(query) ||
               t.localizedCaseInsensitiveContains(query) || kind.label.localizedCaseInsensitiveContains(query)
    }

    /// Put the sitting time and date first when multiple broadcasts share a long title prefix.
    var listTitle: String {
        let prefix = "Queensland Parliament - Legislative Assembly Live - "
        guard jurisdiction == .qld && t.hasPrefix(prefix) else { return t }
        let parts = String(t.dropFirst(prefix.count)).components(separatedBy: " - ")
        if parts.count == 2 { return parts[1] + " · " + parts[0] }
        return parts.joined(separator: " · ")
    }

    var kind: VideoKind { VideoKind(rawValue: k) ?? .other }
    var start: Date? { s.flatMap { ISO8601DateFormatter().date(from: $0) } }
    var thumbnail: URL? { URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg") }

    func youtubeURL(at seconds: Int = 0) -> URL? {
        URL(string: "https://www.youtube.com/watch?v=\(id)" + (seconds > 0 ? "&t=\(seconds)s" : ""))
    }

    func playback(for search: String) -> VideoToPlay {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains(id), let link = URLComponents(string: text),
           let time = link.queryItems?.first(where: { $0.name == "t" || $0.name == "start" })?.value,
           let seconds = Int(time.hasSuffix("s") ? String(time.dropLast()) : time),
           seconds > 0, seconds < len {
            return VideoToPlay(video: self, seconds: seconds,
                               note: String(format: "Starting at %d:%02d from your link", seconds / 60, seconds % 60))
        }
        return VideoToPlay(video: self, seconds: 0)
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
    case house, senate, federation, sitting, qt, committee, press, other
    var id: String { rawValue }
    var label: String {
        switch self {
        case .house: "House of Representatives"
        case .senate: "Senate"
        case .federation: "Federation Chamber"
        case .sitting: "Chamber sitting"
        case .qt: "Question Time"
        case .committee: "Committee"
        case .press: "Press conference"
        case .other: "Event"
        }
    }
    var symbol: String {
        switch self {
        case .house, .senate, .federation, .sitting: "building.columns"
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
    let channels: [RecordingChannel]
    let counts: [Jurisdiction: Int]
    private let byDay: [String: [ParliamentVideo]]

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = .autoupdatingCurrent   // Date-only labels should not move a day abroad.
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

    init(_ data: VideoData?, victoria: VideoData? = nil, states: [VideoData] = []) {
        var publishers: [RecordingChannel] = []
        var combined: [ParliamentVideo] = []
        var seen = Set<String>()

        func add(_ feed: VideoData, _ location: Jurisdiction, _ name: String) {
            let source = RecordingChannel(id: feed.channel, name: name, jurisdiction: location)
            guard !publishers.contains(where: { $0.id == source.id }) else { return }
            publishers.append(source)
            for var video in feed.videos where seen.insert(video.id).inserted {
                video.channel = source
                combined.append(video)
            }
        }
        if let data { add(data, .federal, "Australian Parliament House") }
        // Match federal voting records only against federal sitting streams.
        byDay = Dictionary(grouping: combined, by: \.d)
        if let victoria { add(victoria, .vic, "Parliament of Victoria") }
        for feed in states {
            if let j = feed.jurisdiction, j != .federal {
                add(feed, j, feed.source)
            }
        }
        channels = publishers
        counts = combined.reduce(into: [:]) { $0[$1.jurisdiction, default: 0] += 1 }
        videos = combined.sorted {
            ($0.published ?? $0.s ?? $0.d, $0.id) > ($1.published ?? $1.s ?? $1.d, $1.id)
        }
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
        guard !vote.isState, let time = vote.time, !time.isEmpty,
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
    /// "Federal 2025", "Victoria 2026".
    var electionLabel: String {
        let parts = election.split(separator: "-")
        let j = String(parts.first ?? "")
        let name = j == "fed" ? "Federal" : (Jurisdiction(rawValue: j)?.label ?? j.uppercased())
        return "\(name) \(parts.last ?? "")"
    }
    /// The video to lead with: the full debate if there is one.
    var featured: DebateVideo? { videos.first { $0.part == "full" } ?? videos.first }
    /// The whole debate's length (all its parts when it's posted in pieces).
    var fullLength: Int {
        let full = videos.filter { $0.part == "full" }
        return full.isEmpty ? (featured?.len ?? 0) : full.reduce(0) { $0 + $1.len }
    }
    /// "Full debate", "Full debate in 3 parts" or "14 videos".
    var contentsLabel: String {
        let full = videos.filter { $0.part == "full" }.count
        if videos.count == full { return full > 1 ? "Full debate in \(full) parts" : "Full debate" }
        return "\(videos.count) videos"
    }
    var shortDate: String {
        VideoLibrary.day.date(from: date)?.formatted(.dateTime.day().month(.abbreviated).year()) ?? date
    }
    var dateLabel: String {
        VideoLibrary.day.date(from: date)?.formatted(.dateTime.weekday(.wide).day().month(.wide).year()) ?? date
    }
}

struct DebateVideo: Codable, Identifiable, Hashable {
    let id: String
    /// full | segment | closing | analysis | report ("full" may be a viewer's upload when the broadcaster hasn't posted one)
    let part: String
    let t: String
    /// The channel that posted it ("News24", "ABC News (Australia)").
    let ch: String
    let d: String
    let len: Int
    /// Uploaded by a viewer, not the broadcaster (only where the broadcaster hasn't posted the full debate).
    let viewer: Bool?
    var isViewerUpload: Bool { viewer == true }
    var asVideo: ParliamentVideo { ParliamentVideo(id: id, t: t, k: "other", d: d, s: nil, len: len) }

    static let parts: [(key: String, title: String)] = [
        ("full", "Full debate"), ("segment", "From the debate"), ("closing", "Closing statements"), ("analysis", "Analysis"),
        ("report", "News reports"),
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
                Section {
                    ForEach(videos) { v in
                        Button { playing = VideoToPlay(video: v.asVideo, seconds: 0, channel: v.ch) } label: { DebateVideoRow(video: v) }
                            .buttonStyle(.plain)
                    }
                } header: {
                    Text(part.title)
                } footer: {
                    if videos.contains(where: \.isViewerUpload) {
                        Text("The broadcaster hasn't posted this in full, so this recording was uploaded to YouTube by a viewer. It may be taken down.")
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

/// Chamber broadcasts, then the most recent upload across the parliaments.
struct WatchScreen: View {
    @State private var board = BroadcastBoard()
    @Environment(\.scenePhase) private var phase
    var embedded = false
    @Environment(DataStore.self) private var store
    @State private var search = ""
    @State private var playing: VideoToPlay?

    private var debates: [Debate] { store.debates.sorted { $0.date > $1.date } }
    private let rows: [(VideoListScreen.Filter, String)] = [
        (.all, "Recent uploads"), (.qt, "Question Time"), (.chambers, "Chamber sittings"),
        (.committees, "Committees and hearings"), (.press, "Press conferences"),
    ]

    var body: some View {
        StackRoot(embedded: embedded) {
            Group {
                if search.trimmingCharacters(in: .whitespaces).isEmpty {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            LiveNowSection(board: board)
                            if let newest = store.videos.videos.first {
                                Button { playing = VideoToPlay(video: newest, seconds: 0) } label: {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Thumb(id: newest.id, len: newest.len, high: true)
                                        Label("Latest upload · \(newest.publisher)", systemImage: "play.circle.fill")
                                            .font(.subheadline.weight(.semibold)).foregroundStyle(.blue)
                                        Text(newest.t).font(.title3.bold()).multilineTextAlignment(.leading)
                                    }
                                    .frame(maxWidth: 740, alignment: .leading)
                                    .padding(.horizontal)
                                }
                                .buttonStyle(.plain)
                            }
                            ParliamentBrowser(library: store.videos)
                            recordingShelves
                            if let first = debates.first, store.videos.isEmpty { FeaturedDebate(debate: first) }
                            ForEach(DebateScope.allCases) { scope in
                                let list = debates.filter(scope.includes)
                                if !list.isEmpty {
                                    ShelfHeader(title: scope.title, subtitle: scope.subtitle(list)) { DebatesListView(scope: scope) }
                                    Shelf { ForEach(list) { d in NavigationLink { DebateView(debate: d) } label: { DebateCard(debate: d) }.buttonStyle(.plain) } }
                                }
                            }
                            NavigationLink { VideoListScreen() } label: {
                                Label("All \(store.videos.videos.count.formatted()) Parliament videos", systemImage: "list.bullet")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .padding(.horizontal)
                            Text("Recordings and thumbnails come from parliamentary YouTube channels. Debates are sourced separately from broadcasters. Broadcast links open the parliament’s own website.")
                                .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
                        }
                        .padding(.vertical, 12)
                    }
                    .background(Color(.systemGroupedBackground))
                } else {
                    searchResults
                }
            }
            .searchable(text: $search, prompt: "Search videos or paste a YouTube link")
            .navigationTitle("Watch")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: phase) {
                guard phase == .active else { return }
                while !Task.isCancelled {
                    await store.refreshWatch()
                    try? await Task.sleep(for: .seconds(600))
                }
            }
            .task(id: phase) {
                if phase == .active { await board.monitor() }
            }
            .refreshable {
                async let live: Void = board.refresh()
                await store.refreshWatch()
                await live
            }
            .sheet(item: $playing) { VideoPlayerSheet(item: $0) }
        }
    }

    @ViewBuilder private var recordingShelves: some View {
        ForEach(rows, id: \.1) { filter, title in
            let videos = Array(store.videos.videos.dropFirst().lazy.filter { filter.includes($0) }.prefix(12))
            if !videos.isEmpty {
                ShelfHeader(title: title, subtitle: nil) { VideoListScreen(filter: filter) }
                Shelf {
                    ForEach(videos) { v in
                        Button { playing = VideoToPlay(video: v, seconds: 0) } label: { VideoCard(video: v) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var searchResults: some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        let ds = debates.filter { "\($0.title) \($0.electionLabel) \($0.note) \($0.host)".localizedCaseInsensitiveContains(q) }
        let selected = Jurisdiction.matching(q)
        let vs = store.videos.videos.filter { video in
            if let selected { return video.jurisdiction == selected }
            return video.matches(q)
        }
        return List {
            if let place = selected {
                ParliamentDestination(place: place) {
                    Label(place.label + (place.broadcast != nil ? " broadcasts" : " recordings"), systemImage: "building.columns")
                }
            }
            if !ds.isEmpty {
                Section("Debates") {
                    ForEach(ds) { d in NavigationLink { DebateView(debate: d) } label: { DebateListRow(debate: d) } }
                }
            }
            if !vs.isEmpty {
                Section("Parliament") {
                    ForEach(vs.prefix(100)) { v in
                        Button { playing = v.playback(for: search) } label: { VideoRow(video: v) }.buttonStyle(.plain)
                    }
                }
            }
            if ds.isEmpty && vs.isEmpty && selected == nil { ContentUnavailableView.search(text: q) }
        }
    }
}

/// A row title with "See all".
private struct ShelfHeader<Destination: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder var destination: () -> Destination
    var body: some View {
        NavigationLink { destination() } label: {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(title).font(.title3.bold()).foregroundStyle(.primary)
                        Image(systemName: "chevron.right").font(.subheadline.weight(.bold)).foregroundStyle(.secondary)
                    }
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.horizontal)
        .padding(.bottom, -14)
        .accessibilityHint("See all")
    }
}

/// A horizontally scrolling row of cards.
private struct Shelf<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 12) { content }
                .padding(.horizontal)
        }
        .scrollClipDisabled()
    }
}

/// A 16:9 YouTube thumbnail with a length badge.
private struct Thumb: View {
    let id: String
    let len: Int
    var high = false
    var body: some View {
        Color(.tertiarySystemFill)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                AsyncImage(url: URL(string: "https://i.ytimg.com/vi/\(id)/\(high ? "hqdefault" : "mqdefault").jpg")) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: "play.fill").foregroundStyle(.secondary)
                }
            }
            .clipped()
            .overlay(alignment: .bottomTrailing) {
                Text(ParliamentVideo(id: id, t: "", k: "other", d: "", s: nil, len: len).lengthLabel)
                    .font(.caption2.weight(.semibold)).monospacedDigit()
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.75), in: .rect(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
    }
}

/// The newest debate, big.
private struct FeaturedDebate: View {
    let debate: Debate
    var body: some View {
        NavigationLink { DebateView(debate: debate) } label: {
            VStack(alignment: .leading, spacing: 10) {
                if let v = debate.featured {
                    Thumb(id: v.id, len: debate.fullLength, high: true)
                        .overlay(alignment: .topLeading) {
                            Text("LATEST DEBATE").font(.caption2.weight(.heavy))
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(.red, in: .capsule).foregroundStyle(.white)
                                .padding(10)
                        }
                        .overlay {
                            Image(systemName: "play.fill").font(.title).foregroundStyle(.white)
                                .frame(width: 60, height: 60).background(.black.opacity(0.45), in: .circle)
                        }
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(debate.title).font(.title3.bold()).foregroundStyle(.primary).multilineTextAlignment(.leading)
                    Text("\(debate.electionLabel) · \(debate.shortDate) · \(debate.contentsLabel)")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal)
            .frame(maxWidth: 720, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

/// One debate in the "Leaders' debates" row.
private struct DebateCard: View {
    let debate: Debate
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let v = debate.featured { Thumb(id: v.id, len: debate.fullLength) }
            Text(debate.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("\(debate.electionLabel) · \(debate.shortDate)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 230)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// One Parliament video in a row.
private struct VideoCard: View {
    let video: ParliamentVideo
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Thumb(id: video.id, len: video.len)
            Text(video.listTitle).font(.subheadline.weight(.medium)).lineLimit(3).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text((video.jurisdiction.shortLabel + " · ") + (VideoLibrary.day.date(from: video.d)?.formatted(.dateTime.day().month(.abbreviated).year()) ?? video.d))
                .font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 200)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Federal or state and territory debates.
enum DebateScope: String, CaseIterable, Identifiable {
    case federal, state
    var id: String { rawValue }
    var title: String { self == .federal ? "Federal debates" : "State and territory debates" }
    func includes(_ d: Debate) -> Bool { d.isFederal == (self == .federal) }
    /// "2007 to 2025" or "NSW, VIC, QLD".
    func subtitle(_ list: [Debate]) -> String {
        let years = list.compactMap { Int($0.date.prefix(4)) }
        if self == .federal, let lo = years.min(), let hi = years.max() { return "Prime ministers and opposition leaders, \(lo) to \(hi)" }
        let states = Jurisdiction.allCases.filter { j in list.contains { $0.election.hasPrefix(j.rawValue + "-") } }
        return "Premiers and opposition leaders: " + states.map(\.shortLabel).joined(separator: ", ")
    }
}

extension Debate {
    var isFederal: Bool { election.hasPrefix("fed-") }
}

/// Every federal, or state and territory, debate, grouped by election.
/// One election's debates, oldest first (opened from that election's results).
struct ElectionDebatesView: View {
    let debates: [Debate]
    let title: String
    var body: some View {
        List {
            Section {
                ForEach(debates.sorted { $0.date < $1.date }) { d in
                    NavigationLink { DebateView(debate: d) } label: { DebateListRow(debate: d) }
                }
            } footer: {
                Text("Full debates from the broadcasters' own channels. All debates are also in Watch.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DebatesListView: View {
    var scope: DebateScope = .federal
    @Environment(DataStore.self) private var store
    var body: some View {
        let groups = Dictionary(grouping: store.debates.filter(scope.includes), by: \.election).sorted { ($0.value.first?.date ?? "") > ($1.value.first?.date ?? "") }
        List {
            ForEach(groups, id: \.key) { _, debates in
                Section(debates.first?.electionLabel ?? "") {
                    ForEach(debates.sorted { $0.date < $1.date }) { d in
                        NavigationLink { DebateView(debate: d) } label: { DebateListRow(debate: d) }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(scope.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DebateListRow: View {
    let debate: Debate
    var body: some View {
        HStack(spacing: 12) {
            if let v = debate.featured { Thumb(id: v.id, len: debate.fullLength).frame(width: 112) }
            VStack(alignment: .leading, spacing: 3) {
                Text(debate.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("\(debate.shortDate) · \(debate.host)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private extension Jurisdiction {
    /// Official parliamentary services where there is no verified, active YouTube archive.
    var broadcast: URL? {
        switch self {
        case .tas: URL(string: "https://www.parliament.tas.gov.au/broadcast")
        case .act: URL(string: "https://broadcast.parliament.act.gov.au/")
        case .nt: URL(string: "https://parliament.nt.gov.au/about/broadcast/video-broadcast")
        default: nil
        }
    }

    static func matching(_ text: String) -> Jurisdiction? {
        allCases.first {
            $0.shortLabel.caseInsensitiveCompare(text) == .orderedSame ||
            $0.label.caseInsensitiveCompare(text) == .orderedSame
        }
    }
}

private struct ParliamentDestination<Content: View>: View {
    let place: Jurisdiction
    @ViewBuilder var label: () -> Content
    var body: some View {
        if let url = place.broadcast {
            Link(destination: url, label: label)
                .accessibilityHint("Opens the parliament’s broadcast service")
        } else {
            NavigationLink { VideoListScreen(parliament: place) } label: { label() }
        }
    }
}

private struct ParliamentBrowser: View {
    let library: VideoLibrary
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Browse by parliament").font(.headline)
                Spacer()
                NavigationLink("All videos") { VideoListScreen() }.font(.subheadline)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9),
                                      count: textSize.isAccessibilitySize ? 2 : 3), spacing: 9) {
                ForEach(Jurisdiction.allCases) { place in
                    let external = place.broadcast != nil
                    let count = library.counts[place, default: 0]
                    ParliamentDestination(place: place) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 2) {
                                Text(place.shortLabel).font(.subheadline.bold()).foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                Image(systemName: external ? "arrow.up.right" : "chevron.right")
                                    .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            Text(external ? "Broadcasts" : "\(count.formatted()) videos")
                                .font(.caption).foregroundStyle(external ? Color.accentColor : Color.secondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 11)
                        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(place.label + (external ? " broadcasts" : " · \(count) videos"))
                    .accessibilityIdentifier("watch.\(place.rawValue)")
                }
            }
        }
        .padding(.horizontal)
    }
}

/// Combined archive, with separate selectors for parliament and type of recording.
struct VideoListScreen: View {
    @Environment(DataStore.self) private var store
    @State var filter: Filter = .all
    @State var parliament: Jurisdiction?
    @State private var search = ""
    @State private var playing: VideoToPlay?
    @State private var dayLimit = 45

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", chambers = "Chambers", qt = "Question Time", committees = "Committees", press = "Press", debates = "Debates"
        var id: String { rawValue }
        func includes(_ v: ParliamentVideo) -> Bool {
            switch self {
            case .all: true
            case .debates: false
            case .chambers: ["house", "senate", "federation", "sitting"].contains(v.k)
            case .qt: v.k == "qt"
            case .committees: v.k == "committee"
            case .press: v.k == "press"
            }
        }
    }

    private var recordings: [ParliamentVideo] {
        guard let parliament else { return store.videos.videos }
        return store.videos.videos.filter { $0.jurisdiction == parliament }
    }

    var body: some View {
        let scope = recordings
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = Jurisdiction.matching(q)
        let shown = scope.filter { video in
            guard filter.includes(video) else { return false }
            if let selected { return video.jurisdiction == selected }
            return video.matches(q)
        }
        let days = Dictionary(grouping: shown, by: \.d).sorted { $0.key > $1.key }
        List {
            controls(scope)
            if filter == .debates {
                if store.debates.isEmpty {
                    ContentUnavailableView("No debates yet", systemImage: "person.2.wave.2")
                }
                ForEach(store.debates.filter {
                    q.isEmpty || "\($0.title) \($0.electionLabel) \($0.host)".localizedCaseInsensitiveContains(q)
                }) { d in DebateSections(debate: d, playing: $playing) }
            } else if scope.isEmpty {
                ContentUnavailableView("No videos yet", systemImage: "play.rectangle",
                                       description: Text("Pull down to check for updates."))
            } else if shown.isEmpty {
                ContentUnavailableView.search(text: search)
            } else {
                ForEach(Array(days.prefix(dayLimit)), id: \.key) { day, videos in
                    Section((parliament != nil && parliament != .federal ? "Uploaded " : "") + videos[0].dateLabel) {
                        ForEach(videos) { v in
                            Button { playing = v.playback(for: search) } label: { VideoRow(video: v) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                if days.count > dayLimit {
                    Button("Show older recordings") { dayLimit += 45 }
                }
            }
        }
        .searchable(text: $search, prompt: "Search videos or paste a link")
        .navigationTitle(parliament?.label ?? (filter == .all ? "All videos" : filter.rawValue))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: search) { dayLimit = 45 }
        .onChange(of: filter) { dayLimit = 45 }
        .onChange(of: parliament) { filter = .all; dayLimit = 45; search = "" }
        .task { await store.refreshWatch() }
        .refreshable { await store.refreshWatch() }
        .sheet(item: $playing) { VideoPlayerSheet(item: $0) }
    }

    private func controls(_ scope: [ParliamentVideo]) -> some View {
        Section {
            Picker("Parliament", selection: $parliament) {
                Text("All parliaments").tag(Jurisdiction?.none)
                ForEach(Jurisdiction.allCases.filter { $0.broadcast == nil }) { j in
                    Text(j.label).tag(Optional(j))
                }
            }
            if let parliament {
                ForEach(store.videos.channels.filter { $0.jurisdiction == parliament }) { source in
                    Link(destination: source.url) {
                        HStack {
                            Label(source.name, systemImage: "play.rectangle.fill").font(.subheadline)
                            Spacer(minLength: 4)
                            Image(systemName: "arrow.up.right").font(.caption)
                        }
                    }
                }
            }
            let options = Filter.allCases.filter { f in
                parliament == nil || f == .all || scope.contains(where: f.includes)
            }
            if options.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(options) { f in
                            Button { filter = f } label: {
                                Text(f.rawValue).font(.subheadline.weight(.medium))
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
            }
        } footer: {
            if filter == .debates {
                Text("Debates come from broadcasters’ YouTube channels.")
            } else if let parliament, parliament != .federal {
                Text("Official YouTube channels · \(scope.count.formatted()) recordings grouped by upload date. Some videos can only play on YouTube.")
            } else {
                Text("Parliamentary recordings and thumbnails load from YouTube.")
            }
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
                Text(video.listTitle).font(.subheadline.weight(.medium)).lineLimit(5)
                Label(subtitle, systemImage: video.kind.symbol)
                    .font(.caption).foregroundStyle(.secondary)
                if video.externalOnly == true {
                    Label("Watch on YouTube", systemImage: "arrow.up.right").font(.caption).foregroundStyle(.blue)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Plays the video")
    }

    private var subtitle: String {
        video.jurisdiction.shortLabel + " · " + video.lengthLabel
    }
}

// MARK: - Player

struct VideoToPlay: Identifiable {
    let video: ParliamentVideo
    let seconds: Int
    var note: String?
    /// The channel that posted it, when it isn't Parliament's own (debates).
    var channel: String? = nil
    var sourceName: String { channel ?? video.publisher }
    var id: String { "\(video.id)@\(seconds)" }
}

/// The official YouTube player (privacy-enhanced, no cookies until it plays), starting at a moment.
struct VideoPlayerSheet: View {
    let item: VideoToPlay
    @Environment(\.dismiss) private var dismiss
    @State private var unavailable = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if unavailable || item.video.externalOnly == true, let url = item.video.youtubeURL(at: item.seconds) {
                        Button { UIApplication.shared.open(url) } label: {
                            Thumb(id: item.video.id, len: item.video.len, high: true)
                                .overlay {
                                    Label("Watch on YouTube", systemImage: "play.fill")
                                        .font(.headline).foregroundStyle(.white)
                                        .padding(12).background(.black.opacity(0.8), in: .capsule)
                                }
                        }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets())
                        if item.video.externalOnly == true {
                            Text("The publisher allows playback on YouTube only.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        } else {
                            Text("The in-app player couldn’t load. Open YouTube or try again here.")
                                .font(.subheadline).foregroundStyle(.secondary)
                            Button("Retry in-app player") { unavailable = false }
                        }
                    } else {
                        YouTubePlayer(id: item.video.id, start: item.seconds) { unavailable = true }
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .listRowInsets(EdgeInsets())
                    }
                }
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.video.t).font(.headline)
                        Text(item.sourceName)
                            .font(.subheadline.weight(.medium))
                        Text((item.video.jurisdiction == .federal ? "" : "Uploaded ") + item.video.dateLabel)
                            .font(.subheadline).foregroundStyle(.secondary)
                        if let note = item.note { Text(note).font(.footnote).padding(.top, 2) }
                    }
                    if let url = item.video.youtubeURL(at: item.seconds) {
                        Button { UIApplication.shared.open(url) } label: { Label("Open in YouTube", systemImage: "arrow.up.right.square") }
                    }
                } footer: {
                    Text("From \(item.sourceName)'s YouTube channel. Playing a video connects to YouTube.")
                }
            }
            .navigationTitle("Watch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
    }
}

struct YouTubePlayer: UIViewRepresentable {
    let id: String
    let start: Int?
    let failed: @MainActor () -> Void

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        // Omit the seek parameter on an active stream so the player joins at the live edge.
        let seek = start.map { "&start=" + String($0) } ?? ""
        let src = "https://www.youtube-nocookie.com/embed/" + id + "?playsinline=1&rel=0" + seek
        guard context.coordinator.loaded != src else { return }
        context.coordinator.loaded = src
        let html = """
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;height:100%;background:#000}iframe{position:absolute;inset:0;width:100%;height:100%;border:0}</style>
        </head><body><iframe src="\(src)" allow="autoplay; encrypted-media; picture-in-picture; fullscreen"
        allowfullscreen referrerpolicy="strict-origin-when-cross-origin"></iframe></body></html>
        """
        // A real origin, so YouTube's embed accepts the request (it refuses players without a referrer).
        web.loadHTMLString(html, baseURL: URL(string: "https://stevoleung852-creator.github.io/ausvotes/"))
    }

    func makeCoordinator() -> Coordinator { Coordinator(failed: failed) }

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate {
        var loaded = ""
        let failed: @MainActor () -> Void
        init(failed: @escaping @MainActor () -> Void) { self.failed = failed }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failed() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed() }
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { failed() }
        }
    }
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
    /// Owned by the page, which presents the player once from its List. A sheet on this Section was
    /// applied to every row, and on iPad opening a video then also closed the screen that showed the page.
    @Binding var playing: VideoToPlay?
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
