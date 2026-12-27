import Foundation
import MapKit
import Observation
import os

private let liveLog = Logger(subsystem: "au.votemap.app", category: "live")

/// One electorate's shape on the map, made of one or more polygons (islands etc.).
struct SeatShape: Identifiable {
    let name: String
    let polygons: [MKPolygon]
    /// Where to put the electorate's name: centre of its biggest polygon.
    let labelPoint: MKMapPoint
    /// Size of the biggest polygon, used to decide if the label fits at the current zoom.
    let labelRect: MKMapRect
    var id: String { name }

    init(name: String, polygons: [MKPolygon]) {
        self.name = name
        self.polygons = polygons
        let biggest = polygons.max {
            $0.boundingMapRect.size.width * $0.boundingMapRect.size.height <
            $1.boundingMapRect.size.width * $1.boundingMapRect.size.height
        }
        labelRect = biggest?.boundingMapRect ?? .null
        labelPoint = biggest.map(Self.centroid) ?? MKMapPoint(x: labelRect.midX, y: labelRect.midY)
    }

    /// Area-weighted centroid; falls back to the bounding-box centre if that lands outside the shape.
    private static func centroid(_ poly: MKPolygon) -> MKMapPoint {
        let pts = poly.points()
        let n = poly.pointCount
        var a = 0.0, cx = 0.0, cy = 0.0
        for i in 0..<n {
            let p = pts[i], q = pts[(i + 1) % n]
            let cross = p.x * q.y - q.x * p.y
            a += cross; cx += (p.x + q.x) * cross; cy += (p.y + q.y) * cross
        }
        let box = poly.boundingMapRect
        guard abs(a) > 0 else { return MKMapPoint(x: box.midX, y: box.midY) }
        let c = MKMapPoint(x: cx / (3 * a), y: cy / (3 * a))
        return ringContains(poly, c) ? c : MKMapPoint(x: box.midX, y: box.midY)
    }

    func contains(_ point: MKMapPoint) -> Bool {
        polygons.contains { poly in
            guard poly.boundingMapRect.contains(point), Self.ringContains(poly, point) else { return false }
            let inHole = (poly.interiorPolygons ?? []).contains { Self.ringContains($0, point) }
            return !inHole
        }
    }

    fileprivate static func ringContains(_ poly: MKPolygon, _ p: MKMapPoint) -> Bool {
        let pts = poly.points()
        let n = poly.pointCount
        var inside = false
        var j = n - 1
        for i in 0..<n {
            let a = pts[i], b = pts[j]
            if (a.y > p.y) != (b.y > p.y),
               p.x < (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

@MainActor
@Observable
final class DataStore {
    private(set) var elections: [ElectionInfo] = []
    private var electionCache: [String: Election] = [:]
    private var shapeCache: [String: [SeatShape]] = [:]
    var loadError: String?

    init() {
        RemoteLayout.current = economyData?.layout
        do {
            elections = try Self.decode([ElectionInfo].self, file: "elections")
        } catch {
            loadError = "Couldn't load election list: \(error.localizedDescription)"
        }
        loadCouncils(councilFiles)
        // Live counts for elections that aren't bundled (e.g. NSW 2027): show them if this device has a copy.
        for (id, source) in LiveSource.byElectionID where source.upcoming != nil && !elections.contains(where: { $0.id == id }) {
            let copies = [Self.loadSavedLive(id), Self.loadRemote(id)].compactMap { $0 }
            if let newest = copies.max(by: { (Self.vecDate($0.updated) ?? .distantPast) < (Self.vecDate($1.updated) ?? .distantPast) }) {
                add(newest)
            }
        }
        // A federal or Tasmanian count found earlier (its id, e.g. fed-2028, is only known once found).
        for id in Self.savedUndatedIDs() where !elections.contains(where: { $0.id == id }) {
            let copies = [Self.loadSavedLive(id), Self.loadRemote(id)].compactMap { $0 }
            if let newest = copies.max(by: { (Self.vecDate($0.updated) ?? .distantPast) < (Self.vecDate($1.updated) ?? .distantPast) }) {
                add(newest)
            }
        }
        // Start from the newest live count this device has fetched before, if any.
        for id in LiveSource.byElectionID.keys where LiveSource.byElectionID[id]?.upcoming == nil {
            guard let bundled = election(id) else { continue }
            // A finished VEC count bundled with 1.2 supersedes provisional and pre-audit caches.
            if id == "vic-2026", !bundled.isProvisional { continue }
            let candidates = [Self.loadSavedLive(id), Self.loadRemote(id)].compactMap { $0 }
                .filter { Self.canRefresh(bundled, with: $0) }
            guard let newest = candidates.max(by: { (Self.vecDate($0.updated) ?? .distantPast) < (Self.vecDate($1.updated) ?? .distantPast) })
            else { continue }
            if newest.isProvisional, let s = Self.vecDate(newest.updated), let b = Self.vecDate(bundled.updated), s <= b { continue }
            apply(newest)
        }
    }

    /// Read the larger bundled files (voting records, photos) off the main thread, so launch isn't held up.
    func loadLocalData() async {
        async let policies = Task.detached(priority: .userInitiated) { DataStore.loadPolicies() }.value
        async let photoData = Task.detached(priority: .utility) {
            DataStore.loadNewest("photos.json", as: PhotoData.self)
        }.value
        async let videoData = Task.detached(priority: .utility) {
            DataStore.recordings()
        }.value
        if policyData == nil { policyData = await policies }
        if nswVotes == nil {
            nswVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-nsw.json", as: PolicyData.self) }.value
        }
        if vicVotes == nil {
            vicVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-vic.json", as: PolicyData.self) }.value
        }
        if saVotes == nil {
            saVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-sa.json", as: PolicyData.self) }.value
        }
        if qldVotes == nil {
            qldVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-qld.json", as: PolicyData.self) }.value
        }
        if ntVotes == nil {
            ntVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-nt.json", as: PolicyData.self) }.value
        }
        if actVotes == nil {
            actVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-act.json", as: PolicyData.self) }.value
        }
        if tasVotes == nil {
            tasVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-tas.json", as: PolicyData.self) }.value
        }
        policiesLoaded = true
        photos = MemberPhotos(await photoData)
        videos = await videoData
    }

    /// Photos of current federal MPs and senators (Wikimedia Commons), newest of downloaded and bundled.
    /// Read off the main thread so a large photo file doesn't hold up launch; views fill in when it's ready.
    private(set) var photos = MemberPhotos(nil)
    private(set) var chambers = DataStore.loadNewest("current.json", as: [String: Chamber].self) ?? [:]
    private(set) var nswGuide = DataStore.loadNewest("nsw-guide.json", as: NSWBallot.self)
    nonisolated private static func recordings() -> VideoLibrary {
        VideoLibrary(loadNewest("videos.json", as: VideoData.self),
                     victoria: loadNewest("videos-vic.json", as: VideoData.self),
                     states: loadNewest("videos-states.json", as: [VideoData].self) ?? [])
    }
    private(set) var videos = VideoLibrary(nil)
    /// Election debates (official broadcaster uploads), built by tools/build_debates.py.
    private(set) var debates: [Debate] = DataStore.loadNewest("debates.json", as: DebateData.self)?.debates ?? []
    func debates(for electionID: String) -> [Debate] { debates.filter { $0.election == electionID } }
    /// Premiers, chief ministers and prime ministers since 2005, by jurisdiction id.
    private(set) var leaders: [String: [Leader]] = DataStore.loadNewest("leaders.json", as: [String: [Leader]].self) ?? [:]

    func leaders(of j: Jurisdiction) -> [Leader] { leaders[j.rawValue] ?? [] }

    private func loadPhotos() async {
        let data = await Task.detached(priority: .utility) {
            DataStore.loadNewest("photos.json", as: PhotoData.self)
        }.value
        photos = MemberPhotos(data)
    }

    private static func loadRemote(_ id: String) -> Election? {
        guard let url = RemoteData.cachedFile("\(id).json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Election.self, from: data)
    }

    // MARK: Voting records

    /// They Vote For You data: the site's copy if downloaded, else the bundled one.
    private(set) var policyData: PolicyData?
    /// False until the bundled voting records have been read (screens show a spinner meanwhile).
    private(set) var policiesLoaded = false
    /// NSW Parliament votes (its Hansard), in the same shape as the federal data.
    private(set) var nswVotes: PolicyData?
    /// Victorian Parliament votes (its official minutes), in the same shape.
    private(set) var vicVotes: PolicyData?
    /// Queensland Parliament votes (its Record of Proceedings), in the same shape.
    private(set) var qldVotes: PolicyData?
    /// South Australian Parliament votes (its official minutes), in the same shape.
    private(set) var saVotes: PolicyData?
    /// Tasmanian House of Assembly votes (its Votes and Proceedings), in the same shape.
    private(set) var tasVotes: PolicyData?
    /// ACT Legislative Assembly votes (its Hansard), in the same shape.
    private(set) var actVotes: PolicyData?
    /// NT Legislative Assembly votes (its Minutes of Proceedings), in the same shape.
    private(set) var ntVotes: PolicyData?

    /// A state parliament's votes, where the app has them.
    func stateVotes(_ j: Jurisdiction) -> PolicyData? {
        switch j {
        case .nsw: nswVotes
        case .vic: vicVotes
        case .qld: qldVotes
        case .sa: saVotes
        case .tas: tasVotes
        case .act: actVotes
        case .nt: ntVotes
        default: nil
        }
    }

    nonisolated private static func loadPolicies() -> PolicyData? {
        // Whichever copy is newer (the one downloaded from the data site, or the one shipped in the app),
        // judged by when each was built.
        loadNewest("policies.json", as: PolicyData.self)
    }

    // MARK: Economy

    /// RBA / ABS / ASIC indicators: the site's copy if newer, else the bundled one.
    private(set) var economyData: EconomyData? = DataStore.loadNewest("economy.json", as: EconomyData.self) {
        didSet { econSeriesCache = nil; RemoteLayout.current = economyData?.layout }
    }
    /// Every figure as dates and values, built once per data load (the charts redraw on every toggle).
    @ObservationIgnored private var econSeriesCache: [String: EconSeries]?
    var econSeries: [String: EconSeries] {
        if let c = econSeriesCache { return c }
        let built = economyData.map(EconSeries.all) ?? [:]
        econSeriesCache = built
        return built
    }

    func refreshEconomy() async {
        if (try? await RemoteData.sync(["economy.json"]))?.isEmpty == false {
            economyData = Self.loadNewest("economy.json", as: EconomyData.self)
        }
    }

    /// Newer of the downloaded and bundled copies of a data file.
    nonisolated static func loadNewest<T: Decodable>(_ name: String, as: T.Type) -> T? {
        let base = (name as NSString).deletingPathExtension
        let remote = RemoteData.cachedFile(name)
        let candidates = [remote,
                          Bundle.main.url(forResource: base, withExtension: "json", subdirectory: "Data")].compactMap { $0 }
        // The downloaded copy counts from when the site built it, not when it was downloaded: otherwise a copy
        // downloaded after an app update would win over newer data bundled in the update.
        let remoteBuilt = RemoteData.builtDate(name)
        func modified(_ u: URL) -> Date {
            if u == remote, let d = remoteBuilt { return d }
            return (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        }
        // Vote files say how recent their votes are, so go by that first: the bundled copy's file date is only
        // when the app was built, which would let old bundled votes win over newer downloaded ones.
        let isVotes = name == "policies.json" || name.hasPrefix("votes-")
        let ages = Dictionary(uniqueKeysWithValues: candidates.map {
            ($0, (data: isVotes && candidates.count > 1 ? votesDate($0) : nil, file: modified($0)))
        })
        func isNewer(_ a: URL, _ b: URL) -> Bool {
            guard let x = ages[a], let y = ages[b] else { return false }
            if let p = x.data, let q = y.data, p != q { return p > q }
            return x.file > y.file
        }
        for url in candidates.sorted(by: isNewer) {
            if let d = try? Data(contentsOf: url), let v = try? JSONDecoder().decode(T.self, from: d) { return v }
        }
        return nil
    }

    /// How recent a vote file's data is, from its own "fetched" date ("2026-12-24", or "27 Dec 2026" federally).
    nonisolated private static func votesDate(_ url: URL) -> Date? {
        struct Stamp: Decodable { let fetched: String }
        guard let d = try? Data(contentsOf: url), let raw = try? JSONDecoder().decode(Stamp.self, from: d).fetched else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU")
        for format in ["yyyy-MM-dd", "d MMM yyyy"] {
            f.dateFormat = format
            if let date = f.date(from: raw) { return date }
        }
        return nil
    }

    private static let watchFiles = ["videos-vic.json", "videos.json", "videos-states.json", "debates.json"]

    /// A failed votes or photos download should never prevent a Watch refresh.
    func refreshWatch() async {
        _ = try? await RemoteData.sync(Self.watchFiles)
        videos = await Task.detached(priority: .utility) { DataStore.recordings() }.value
        debates = Self.loadNewest("debates.json", as: DebateData.self)?.debates ?? debates
    }

    /// Check the data site for newer voting records (cheap: one small manifest request if unchanged).
    /// Votes come first and show as soon as they arrive (Home's "Latest vote"), without waiting for the rest.
    func refreshPolicies() async {
        await refreshFiles(["policies.json", "votes-nsw.json", "votes-vic.json", "votes-qld.json", "votes-sa.json", "votes-tas.json", "votes-act.json", "votes-nt.json"])
        await refreshFiles(["photos.json", "leaders.json", "current.json", "nsw-guide.json"] + Self.watchFiles + councilFiles)
    }

    private func refreshFiles(_ names: [String]) async {
        let updated = (try? await RemoteData.sync(names, skippingFailures: true)) ?? []
        loadCouncils(councilFiles.filter(updated.contains))
        if updated.contains("votes-nsw.json") {
            nswVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-nsw.json", as: PolicyData.self) }.value
        }
        if updated.contains("votes-vic.json") {
            vicVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-vic.json", as: PolicyData.self) }.value
        }
        if updated.contains("votes-sa.json") {
            saVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-sa.json", as: PolicyData.self) }.value
        }
        if updated.contains("votes-qld.json") {
            qldVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-qld.json", as: PolicyData.self) }.value
        }
        if updated.contains("votes-nt.json") {
            ntVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-nt.json", as: PolicyData.self) }.value
        }
        if updated.contains("votes-act.json") {
            actVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-act.json", as: PolicyData.self) }.value
        }
        if updated.contains("votes-tas.json") {
            tasVotes = await Task.detached(priority: .utility) { DataStore.loadNewest("votes-tas.json", as: PolicyData.self) }.value
        }
        if updated.contains("leaders.json") {
            leaders = Self.loadNewest("leaders.json", as: [String: [Leader]].self) ?? leaders
        }
        if updated.contains("policies.json") {
            policyData = await Task.detached(priority: .userInitiated) { DataStore.loadPolicies() }.value
        }
        if updated.contains("photos.json") { await loadPhotos() }
        if updated.contains("debates.json") {
            debates = Self.loadNewest("debates.json", as: DebateData.self)?.debates ?? debates
        }
        if updated.contains("current.json") {
            chambers = Self.loadNewest("current.json", as: [String: Chamber].self) ?? chambers
        }
        if updated.contains("nsw-guide.json") {
            nswGuide = Self.loadNewest("nsw-guide.json", as: NSWBallot.self) ?? nswGuide
        }
        if updated.contains(where: { $0.hasPrefix("videos") }) {
            videos = await Task.detached(priority: .utility) { DataStore.recordings() }.value
        }
    }

    /// Parses the electoral commission's "Saturday, 28 November 2026 23:20:16" timestamps.
    static func vecDate(_ raw: String?) -> Date? {
        guard let raw else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "Australia/Melbourne")
        f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
        return f.date(from: raw)
    }

    /// Older caches and site builds read party names as candidates after the VEC changed its tables.
    /// Reject those copies before they can replace the bundled results, including on a cold launch.
    static func canRefresh(_ base: Election, with next: Election) -> Bool {
        guard base.id == next.id else { return false }
        guard base.id == "vic-2026" else { return true }
        guard next.seats.count == base.seats.count, Set(next.seats.map(\.name)) == Set(base.seats.map(\.name)),
              next.declaredSeatCount >= base.declaredSeatCount else { return false }
        if next.isProvisional, let old = vecDate(base.updated), let new = vecDate(next.updated), new < old { return false }
        return next.seats.allSatisfy { seat in
            seat.tcp.allSatisfy { finalist in
                seat.candidates.contains { $0.name == finalist.name && $0.party == finalist.party }
            }
        }
    }

    private static func savedLiveURL(_ id: String) -> URL {
        URL.cachesDirectory.appending(path: "live-\(id).json")
    }

    /// Ids of federal and Tasmanian live counts this device has a copy of (saved, or downloaded from the data site).
    private static func savedUndatedIDs() -> [String] {
        let fm = FileManager.default
        var ids = Set<String>()
        for name in (try? fm.contentsOfDirectory(atPath: URL.cachesDirectory.path)) ?? []
        where name.hasPrefix("live-") && name.hasSuffix(".json") {
            ids.insert(String(name.dropFirst("live-".count).dropLast(".json".count)))
        }
        if let dir = RemoteData.cachedFile("")?.path, let names = try? fm.contentsOfDirectory(atPath: dir) {
            for name in names where name.hasSuffix(".json") { ids.insert(String(name.dropLast(".json".count))) }
        }
        return ids.filter(LiveSource.isLiveUndated).sorted()
    }

    private static func loadSavedLive(_ id: String) -> Election? {
        guard let data = try? Data(contentsOf: savedLiveURL(id)) else { return nil }
        return try? JSONDecoder().decode(Election.self, from: data)
    }

    /// Add an election the app doesn't bundle (a new live count), or update it if it's already listed.
    private func add(_ e: Election) {
        guard !elections.contains(where: { $0.id == e.id }) else { apply(e); return }
        electionCache[e.id] = e
        elections.append(ElectionInfo(id: e.id, jurisdiction: e.jurisdiction, title: e.title, year: e.year, date: e.date,
                                      boundarySet: e.boundarySet, seatCount: e.seatCount,
                                      provisional: e.provisional, updated: e.updated, counted: e.counted))
    }

    /// Look for new live counts that aren't bundled in the app, from polls closing onwards: first on the data site
    /// (one fetch from the electoral commission serves every user), else from the commission directly.
    func discoverLiveElections() async {
        for (id, source) in LiveSource.byElectionID {
            guard let upcoming = source.upcoming, Date.now >= upcoming.pollsClose,
                  !elections.contains(where: { $0.id == id }) else { continue }
            if RemoteData.isConfigured {
                _ = try? await RemoteData.sync(["\(id).json"])
                if let e = Self.loadRemote(id) {
                    add(e)
                    continue
                }
            }
            guard let e = try? await LiveResults.fetch(source, base: upcoming.emptyElection(id: id),
                                                       previous: election(source.previousElectionID)) else { continue }
            add(e)
            try? JSONEncoder().encode(e).write(to: Self.savedLiveURL(id), options: .atomic)
            lastLiveFetch[id] = .now
        }
        let listed: [String]? = RemoteData.isConfigured ? (try? await RemoteData.listedFiles()) : nil
        await discoverFederal(listed: listed)
        await discoverTasmania(listed: listed)
    }

    /// Add the data site's copies of counts matching `isLive` the app doesn't have yet. True if the site's copy is
    /// fresh enough (rebuilt in the last 25 minutes) that there's no need to ask the commission directly.
    private func addListed(_ listed: [String]?, _ isLive: (String) -> Bool) async -> Bool {
        guard let listed else { return false }
        for name in listed where name.hasSuffix(".json") {
            let id = String(name.dropLast(".json".count))
            guard isLive(id), !elections.contains(where: { $0.id == id }) else { continue }
            _ = try? await RemoteData.sync([name])
            if let e = Self.loadRemote(id) { add(e) }
        }
        if let generated = RemoteData.lastGenerated, Date.now.timeIntervalSince(generated) < 25 * 60 { return true }
        return false
    }

    /// A federal election has no fixed date, so look for its count: on the data site's list of files, or (if the site
    /// isn't set up or hasn't rebuilt for 25 minutes) in the AEC's tally room, which is empty between elections.
    private func discoverFederal(listed: [String]?) async {
        guard !elections.contains(where: { LiveSource.isLiveFederal($0.id) && $0.isProvisional }) else { return }
        if await addListed(listed, LiveSource.isLiveFederal) { return }
        guard let count = try? await LiveResults.fetchAEC(LiveSource.federal.base) else { return }
        let id = "fed-\(count.year)"
        guard LiveSource.isLiveFederal(id), !elections.contains(where: { $0.id == id }), !count.seats.isEmpty else { return }
        let base = Election(id: id, jurisdiction: .federal, title: "\(count.year) Federal Election", year: count.year,
                            date: count.pollingDay ?? "", boundarySet: election(LiveSource.federal.previousElectionID)?.boundarySet ?? "fed2025",
                            seatCount: 0, summary: [], seats: [], provisional: true, updated: nil, counted: nil)
        let e = LiveResults.assemble(base: base, seats: count.seats.sorted { $0.name < $1.name }, updated: count.updated)
        add(e)
        try? JSONEncoder().encode(e).write(to: Self.savedLiveURL(id), options: .atomic)
        lastLiveFetch[id] = .now
    }

    /// Tasmania's next election has no fixed date either: look on the data site, else on the TEC's results pages
    /// for each year since the last bundled election (one request a year while there's nothing up).
    private func discoverTasmania(listed: [String]?) async {
        guard !elections.contains(where: { LiveSource.isLiveTasmania($0.id) && $0.isProvisional }) else { return }
        if await addListed(listed, LiveSource.isLiveTasmania) { return }
        let source = LiveSource.tasmania
        let have = Set(elections.filter { $0.jurisdiction == .tas }.map(\.year))
        let thisYear = Calendar(identifier: .gregorian).component(.year, from: .now)
        let years = stride(from: thisYear, to: LiveSource.lastBundledTasmanianYear, by: -1).filter { !have.contains($0) }
        let previous = election(source.previousElectionID)
        guard !years.isEmpty,
              let count = try? await LiveResults.fetchTEC(source.base, years: years,
                                                          previous: LiveResults.previousShares(previous)) else { return }
        let id = "tas-\(count.year)"
        guard LiveSource.isLiveTasmania(id), !elections.contains(where: { $0.id == id }) else { return }
        let base = Election(id: id, jurisdiction: .tas, title: "\(count.year) Tasmanian State Election", year: count.year,
                            date: count.pollingDay ?? "", boundarySet: previous?.boundarySet ?? "tas-sed2025",
                            seatCount: 0, summary: [], seats: [], provisional: true, updated: nil, counted: nil)
        let e = LiveResults.assemble(base: base, seats: count.seats.sorted { $0.name < $1.name }, updated: count.updated)
        add(e)
        try? JSONEncoder().encode(e).write(to: Self.savedLiveURL(id), options: .atomic)
        lastLiveFetch[id] = .now
    }

    /// Use these results for an election everywhere in the app (map, lists, year strip).
    private func apply(_ e: Election) {
        electionCache[e.id] = e
        if let i = elections.firstIndex(where: { $0.id == e.id }) {
            let old = elections[i]
            elections[i] = ElectionInfo(
                id: old.id, jurisdiction: old.jurisdiction, title: old.title, year: old.year, date: old.date,
                boundarySet: old.boundarySet, seatCount: e.seatCount,
                provisional: e.provisional, updated: e.updated, counted: e.counted)
        }
    }

    // MARK: Live counts

    enum LiveStatus: Equatable { case idle, updating, failed(String) }
    private(set) var liveStatus: [String: LiveStatus] = [:]
    /// When the app last fetched a live count successfully (device time).
    private(set) var lastLiveFetch: [String: Date] = [:]
    /// Consecutive failed refreshes, for backing off.
    private(set) var liveFailures: [String: Int] = [:]

    /// True for an election that's still being counted and has a live source the app can fetch.
    func isLive(_ id: String) -> Bool {
        LiveSource.forElection(id) != nil && (elections.first { $0.id == id }?.isProvisional ?? false)
    }

    /// Fetch the latest count. On failure the previous results stay on screen and the status says why.
    /// Upper house counts by election id (Victoria's Legislative Council for vic-2026), from council-<id>.json.
    /// Upper house results by election id, from council-<id>.json (filled in at launch), plus "tas" for
    /// Tasmania's separately elected Legislative Council.
    private(set) var councils: [String: UpperHouse] = [:]

    /// Every council file the app knows about: one per election with an upper house, and Tasmania's.
    private var councilFiles: [String] { elections.map { "council-\($0.id).json" } + ["council-tas.json"] + (elections.contains { $0.id == "nsw-2027" } ? [] : ["council-nsw-2027.json"]) }

    private func loadCouncils(_ files: [String]) {
        for f in files {
            let id = String(f.dropFirst("council-".count).dropLast(".json".count))
            if let c = Self.loadNewest(f, as: UpperHouse.self) { councils[id] = c }
        }
    }

    /// The upper house now: the latest election's chamber, or Tasmania's Legislative Council.
    func currentCouncil(_ j: Jurisdiction) -> UpperHouse? {
        if j == .tas { return councils["tas"] }
        guard let id = elections(for: j).last?.id else { return nil }
        if let c = councils[id] { return c }
        // A new lower house election with no upper house count yet (shouldn't happen, but keep the last one).
        return elections(for: j).reversed().lazy.compactMap { self.councils[$0.id] }.first
    }

    func refreshNSWGuide() async {
        _ = try? await RemoteData.sync(["nsw-guide.json", "council-nsw-2027.json"])
        nswGuide = Self.loadNewest("nsw-guide.json", as: NSWBallot.self) ?? nswGuide
        loadCouncils(["council-nsw-2027.json"])
    }

    func refreshLive(_ id: String) async {
        guard let source = LiveSource.forElection(id), let base = election(id),
              liveStatus[id] != .updating else { return }
        liveStatus[id] = .updating
        liveLog.info("refresh start \(id, privacy: .public)")
        defer { liveLog.info("refresh end \(id, privacy: .public) status=\(String(describing: self.liveStatus[id]), privacy: .public)") }
        do {
            let fresh: Election
            // One server fetch from the VEC serves every user; the app just downloads the result.
            // GitHub sometimes delays the scheduled rebuild by hours, so when the server's copy is more
            // than 25 minutes old the app reads the VEC itself.
            var serverCopy: Election?
            if RemoteData.isConfigured {
                if (try? await RemoteData.sync(["\(id).json", "council-\(id).json"]))?.contains("council-\(id).json") == true,
                   let c = Self.loadNewest("council-\(id).json", as: UpperHouse.self) {
                    councils[id] = c
                }
                if let generated = RemoteData.lastGenerated, Date.now.timeIntervalSince(generated) < 25 * 60,
                   let remote = Self.loadRemote(id), Self.canRefresh(base, with: remote) {
                    serverCopy = remote
                }
            }
            if let serverCopy {
                fresh = serverCopy
            } else {
                fresh = try await LiveResults.fetch(source, base: base, previous: election(source.previousElectionID))
                guard Self.canRefresh(base, with: fresh) else { throw LiveResultsError.nothingParsed }
            }
            apply(fresh)
            try? JSONEncoder().encode(fresh).write(to: Self.savedLiveURL(id), options: .atomic)
            lastLiveFetch[id] = .now
            liveFailures[id] = 0
            liveStatus[id] = .idle
        } catch is CancellationError {
            liveStatus[id] = .idle
        } catch {
            liveFailures[id, default: 0] += 1
            liveStatus[id] = .failed(error.localizedDescription)
        }
    }

    /// Jurisdictions that have at least one election bundled, in display order.
    var availableJurisdictions: [Jurisdiction] {
        let have = Set(elections.map(\.jurisdiction))
        return Jurisdiction.allCases.filter(have.contains)
    }

    func elections(for j: Jurisdiction) -> [ElectionInfo] {
        elections.filter { $0.jurisdiction == j }.sorted { $0.year < $1.year }
    }

    func election(_ id: String) -> Election? {
        if let e = electionCache[id] { return e }
        // A live count that isn't bundled is only known once fetched (see discoverLiveElections).
        if LiveSource.isUnbundled(id) { return nil }
        do {
            let e = try Self.decode(Election.self, file: id)
            electionCache[id] = e
            return e
        } catch {
            loadError = "Couldn't load \(id): \(error.localizedDescription)"
            return nil
        }
    }

    func shapes(_ boundarySet: String) -> [SeatShape] {
        if let s = shapeCache[boundarySet] { return s }
        guard let url = Bundle.main.url(forResource: "geo-\(boundarySet)", withExtension: "json", subdirectory: "Data"),
              let data = try? Data(contentsOf: url),
              let objects = try? MKGeoJSONDecoder().decode(data) else { return [] }
        // Group polygons by electorate name so each electorate is exactly one shape (unique map IDs).
        var byName: [String: [MKPolygon]] = [:]
        var order: [String] = []
        for case let feature as MKGeoJSONFeature in objects {
            guard let props = feature.properties,
                  let dict = try? JSONSerialization.jsonObject(with: props) as? [String: Any],
                  let name = dict["name"] as? String else { continue }
            var polys: [MKPolygon] = []
            for g in feature.geometry {
                if let p = g as? MKPolygon { polys.append(p) }
                if let mp = g as? MKMultiPolygon { polys.append(contentsOf: mp.polygons) }
            }
            if byName[name] == nil { order.append(name) }
            byName[name, default: []].append(contentsOf: polys)
        }
        let shapes = order.map { SeatShape(name: $0, polygons: byName[$0] ?? []) }
        shapeCache[boundarySet] = shapes
        return shapes
    }

    /// Every result for a seat name across all elections in a jurisdiction (oldest first).
    func history(of seatKey: String, in j: Jurisdiction) -> [(ElectionInfo, Seat)] {
        elections(for: j).compactMap { info in
            guard let e = election(info.id),
                  let s = e.seats.first(where: { $0.key == seatKey }) else { return nil }
            return (info, s)
        }
    }

    private static func decode<T: Decodable>(_ type: T.Type, file: String) throws -> T {
        guard let url = Bundle.main.url(forResource: file, withExtension: "json", subdirectory: "Data") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
    }
}
