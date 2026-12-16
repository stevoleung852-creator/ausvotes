import Foundation

/// Where to fetch a live count for an election that is still being counted.
struct LiveSource: Sendable {
    /// Each electoral commission publishes results its own way.
    enum Format: Sendable {
        /// Victorian Electoral Commission: an index page linking one page per district.
        case vec(indexPath: String, districtPathPrefix: String)
        /// NSW Electoral Commission's results site ("VTR"), by event code (e.g. SG2701).
        case nswec(event: String)
        /// Australian Electoral Commission's tally room: CSV downloads for whichever event it has up.
        case aec
        /// Electoral Commission of Queensland: static JSON, with the event found by year in its election list.
        case ecq(year: Int)
        /// Elections ACT's results site: one page with every electorate's first preferences, for the year's election.
        case electionsACT(year: Int)
        /// WA Electoral Commission's results API (JSON), with the event found by year in its election list.
        case waec(year: Int)
        /// Electoral Commission of SA's results API (JSON), with the event found by year in its election list.
        case ecsa(year: Int)
        /// No live count the app can read itself: only the data site's copy, once the count is over (NT, whose
        /// commission's website refuses automated requests).
        case dataSiteOnly
        /// Tasmanian Electoral Commission: a results page per division, with first preferences and the distribution
        /// of preferences as HTML fragments, for the election's year.
        case tec
    }

    let base: URL
    let format: Format
    /// Election to compare against for swings (same district names).
    let previousElectionID: String
    /// For an election that isn't bundled in the app: what to call it, and when its count can start.
    /// It appears in the app once the data site (or the commission) has results.
    let upcoming: Upcoming?

    struct Upcoming: Sendable {
        let jurisdiction: Jurisdiction
        let title: String
        let year: Int
        let date: String
        let boundarySet: String
        let pollsClose: Date

        func emptyElection(id: String) -> Election {
            Election(id: id, jurisdiction: jurisdiction, title: title, year: year, date: date, boundarySet: boundarySet,
                     seatCount: 0, summary: [], seats: [], provisional: true, updated: nil, counted: nil)
        }
    }

    static let byElectionID: [String: LiveSource] = [
        "vic-2026": LiveSource(
            base: URL(string: "https://www.vec.vic.gov.au")!,
            format: .vec(indexPath: "/results/2026-results/district-election-page",
                         districtPathPrefix: "/results/2026-results/district-election-page/results-by-district/"),
            previousElectionID: "vic-2022", upcoming: nil),
        "nsw-2027": LiveSource(
            base: URL(string: "https://vtr.elections.nsw.gov.au")!,
            format: .nswec(event: "SG2701"),
            previousElectionID: "nsw-2023",   // same 93 districts and boundaries
            upcoming: Upcoming(jurisdiction: .nsw, title: "2027 New South Wales State Election", year: 2027,
                               date: "13 Mar 2027", boundarySet: "nsw-sed2022",
                               // 6 pm AEDT, 13 March 2027
                               pollsClose: Date(timeIntervalSince1970: 1_804_921_200))),
        "qld-2028": LiveSource(
            base: URL(string: "https://resultsdata.elections.qld.gov.au")!,
            format: .ecq(year: 2028),
            previousElectionID: "qld-2024",   // same 93 electorates and boundaries
            upcoming: Upcoming(jurisdiction: .qld, title: "2028 Queensland State Election", year: 2028,
                               date: "28 Oct 2028", boundarySet: "qld-sed2024",
                               // 6 pm AEST, 28 October 2028
                               pollsClose: Date(timeIntervalSince1970: 1_856_332_800))),
        "act-2028": LiveSource(
            base: URL(string: "https://www.electionresults.act.gov.au")!,
            format: .electionsACT(year: 2028),
            previousElectionID: "act-2024",   // same five electorates and boundaries
            upcoming: Upcoming(jurisdiction: .act, title: "2028 ACT Territory Election", year: 2028,
                               date: "21 Oct 2028", boundarySet: "act-sed2024",
                               // 6 pm AEDT, 21 October 2028
                               pollsClose: Date(timeIntervalSince1970: 1_855_724_400))),
        "wa-2029": LiveSource(
            base: URL(string: "https://eis.waec.wa.gov.au/api")!,
            format: .waec(year: 2029),
            previousElectionID: "wa-2025",   // same 59 districts and boundaries
            upcoming: Upcoming(jurisdiction: .wa, title: "2029 Western Australian State Election", year: 2029,
                               date: "10 Mar 2029", boundarySet: "wa-sed2025",
                               // 6 pm AWST, 10 March 2029
                               pollsClose: Date(timeIntervalSince1970: 1_867_831_200))),
        "nt-2028": LiveSource(
            base: URL(string: "https://ntec.nt.gov.au")!,
            format: .dataSiteOnly,
            previousElectionID: "nt-2024",
            upcoming: Upcoming(jurisdiction: .nt, title: "2028 Northern Territory Territory Election", year: 2028,
                               date: "26 Aug 2028", boundarySet: "nt-sed2024",
                               // 6 pm ACST, 26 August 2028. The data site publishes the result after the count.
                               pollsClose: Date(timeIntervalSince1970: 1_850_891_400))),
        "sa-2030": LiveSource(
            base: URL(string: "https://apim-ecsa-production.azure-api.net/results-display")!,
            format: .ecsa(year: 2030),
            previousElectionID: "sa-2026",   // same 47 districts and boundaries
            upcoming: Upcoming(jurisdiction: .sa, title: "2030 South Australian State Election", year: 2030,
                               date: "16 Mar 2030", boundarySet: "sa-sed2025",
                               // 6 pm ACDT, 16 March 2030
                               pollsClose: Date(timeIntervalSince1970: 1_899_876_600))),
    ]

    /// The next federal election. Its date isn't fixed, so it has no entry above: it's found by looking for a
    /// federal count on the data site or in the AEC's tally room (see DataStore.discoverLiveElections).
    static let federal = LiveSource(base: URL(string: "https://tallyroom.aec.gov.au")!, format: .aec,
                                    previousElectionID: "fed-2025", upcoming: nil)
    /// Newest federal election built into the app; a "fed-<year>" after it is a live count.
    static let lastBundledFederalYear = 2025

    static func isLiveFederal(_ id: String) -> Bool {
        guard id.hasPrefix("fed-"), let y = Int(id.dropFirst(4)) else { return false }
        return y > lastBundledFederalYear
    }

    /// Tasmania's next House of Assembly election. Its date isn't fixed either (an early election can be called),
    /// so it's found the same way as the federal one, by looking on the data site or the TEC's results pages.
    static let tasmania = LiveSource(base: URL(string: "https://www.tec.tas.gov.au")!, format: .tec,
                                     previousElectionID: "tas-2025", upcoming: nil)
    /// Newest Tasmanian election built into the app; a "tas-<year>" after it is a live count.
    static let lastBundledTasmanianYear = 2025

    static func isLiveTasmania(_ id: String) -> Bool {
        guard id.hasPrefix("tas-"), let y = Int(id.dropFirst(4)) else { return false }
        return y > lastBundledTasmanianYear
    }

    /// A live count for an election with no fixed date (federal or Tasmanian), whose id is only known once found.
    static func isLiveUndated(_ id: String) -> Bool { isLiveFederal(id) || isLiveTasmania(id) }

    /// Where to fetch an election's live count, if it has one.
    static func forElection(_ id: String) -> LiveSource? {
        byElectionID[id] ?? (isLiveFederal(id) ? federal : isLiveTasmania(id) ? tasmania : nil)
    }

    /// Not built into the app: only known once its count has been fetched.
    static func isUnbundled(_ id: String) -> Bool {
        byElectionID[id]?.upcoming != nil || isLiveUndated(id)
    }
}

enum LiveResultsError: LocalizedError {
    case noDistricts, nothingParsed, busy, offline, unavailable, notStarted
    var errorDescription: String? {
        switch self {
        case .notStarted: "Results aren't up yet."
        case .noDistricts: "The results site didn't list any districts."
        case .nothingParsed: "Couldn't read any district results."
        case .busy: "The results site is busy."
        case .offline: "You're offline."
        case .unavailable: "The results site isn't responding."
        }
    }
}

/// Downloads and parses a live count. Pure functions + URLSession; no UI state.
enum LiveResults {
    private static let majorParties: Set<Party> = [.ALP, .LIB, .NAT, .LNP, .CLP, .GRN]

    /// When the commission's two-candidate count is between the wrong pair (but its leader also leads on first
    /// preferences), is the seat still too close to call? It is when the leader is under 10 points ahead on first
    /// preferences, except when a major party leads, One Nation is second and the commission's count has the leader
    /// on 55%+ against the third candidate: Labor and Greens preferences put the major party well ahead of One Nation.
    /// The reverse (One Nation leading a major party) stays too close. Mirrors build_data.wrong_pair_too_close.
    static func wrongPairTooClose(fpLead: Double, leader: Party, second: Party, tcpLeaderPct: Double) -> Bool {
        if fpLead >= 10 { return false }
        if majorParties.contains(leader), second == .ONP, tcpLeaderPct >= 55 { return false }
        return true
    }
    /// How often the app refreshes a live count while it's on screen. Kept modest: every device
    /// running the app fetches ~90 pages from the electoral commission per refresh.
    static let refreshInterval: Duration = .seconds(10 * 60)
    /// Wait after consecutive failures: 10, 20, then 30 minutes.
    static func retryDelay(afterFailures n: Int) -> Duration { .seconds(min(n + 1, 3) * 10 * 60) }
    private static let maxConcurrentRequests = 2

    /// Previous result for swings: "district|party" -> first-preference %.
    static func previousShares(_ previous: Election?) -> [String: Double] {
        var prevShare: [String: Double] = [:]
        for s in previous?.seats ?? [] {
            for c in s.candidates { prevShare["\(s.name)|\(c.party.rawValue)", default: 0] += c.pct }
        }
        return prevShare
    }

    static func fetch(_ source: LiveSource, base: Election, previous: Election?) async throws -> Election {
        let prevShare = previousShares(previous)
        let results: [(Seat, String?)]
        switch source.format {
        case .vec(let indexPath, let prefix):
            results = try await fetchVEC(source.base, indexPath: indexPath, prefix: prefix, previous: prevShare)
        case .nswec(let event):
            results = try await fetchNSWEC(source.base, event: event, previous: prevShare)
        case .ecq(let year):
            results = try await fetchECQ(source.base, year: year, previous: prevShare)
        case .waec(let year):
            results = try await fetchWAEC(source.base, year: year, previous: prevShare)
        case .ecsa(let year):
            results = try await fetchECSA(source.base, year: year, previous: prevShare)
        case .dataSiteOnly:
            throw LiveResultsError.notStarted
        case .electionsACT(let year):
            // Only the data site reads the distribution of preferences (spreadsheets), so an electorate it has
            // already shown with its members elected keeps them.
            let done = Set(base.seats.filter { $0.declared == true }.map(\.name))
            results = try await fetchACT(source.base, year: year, previous: prevShare).filter { !done.contains($0.0.name) }
        case .aec:
            guard let count = try await fetchAEC(source.base) else { throw LiveResultsError.notStarted }
            results = count.seats.map { ($0, count.updated) }
        case .tec:
            guard let count = try await fetchTEC(source.base, years: [base.year], previous: prevShare) else {
                throw LiveResultsError.notStarted
            }
            results = count.seats.map { ($0, count.updated) }
        }
        var seats: [Seat] = []
        var updated: [String] = []
        for (seat, upd) in results where !seat.candidates.isEmpty {
            seats.append(seat)
            if let upd { updated.append(upd) }
        }
        guard !seats.isEmpty else { throw LiveResultsError.nothingParsed }
        // Keep districts we couldn't refresh this time, so the map never loses a seat.
        let got = Set(seats.map(\.name))
        seats += base.seats.filter { !got.contains($0.name) }
        seats.sort { $0.name < $1.name }
        return assemble(base: base, seats: seats, updated: latest(updated))
    }

    /// The most recent of the commission's "last updated" times ("Saturday, 28 November 2026 23:20:16").
    private static func latest(_ times: [String]) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
        return times.max { (f.date(from: $0) ?? .distantPast, $0.suffix(8)) < (f.date(from: $1) ?? .distantPast, $1.suffix(8)) }
    }

    /// Fetch pages a few at a time to go easy on the electoral commission's site. Failed pages are left out.
    private static func fetchAll(_ urls: [URL]) async throws -> [URL: String] {
        var pages: [URL: String] = [:]
        try await withThrowingTaskGroup(of: (URL, String?).self) { group in
            var it = urls.makeIterator()
            for _ in 0..<maxConcurrentRequests {
                guard let u = it.next() else { break }
                group.addTask { (u, try? await get(u)) }
            }
            while let (u, page) = try await group.next() {
                if let page { pages[u] = page }
                if let next = it.next() { group.addTask { (next, try? await get(next)) } }
            }
        }
        return pages
    }

    private static func fetchVEC(_ base: URL, indexPath: String, prefix: String,
                                 previous: [String: Double]) async throws -> [(Seat, String?)] {
        let index: String
        do { index = try await get(base.appending(path: indexPath)) } catch { throw friendly(error) }
        let paths = Array(Set(matches(#"href="(\#(NSRegularExpression.escapedPattern(for: prefix))[^"]+)""#, in: index).map { $0[1] }))
            .sorted()
        guard !paths.isEmpty else { throw LiveResultsError.noDistricts }
        let pages = try await fetchAll(paths.map { base.appending(path: $0) })
        return pages.values.compactMap { parseDistrict($0, previousShares: previous) }
    }

    // MARK: Australian Electoral Commission (mirrors tools/fetch_aec_live.py and build_data.py build_fed_live)

    struct AECCount { let event: String; let year: Int; let pollingDay: String?; let seats: [Seat]; let updated: String? }

    /// The federal count the AEC's tally room has up, or nil when it has none (between elections, or a by-election).
    static func fetchAEC(_ base: URL) async throws -> AECCount? {
        let home: String
        do { home = try await get(base) } catch LiveResultsError.unavailable { return nil } catch { throw friendly(error) }
        guard let event = matches(#"HouseDefault-(\d+)\.htm"#, in: home).first?[1] else { return nil }
        func file(_ name: String) -> URL { base.appending(path: "Downloads/\(name)-\(event).csv") }
        let firstURL = file("HouseFirstPrefsByCandidateByVoteTypeDownload")
        let first: String
        do { first = try await get(firstURL) } catch { throw friendly(error) }
        let (title, fp) = csv(first)
        guard let year = matches(#"^(\d{4}) Federal Election"#, in: title).first.flatMap({ Int($0[1]) }) else { return nil }
        let others = try await fetchAll(["HouseTcpByCandidateByVoteTypeDownload", "HouseMembersElectedDownload",
                                         "GeneralEnrolmentByDivisionDownload"].map(file))
        let (tcpTitle, tcp) = csv(others[file("HouseTcpByCandidateByVoteTypeDownload")] ?? "")
        let (electedTitle, elected) = csv(others[file("HouseMembersElectedDownload")] ?? "")
        let (_, enrol) = csv(others[file("GeneralEnrolmentByDivisionDownload")] ?? "")
        var enrolled: [String: Int] = [:]
        for r in enrol { enrolled[r["DivisionNm", default: ""]] = Int(r["Enrolment", default: ""]) }
        var won: [String: String] = [:]
        for r in elected { won[r["DivisionNm", default: ""]] = r["CandidateID"] }
        var fpByDiv: [String: [[String: String]]] = [:], tcpByDiv: [String: [[String: String]]] = [:]
        var order: [String] = []
        for r in fp {
            let d = r["DivisionNm", default: ""]
            if fpByDiv[d] == nil { order.append(d) }
            fpByDiv[d, default: []].append(r)
        }
        for r in tcp { tcpByDiv[r["DivisionNm", default: ""], default: []].append(r) }
        let seats = order.compactMap { d in
            parseAECDivision(name: d, firstPreferences: fpByDiv[d] ?? [], tcp: tcpByDiv[d] ?? [],
                             electedID: won[d], enrolled: enrolled[d])
        }
        let generated = [title, tcpTitle, electedTitle].compactMap(aecGenerated)
        let updated = generated.max().map { d -> String in
            let f = DateFormatter(); f.locale = Locale(identifier: "en_AU"); f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
            f.timeZone = TimeZone(identifier: "Australia/Sydney")
            return f.string(from: d)
        }
        return AECCount(event: event, year: year, pollingDay: aecGenerated(title).map(pollingDay), seats: seats, updated: updated)
    }

    /// "… Generated:2025-05-04T00:25:22 …" (Canberra time).
    private static func aecGenerated(_ title: String) -> Date? {
        guard let raw = matches(#"Generated:(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)"#, in: title).first?[1] else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        return f.date(from: raw)
    }

    /// The Saturday on or before a date, as "3 May 2025" (counting starts at 6 pm on polling day).
    static func pollingDay(_ d: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Australia/Sydney")!
        let back = (cal.component(.weekday, from: d) - 7 + 7) % 7   // Saturday is weekday 7
        let sat = cal.date(byAdding: .day, value: -back, to: d) ?? d
        let f = DateFormatter(); f.locale = Locale(identifier: "en_AU"); f.dateFormat = "d MMM yyyy"
        f.timeZone = cal.timeZone
        return f.string(from: sat)
    }

    /// One division from its rows in the first-preference and TCP files (mirrors build_data.parse_aec_division).
    static func parseAECDivision(name: String, firstPreferences rows: [[String: String]], tcp tcpRows: [[String: String]],
                                 electedID: String?, enrolled: Int?) -> Seat? {
        func isInformal(_ r: [String: String]) -> Bool {
            r["CandidateID"] == "999" || r["Surname", default: ""].trimmingCharacters(in: .whitespaces).lowercased() == "informal"
        }
        struct Row { let id: String; let name: String; let party: Party; let partyName: String; let votes: Int; let swing: Double? }
        func row(_ r: [String: String]) -> Row {
            let pn = r["PartyNm", default: ""]
            return Row(id: r["CandidateID", default: ""], name: aecName(given: r["GivenNm", default: ""], surname: r["Surname", default: ""]),
                       party: PartyMatcher.party(r["PartyAb", default: ""]), partyName: pn.isEmpty ? "Independent" : pn,
                       votes: Int(r["TotalVotes", default: ""]) ?? 0, swing: number(r["Swing", default: ""]))
        }
        let informal = rows.filter(isInformal).reduce(0) { $0 + (Int($1["TotalVotes", default: ""]) ?? 0) }
        let cands = rows.filter { !isInformal($0) }.map(row).sorted { $0.votes > $1.votes }
        guard !cands.isEmpty else { return nil }
        let state = rows.first?["StateAb"] ?? ""
        let pairs = tcpRows.map(row).sorted { $0.votes > $1.votes }
        let formal = cands.reduce(0) { $0 + $1.votes }
        let tcpTotal = pairs.reduce(0) { $0 + $1.votes }
        let elected = electedID ?? rows.first { $0["Elected"] == "Y" }?["CandidateID"]
        let declared = elected != nil
        var leader: String? = tcpTotal > 0 ? pairs.first?.id : cands.first?.id
        var inDoubt = false, tooClose = false, tcpPending = false, wrongPair = false
        let fpShare = { (i: Int) in pct(cands[i].votes, formal) }
        if !declared, !pairs.isEmpty, tcpTotal == 0 {
            // The AEC has picked a new pair (or not started its preference count) and reset it to zero.
            wrongPair = true
            if cands.count >= 2, fpShare(0) < 50 { leader = nil; inDoubt = true; tcpPending = true }
        } else if !declared, pairs.count == 2, cands.count >= 2 {
            wrongPair = Set(pairs.map(\.id)) != Set(cands.prefix(2).map(\.id))
            if wrongPair, pairs[0].id != cands[0].id {
                leader = nil; inDoubt = true
            } else if pct(pairs[0].votes, tcpTotal) - 50 < 1 || (wrongPair && wrongPairTooClose(fpLead: fpShare(0) - fpShare(1), leader: cands[0].party, second: cands[1].party, tcpLeaderPct: pct(pairs[0].votes, tcpTotal))) {
                leader = nil; tooClose = true
            }
        } else if !declared, pairs.isEmpty, cands.count >= 2, fpShare(0) < 50 {
            leader = nil; tooClose = true
        }
        if let elected { leader = elected }
        let candidates = cands.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes, pct: pct($0.votes, formal),
                      swing: $0.swing, elected: declared && $0.id == leader)
        }
        let tcp = pairs.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes, pct: pct($0.votes, tcpTotal),
                      swing: $0.swing, elected: nil)
        }
        let winner = cands.first { $0.id == leader }.map { Winner(name: $0.name, party: $0.party, partyName: $0.partyName) }
        let total = formal + informal
        let e = enrolled ?? 0
        return Seat(
            name: name, region: state, mapName: name, key: name,
            candidates: candidates, tcp: tcp, winner: winner, members: nil, formal: formal,
            margin: tcp.count == 2 && tcpTotal > 0 && !inDoubt && !wrongPair ? ((tcp[0].pct - 50) * 100).rounded() / 100 : nil,
            counted: e > 0 && total > 0 ? (1000 * Double(total) / Double(e)).rounded() / 10 : nil,
            declared: declared, inDoubt: inDoubt ? true : nil, tooClose: tooClose ? true : nil,
            tcpPending: tcpPending ? true : nil,
            enrolled: e > 0 && total > 0 ? e : nil, totalVotes: e > 0 && total > 0 ? total : nil, counter: "AEC")
    }

    /// ("Steve", "GEORGANAS") -> "Steve Georganas", "McBAIN" -> "McBain", "O'BRIEN" -> "O'Brien" (as build_data.title_name).
    static func aecName(given: String, surname: String) -> String {
        let sur = surname.split(separator: " ").map { word in
            word.split(separator: "-", omittingEmptySubsequences: false).map { w -> String in
                var s = w.lowercased().capitalized
                if w.uppercased().hasPrefix("MC"), w.count > 2 { s = "Mc" + w.dropFirst(2).lowercased().capitalized }
                if let q = s.firstIndex(of: "'"), s.index(after: q) < s.endIndex {
                    let n = s.index(after: q)
                    s = String(s[..<n]) + s[n...].prefix(1).uppercased() + s[s.index(after: n)...]
                }
                return s
            }.joined(separator: "-")
        }.joined(separator: " ")
        return "\(given) \(sur)".trimmingCharacters(in: .whitespaces)
    }

    /// An AEC CSV download: its title line, then rows keyed by the header line. Handles quoted fields.
    static func csv(_ text: String) -> (String, [[String: String]]) {
        var lines: [[String]] = []
        var field = "", row: [String] = [], quoted = false
        var it = text.unicodeScalars.makeIterator()
        var pending: Unicode.Scalar? = nil
        func endRow() { row.append(field); field = ""; lines.append(row); row = [] }
        while let c = pending ?? it.next() {
            pending = nil
            if quoted {
                if c == "\"" {
                    if let n = it.next() { if n == "\"" { field.unicodeScalars.append(n) } else { quoted = false; pending = n } }
                    else { quoted = false }
                } else { field.unicodeScalars.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" { endRow() }
            else if c != "\r" && c != "\u{FEFF}" { field.unicodeScalars.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { endRow() }
        guard lines.count >= 2 else { return (lines.first?.joined(separator: ",") ?? "", []) }
        // The title line can contain commas; it's only read for its text.
        let title = text.split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
        let header = lines[1]
        let rows = lines.dropFirst(2).filter { $0.count == header.count }.map { Dictionary(zip(header, $0), uniquingKeysWith: { a, _ in a }) }
        return (title.trimmingCharacters(in: .whitespacesAndNewlines), rows)
    }

    // MARK: Electoral Commission of Queensland (mirrors tools/fetch_qld2028.py and build_data.py build_qld2028)

    private static func json(_ s: String?) -> [String: Any] {
        guard let d = s?.data(using: .utf8), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
        return o
    }

    private static func fetchECQ(_ base: URL, year: Int, previous: [String: Double]) async throws -> [(Seat, String?)] {
        let list: String
        do { list = try await get(base.appending(path: "elections.json")) } catch { throw friendly(error) }
        let events = json(list)["elections"] as? [[String: Any]] ?? []
        guard let event = events.first(where: { $0["electionType"] as? String == "State General" && $0["electionDate3"] as? Int == year }),
              let stub = event["stub"] as? String else { throw LiveResultsError.notStarted }
        if let opens = (event["resultsOpenDatetime"] as? String).flatMap({ ISO8601DateFormatter.withFractions.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }),
           opens > .now { throw LiveResultsError.notStarted }
        func file(_ name: String) -> URL { base.appending(path: "\(stub)-\(name).json") }
        let lists = try await fetchAll([file("electorates"), file("status"), file("declared_candidates")])
        let electorates = (json(lists[file("electorates")])["electorates"] as? [[String: Any]] ?? [])
            .filter { $0["contestType"] as? String == "State" }
        guard !electorates.isEmpty else { throw LiveResultsError.noDistricts }
        var progress: [String: [Double]] = [:]
        for s in json(lists[file("status")])["countStatuses"] as? [[String: Any]] ?? [] {
            guard let el = s["electorateStub"] as? String else { continue }
            progress[el] = (1...4).map { (s["countround\($0)Percentage"] as? Double) ?? 0 }
        }
        var declared: [String: Int] = [:]
        for d in json(lists[file("declared_candidates")])["declaredCandidates"] as? [[String: Any]] ?? []
        where d["contest"] as? String == "state" {
            if let el = d["electorateStub"] as? String, let o = d["declaredCandidateBallotOrder"] as? Int { declared[el] = o }
        }
        // Per electorate, only the latest of each kind of count (see fetch_qld2028.py).
        var urls: [URL] = []
        for e in electorates {
            guard let el = e["stub"] as? String else { continue }
            let p = progress[el] ?? [1, 1, 0, 0]
            urls.append(file("\(p[2] > 0 && (p[2] >= p[0] - 1 || p[3] > 0) ? "primary" : "preliminary")-count-district-\(el)"))
            if p[3] > 0 { urls.append(file("preference-count-district-\(el)")) }
            else if p[1] > 0 { urls.append(file("indicative-count-district-\(el)")) }
        }
        let pages = try await fetchAll(urls)
        return electorates.compactMap { e in
            guard let el = e["stub"] as? String, let name = e["electorateName"] as? String else { return nil }
            func count(_ c: String) -> [String: Any] { json(pages[file("\(c)-count-district-\(el)")]) }
            let primary = count("primary"), prelim = count("preliminary")
            let tcp = count("preference").isEmpty ? count("indicative") : count("preference")
            func total(_ d: [String: Any]) -> Int { d["totalVotes"] as? Int ?? 0 }
            let hasCands = { (d: [String: Any]) in !((d["candidates"] as? [Any]) ?? []).isEmpty }
            let fp: [String: Any]
            if hasCands(primary), !hasCands(prelim) || tcp["preferenceDistributionDetails"] != nil
                || Double(total(primary)) >= 0.99 * Double(total(prelim)) { fp = primary }
            else if hasCands(prelim) { fp = prelim }
            else { return nil }
            return parseECQElectorate(name: name, enrolled: e["enrolment"] as? Int, firstPreferences: fp, tcp: tcp,
                                      declaredOrder: declared[el], previousShares: previous)
        }
    }

    // MARK: WA Electoral Commission (mirrors tools/fetch_wa2029.py and build_data.py build_wa2029)

    private static func fetchWAEC(_ base: URL, year: Int, previous: [String: Double]) async throws -> [(Seat, String?)] {
        let list: String
        do { list = try await get(base.appending(path: "sgElections")) } catch { throw friendly(error) }
        let events = (try? JSONSerialization.jsonObject(with: Data(list.utf8)) as? [[String: Any]]) ?? []
        guard let event = events.first(where: {
            "\($0["Year"] ?? "")" == "\(year)" && ($0["Name"] as? String ?? "").contains("State General Election")
        }), let name = event["ElectionName"] as? String else { throw LiveResultsError.notStarted }
        let election = base.appending(path: "sgElections/\(name)")
        let lists = try await fetchAll(["LACandidateParty", "LAVoteSummary", "LAElectedMembers"].map { election.appending(path: $0) })
        let summary = json(lists[election.appending(path: "LAVoteSummary")])["LAVoteSummary"] as? [[String: Any]] ?? []
        guard summary.contains(where: { ($0["FORMAL_LAST_PUBLISHED_NUMBER_ENTERED"] as? Int ?? 0) > 0 }) else {
            throw LiveResultsError.notStarted
        }
        var names: [String: [String: [(String, String)]]] = [:]   // code -> surname -> [(full name, party)]
        for c in json(lists[election.appending(path: "LACandidateParty")])["LACandidateParty"] as? [[String: Any]] ?? [] {
            guard let code = c["ELECTORATE_CODE"] as? String, let full = c["BALLOT_PAPER_NAME"] as? String else { continue }
            let sur = full.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces).uppercased() } ?? full
            names[code, default: [:]][sur, default: []].append((full, c["PARTY_AFFILIATION"] as? String ?? ""))
        }
        var elected: [String: String] = [:]
        for m in json(lists[election.appending(path: "LAElectedMembers")])["LAElectedMembers"] as? [[String: Any]] ?? []
        where m["OFFICE_NAME"] as? String == "Legislative Assembly" && (m["APPOINTMENT_STATUS"] as? String)?.lowercased() == "elected" {
            if let code = m["ELECTORATE_CODE"] as? String { elected[code] = m["BALLOT_PAPER_NAME"] as? String }
        }
        let codes = summary.compactMap { $0["ELECTORATE_CODE"] as? String }
        guard !codes.isEmpty else { throw LiveResultsError.noDistricts }
        let pages = try await fetchAll(codes.map { election.appending(path: "\($0)/results") })
        return summary.compactMap { row in
            guard let code = row["ELECTORATE_CODE"] as? String, let district = row["ELECTORATE_NAME"] as? String else { return nil }
            let results = json(pages[election.appending(path: "\(code)/results")])
            return parseWAECDistrict(name: district, results: results, fullNames: names[code] ?? [:], summary: row,
                                     elected: elected[code], previousShares: previous)
        }
    }

    // MARK: Electoral Commission of SA (mirrors tools/fetch_sa2030.py and build_data.py build_sa2030)

    private static func fetchECSA(_ base: URL, year: Int, previous: [String: Double]) async throws -> [(Seat, String?)] {
        let list: String
        do { list = try await get(base.appending(path: "ElectionDates")) } catch { throw friendly(error) }
        let events = json(list)["elections"] as? [[String: Any]] ?? []
        guard let event = events.first(where: {
            ($0["electionDate"] as? String ?? "").hasPrefix("\(year)") && ($0["electionType"] as? String ?? "").contains("General")
        }), let date = event["electionDate"] as? String else { throw LiveResultsError.notStarted }
        // The whole count, about 230 KB compressed (URLSession unzips it).
        let pages = try await fetchAll([base.appending(path: "HAChange/\(date)/0"), base.appending(path: "HAStatic/\(date)")])
        let change = json(pages[base.appending(path: "HAChange/\(date)/0")])
        let stat = json(pages[base.appending(path: "HAStatic/\(date)")])
        guard let counts = change["districts"] as? [[String: Any]], let districts = stat["districts"] as? [[String: Any]] else {
            throw LiveResultsError.unavailable
        }
        let byName = Dictionary(counts.compactMap { d in (d["districtId"] as? String).map { ($0, d) } }, uniquingKeysWith: { a, _ in a })
        let updated = ecsaUpdated(change["lastUpdated"] as? String)
        let seats = districts.compactMap { d -> (Seat, String?)? in
            guard let name = d["districtName"] as? String, let count = byName[name] else { return nil }
            return (parseECSADistrict(static: d, change: count, previousShares: previous), updated)
        }
        guard seats.contains(where: { $0.0.formal > 0 }) else { throw LiveResultsError.notStarted }
        return seats
    }

    /// ECSA's lastUpdated ("2026-03-21T21:42:28.387", Adelaide time) as "Saturday, 21 March 2026 22:12:28" (Sydney).
    static func ecsaUpdated(_ stamp: String?) -> String? {
        guard let stamp else { return nil }
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "Australia/Adelaide")
        parse.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        guard let d = parse.date(from: String(stamp.prefix(19))) else { return nil }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_AU"); f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        return f.string(from: d)
    }

    private static let ecsaParties: [String: (Party, String)] = [
        "ALP": (.ALP, "Labor"), "LIB": (.LIB, "Liberal"), "GRN": (.GRN, "Greens"), "ONP": (.ONP, "One Nation"),
        "NAT": (.NAT, "Nationals"), "IND": (.IND, "Independent"), "": (.IND, "Independent"),
        "AFP": (.OTH, "Australian Family"), "AJP": (.OTH, "Animal Justice"), "FFP": (.OTH, "Family First"),
        "FGA": (.OTH, "Fair Go for Australians"), "LCP": (.OTH, "Legalise Cannabis"), "RCH": (.OTH, "Real Change SA"),
        "SAB": (.OTH, "SA-Best"), "UVA": (.OTH, "United Voice Australia"),
    ]

    static func ecsaParty(id: String, name: String) -> (Party, String) {
        if let p = ecsaParties[id] { return p }
        if name.isEmpty || name.lowercased() == "independent" { return (.IND, "Independent") }
        let clean = name.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^The\s+|\s+(?:South Australia|SA)\b|\s+Party$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return (PartyMatcher.party(clean), clean)
    }

    /// "CASEY, Dan" and "Dan CASEY" -> the same key.
    static func ecsaKey(_ name: String) -> String {
        let parts = name.split(separator: ",", maxSplits: 1)
        let full = parts.count == 2 ? "\(parts[1]) \(parts[0])" : name
        return full.lowercased().filter { $0.isLetter || $0 == " " }.split(separator: " ").sorted().joined()
    }

    /// One district: candidates and enrolment (HAStatic), and the count (HAChange): first preferences are polling
    /// place, declaration and absent votes; the indicative two-candidate count adds up the same way. Once
    /// preferences are distributed, finalDistribution has the official first preferences, the final pair and who's
    /// elected. Mirrors build_data.py parse_ecsa_district.
    static func parseECSADistrict(static info: [String: Any], change: [String: Any], previousShares: [String: Double]) -> Seat {
        struct Row { let id: Int; let key: String; let name: String; let party: Party; let partyName: String; var votes: Int }
        func int(_ v: Any?) -> Int { (v as? Int) ?? (v as? Double).map { Int($0) } ?? 0 }
        let name = info["districtName"] as? String ?? ""
        var fp: [Int: Int] = [:], tcp: [Int: Int] = [:]
        var inTCP = Set<Int>()
        var informal = int(change["informalDeclarationVotes"])
        for p in change["pollingPlaces"] as? [[String: Any]] ?? [] {
            informal += int(p["informalVotes"])
            for c in p["pollingCandidates"] as? [[String: Any]] ?? [] {
                let id = int(c["candidateId"])
                fp[id, default: 0] += int(c["formalVotes"])
                if let t = c["twoCandidatePref"], !(t is NSNull) { inTCP.insert(id); tcp[id, default: 0] += int(t) }
            }
        }
        for c in change["candidates"] as? [[String: Any]] ?? [] {
            let id = int(c["candidateId"])
            fp[id, default: 0] += int(c["declarationVotes"])
            if let t = c["twoCandidatePrefDeclarationVotes"], !(t is NSNull) { inTCP.insert(id); tcp[id, default: 0] += int(t) }
        }
        for r in change["absentOrdinary"] as? [[String: Any]] ?? [] {
            informal += int(r["informalVotes"])
            for c in r["candidateVotes"] as? [[String: Any]] ?? [] {
                let id = int(c["candidateId"])
                fp[id, default: 0] += int(c["votes"])
                if let t = c["twoCandidatePrefVotes"], !(t is NSNull), inTCP.contains(id) { tcp[id, default: 0] += int(t) }
            }
        }
        var rows = (info["candidates"] as? [[String: Any]] ?? []).map { c -> Row in
            let (p, pn) = ecsaParty(id: c["partyId"] as? String ?? "", name: c["partyName"] as? String ?? "")
            let ballot = c["candidateName"] as? String ?? ""
            return Row(id: int(c["candidateId"]), key: ecsaKey(ballot), name: vecName(ballot), party: p, partyName: pn,
                       votes: fp[int(c["candidateId"])] ?? 0)
        }
        // Once preferences are distributed: the last round's two candidates still in, and who's elected.
        let rounds = change["finalDistribution"] as? [[String: Any]] ?? []
        let standing = (rounds.last?["candidateResults"] as? [[String: Any]] ?? [])
            .filter { ($0["isExcluded"] as? Bool) != true && int($0["progressiveTotal"]) > 0 }
        func row(_ r: [String: Any]) -> Int? { rows.firstIndex { $0.key == ecsaKey(r["candidateName"] as? String ?? "") } }
        let elected = standing.first { ($0["isElected"] as? Bool) == true }.flatMap(row).map { rows[$0].id }
        var pairs: [(Int, Int)]   // (candidate id, votes)
        if elected != nil {
            for r in rounds.first?["candidateResults"] as? [[String: Any]] ?? [] {
                if let i = row(r), let v = r["progressiveTotal"], !(v is NSNull) { rows[i].votes = int(v) }
            }
            pairs = standing.compactMap { r in row(r).map { (rows[$0].id, int(r["progressiveTotal"])) } }
        } else {
            pairs = rows.filter { inTCP.contains($0.id) }.map { ($0.id, tcp[$0.id] ?? 0) }
        }
        rows.sort { $0.votes > $1.votes }
        pairs.sort { $0.1 > $1.1 }
        let formal = rows.reduce(0) { $0 + $1.votes }
        let tcpTotal = pairs.reduce(0) { $0 + $1.1 }
        let declared = elected != nil
        var leader: Int? = elected ?? (tcpTotal > 0 ? pairs.first?.0 : rows.first?.id)
        var inDoubt = false, tooClose = false, wrongPair = false, pending = false
        let share = { (i: Int) in pct(rows[i].votes, formal) }
        if !declared, pairs.count == 2, tcpTotal > 0, rows.count >= 2 {
            wrongPair = Set(pairs.map(\.0)) != Set(rows.prefix(2).map(\.id))
            if wrongPair, pairs[0].0 != rows[0].id { leader = nil; inDoubt = true }
            else if pct(pairs[0].1, tcpTotal) - 50 < 1 || (wrongPair && wrongPairTooClose(fpLead: share(0) - share(1), leader: rows[0].party, second: rows[1].party, tcpLeaderPct: pct(pairs[0].1, tcpTotal))) { leader = nil; tooClose = true }
        } else if !declared, pairs.count == 2, tcpTotal == 0 {
            leader = nil; inDoubt = true; pending = true
        } else if !declared, tcpTotal == 0, rows.count >= 2, share(0) < 50 {
            leader = nil; tooClose = true
        }
        let candidates = rows.map { c -> Candidate in
            let s = pct(c.votes, formal)
            let swing = [Party.IND, .OTH].contains(c.party) ? nil
                : previousShares["\(name)|\(c.party.rawValue)"].map { ((s - $0) * 10).rounded(.toNearestOrEven) / 10 }
            return Candidate(name: c.name, party: c.party, partyName: c.partyName, votes: c.votes, pct: s, swing: swing,
                             elected: declared && c.id == leader)
        }
        let tcpSeats = pairs.compactMap { p in rows.first { $0.id == p.0 }.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: p.1, pct: pct(p.1, tcpTotal),
                      swing: nil, elected: nil)
        } }
        let winner = rows.first { $0.id == leader }.map { Winner(name: $0.name, party: $0.party, partyName: $0.partyName) }
        let enrolled = int(info["districtEnrolled"]), total = formal + informal
        let known = enrolled > 0 && total > 0
        return Seat(
            name: name, region: "SA", mapName: name, key: name,
            candidates: candidates, tcp: tcpSeats, winner: winner, members: nil, formal: formal,
            margin: tcpSeats.count == 2 && tcpTotal > 0 && !inDoubt && !wrongPair ? ((tcpSeats[0].pct - 50) * 100).rounded() / 100 : nil,
            counted: known ? (1000 * Double(total) / Double(enrolled)).rounded() / 10 : nil,
            declared: declared, inDoubt: inDoubt ? true : nil, tooClose: tooClose ? true : nil, tcpPending: pending ? true : nil,
            enrolled: known ? enrolled : nil, totalVotes: known ? total : nil, counter: "ECSA")
    }

    private static let waecParties: [String: (Party, String)] = [
        "ALP": (.ALP, "Labor"), "LIB": (.LIB, "Liberal"), "NATS": (.NAT, "Nationals"), "GRN": (.GRN, "Greens"),
        "PHON": (.ONP, "One Nation"), "SFF": (.SFF, "Shooters, Fishers and Farmers"), "IND": (.IND, "Independent"),
        "": (.IND, "Independent"), "AC": (.OTH, "Christians"), "AJP": (.OTH, "Animal Justice"),
        "LCWA": (.OTH, "Legalise Cannabis"), "Libertarian": (.OTH, "Libertarian"), "SPPk": (.OTH, "Stop Pedophiles"),
        "SAP": (.OTH, "Sustainable Australia"),
    ]

    /// Party abbreviation and registered name -> party and display name (mirrors build_data.waec_party).
    static func waecParty(abbr: String, full: String) -> (Party, String) {
        if let p = waecParties[abbr] { return p }
        if full.isEmpty || full == "(No Party Designation)" || full == "Independent" { return (.IND, "Independent") }
        let name = full.replacingOccurrences(of: #"^The\s+|\s*\((?:WA)\)|\s+(?:WA|Western Australia)\b|\s+Inc\.?$|\s+Party$"#,
                                             with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        return (PartyMatcher.party(name), name)
    }

    /// One district (mirrors build_data.parse_waec_district).
    static func parseWAECDistrict(name: String, results: [String: Any], fullNames: [String: [(String, String)]],
                                  summary: [String: Any], elected: String?, previousShares: [String: Double]) -> (Seat, String?)? {
        struct Row { let order: Int; let surname: String; let label: String; let name: String; let party: Party; let partyName: String; let votes: Int }
        var names = fullNames
        let cands = (results["resultsCandidates"] as? [[String: Any]] ?? []).map { c -> Row in
            let sur = c["BALLOT_PAPER_NAME"] as? String ?? "", abbr = c["PARTY_AFFILIATION"] as? String ?? ""
            let key = sur.uppercased()
            var pick = (sur, "")
            if let options = names[key], !options.isEmpty {
                pick = options[0]
                if options.count > 1 { names[key]?.removeFirst() }
            }
            let (p, pn) = waecParty(abbr: abbr, full: pick.1)
            return Row(order: c["Ballot_Paper_Order"] as? Int ?? -1, surname: key,
                       label: "\(sur) - \(abbr)".trimmingCharacters(in: .whitespaces).uppercased(),
                       name: vecName(pick.0), party: p, partyName: pn, votes: c["Votes_Counted"] as? Int ?? 0)
        }.sorted { $0.votes > $1.votes }
        guard !cands.isEmpty else { return nil }
        let pairs: [(Row, Int)] = (results["results2CP"] as? [[String: Any]] ?? []).compactMap { t in
            let label = (t["Ballot_Paper_Name"] as? String ?? "").trimmingCharacters(in: .whitespaces).uppercased()
            let sur = label.components(separatedBy: " - ").first ?? label
            guard let c = cands.first(where: { $0.label == label }) ?? cands.first(where: { $0.surname == sur }) else { return nil }
            return (c, t["Votes_Counted"] as? Int ?? 0)
        }.sorted { $0.1 > $1.1 }
        let formal = cands.reduce(0) { $0 + $1.votes }
        let tcpTotal = pairs.reduce(0) { $0 + $1.1 }
        let declared = (summary["ELECTION_STATUS"] as? String)?.lowercased() == "results declared" || elected != nil
        var leader: Int? = tcpTotal > 0 ? pairs.first?.0.order : cands.first?.order
        var inDoubt = false, tooClose = false, wrongPair = false, pending = false
        let share = { (i: Int) in pct(cands[i].votes, formal) }
        if !declared, pairs.count == 2, tcpTotal > 0, cands.count >= 2 {
            wrongPair = Set(pairs.map(\.0.order)) != Set(cands.prefix(2).map(\.order))
            if wrongPair, pairs[0].0.order != cands[0].order { leader = nil; inDoubt = true }
            else if pct(pairs[0].1, tcpTotal) - 50 < 1 || (wrongPair && wrongPairTooClose(fpLead: share(0) - share(1), leader: cands[0].party, second: cands[1].party, tcpLeaderPct: pct(pairs[0].1, tcpTotal))) { leader = nil; tooClose = true }
        } else if !declared, pairs.count == 2, tcpTotal == 0 {
            leader = nil; inDoubt = true; pending = true
        } else if !declared, tcpTotal == 0, cands.count >= 2, share(0) < 50 {
            leader = nil; tooClose = true
        }
        if declared, let elected {
            let sur = elected.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces).uppercased() } ?? ""
            leader = cands.first { $0.surname == sur }?.order ?? leader
        }
        let candidates = cands.map { c -> Candidate in
            let s = pct(c.votes, formal)
            let swing = [Party.IND, .OTH].contains(c.party) ? nil
                : previousShares["\(name)|\(c.party.rawValue)"].map { ((s - $0) * 10).rounded(.toNearestOrEven) / 10 }
            return Candidate(name: c.name, party: c.party, partyName: c.partyName, votes: c.votes, pct: s, swing: swing,
                             elected: declared && c.order == leader)
        }
        let tcpSeats = pairs.map {
            Candidate(name: $0.0.name, party: $0.0.party, partyName: $0.0.partyName, votes: $0.1, pct: pct($0.1, tcpTotal),
                      swing: nil, elected: nil)
        }
        let winner = cands.first { $0.order == leader }.map { Winner(name: $0.name, party: $0.party, partyName: $0.partyName) }
        let enrolled = summary["NUMBER_ELECTORS"] as? Int ?? 0
        let total = (summary["FORMAL_LAST_PUBLISHED_NUMBER_ENTERED"] as? Int ?? 0) + (summary["INFORMAL_LAST_PUBLISHED_NUMBER_ENTERED"] as? Int ?? 0)
        let seat = Seat(
            name: name, region: "WA", mapName: name, key: name,
            candidates: candidates, tcp: tcpSeats, winner: winner, members: nil, formal: formal,
            margin: tcpSeats.count == 2 && tcpTotal > 0 && !inDoubt && !wrongPair ? ((tcpSeats[0].pct - 50) * 100).rounded() / 100 : nil,
            counted: enrolled > 0 && total > 0 ? (1000 * Double(total) / Double(enrolled)).rounded() / 10 : nil,
            declared: declared, inDoubt: inDoubt ? true : nil, tooClose: tooClose ? true : nil, tcpPending: pending ? true : nil,
            enrolled: enrolled > 0 && total > 0 ? enrolled : nil, totalVotes: enrolled > 0 && total > 0 ? total : nil,
            counter: "WAEC")
        // The WAEC's version date is Perth time ("2025-03-08T21:42:28.387").
        let stamps = (results["version"] as? [[String: Any]] ?? []).compactMap { $0["LatestVersionDate"] as? String }
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.timeZone = TimeZone(identifier: "Australia/Perth")
        parse.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        let updated = stamps.compactMap { parse.date(from: String($0.prefix(19))) }.max().map { d -> String in
            let f = DateFormatter(); f.locale = Locale(identifier: "en_AU"); f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
            f.timeZone = TimeZone(identifier: "Australia/Sydney")
            return f.string(from: d)
        }
        return (seat, updated)
    }

    private static let ecqNames: [Party: String] = [.ALP: "Labor", .LNP: "Liberal National", .GRN: "Greens", .ONP: "One Nation",
                                                    .KAP: "Katter's Australian", .IND: "Independent"]

    /// ECQ party code / registered name -> party and display name (mirrors build_data.ecq_party).
    static func ecqParty(code: String, name: String) -> (Party, String) {
        let party: Party = !code.isEmpty ? PartyMatcher.party(code)
            : (name.isEmpty || name.lowercased() == "independent" ? .IND : PartyMatcher.party(name))
        if let n = ecqNames[party] { return (party, n) }
        let tidy = (code.isEmpty ? name : code)
            .replacingOccurrences(of: #"\s*\((?:Queensland|Qld|QLD)\)|\s+Queensland$|\s+Party$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        return (party, tidy.isEmpty ? "Independent" : tidy)
    }

    /// One electorate (mirrors build_data.parse_ecq_electorate).
    static func parseECQElectorate(name: String, enrolled: Int?, firstPreferences fp: [String: Any], tcp: [String: Any],
                                   declaredOrder: Int?, previousShares: [String: Double]) -> (Seat, String?)? {
        struct Row { let order: Int; let name: String; let party: Party; let partyName: String; let votes: Int }
        func rows(_ d: [String: Any]) -> [Row] {
            (d["candidates"] as? [[String: Any]] ?? []).map { c in
                let (p, pn) = ecqParty(code: c["partyCode"] as? String ?? "", name: c["party"] as? String ?? "")
                return Row(order: c["ballotOrderNumber"] as? Int ?? -1, name: vecName(c["ballotName"] as? String ?? ""),
                           party: p, partyName: pn, votes: c["count"] as? Int ?? 0)
            }.sorted { $0.votes > $1.votes }
        }
        let cands = rows(fp), pairs = rows(tcp)
        guard !cands.isEmpty else { return nil }
        let formal = cands.reduce(0) { $0 + $1.votes }
        let tcpTotal = pairs.reduce(0) { $0 + $1.votes }
        let declared = declaredOrder != nil
        var leader: Int? = tcpTotal > 0 ? pairs.first?.order : cands.first?.order
        var inDoubt = false, tooClose = false, wrongPair = false
        let share = { (i: Int) in pct(cands[i].votes, formal) }
        if !declared, pairs.count == 2, tcpTotal > 0, cands.count >= 2 {
            wrongPair = Set(pairs.map(\.order)) != Set(cands.prefix(2).map(\.order))
            if wrongPair, pairs[0].order != cands[0].order { leader = nil; inDoubt = true }
            else if pct(pairs[0].votes, tcpTotal) - 50 < 1 || (wrongPair && wrongPairTooClose(fpLead: share(0) - share(1), leader: cands[0].party, second: cands[1].party, tcpLeaderPct: pct(pairs[0].votes, tcpTotal))) { leader = nil; tooClose = true }
        } else if !declared, tcpTotal == 0, cands.count >= 2, share(0) < 50 {
            leader = nil; tooClose = true
        }
        if let declaredOrder { leader = declaredOrder }
        let candidates = cands.map { c -> Candidate in
            let s = pct(c.votes, formal)
            let swing = [Party.IND, .OTH].contains(c.party) ? nil
                : previousShares["\(name)|\(c.party.rawValue)"].map { ((s - $0) * 10).rounded(.toNearestOrEven) / 10 }
            return Candidate(name: c.name, party: c.party, partyName: c.partyName, votes: c.votes, pct: s, swing: swing,
                             elected: declared && c.order == leader)
        }
        let tcpSeats = pairs.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes, pct: pct($0.votes, tcpTotal),
                      swing: nil, elected: nil)
        }
        let winner = cands.first { $0.order == leader }.map { Winner(name: $0.name, party: $0.party, partyName: $0.partyName) }
        let total = fp["totalVotes"] as? Int ?? 0
        let e = enrolled ?? 0
        let seat = Seat(
            name: name, region: "QLD", mapName: name, key: name,
            candidates: candidates, tcp: tcpSeats, winner: winner, members: nil, formal: formal,
            margin: tcpSeats.count == 2 && tcpTotal > 0 && !inDoubt && !wrongPair ? ((tcpSeats[0].pct - 50) * 100).rounded() / 100 : nil,
            counted: e > 0 && total > 0 ? (1000 * Double(total) / Double(e)).rounded() / 10 : nil,
            declared: declared, inDoubt: inDoubt ? true : nil, tooClose: tooClose ? true : nil, tcpPending: nil,
            enrolled: e > 0 && total > 0 ? e : nil, totalVotes: e > 0 && total > 0 ? total : nil)
        let stamps = [fp["lastUpdated"], tcp["lastUpdated"]].compactMap { $0 as? String }
            .compactMap { ISO8601DateFormatter.withFractions.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        let updated = stamps.max().map { d -> String in
            let f = DateFormatter(); f.locale = Locale(identifier: "en_AU"); f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
            f.timeZone = TimeZone(identifier: "Australia/Sydney")
            return f.string(from: d)
        }
        return (seat, updated)
    }

    // MARK: Elections ACT (mirrors tools/fetch_act2028.py and build_data.py build_act2028)

    /// Members each ACT electorate elects (Hare-Clark).
    static let actMembers = 5

    private static func fetchACT(_ base: URL, year: Int, previous: [String: Double]) async throws -> [(Seat, String?)] {
        let page: String
        do { page = try await get(base.appending(path: "Results/Electorate")) } catch { throw friendly(error) }
        guard page.range(of: #"\#(year)\s+Results for Electorate"#, options: .regularExpression) != nil else {
            throw LiveResultsError.notStarted
        }
        return parseACTPage(page, previousShares: previous)
    }

    /// Every electorate on the results page, with when it was counted.
    static func parseACTPage(_ page: String, previousShares: [String: Double]) -> [(Seat, String?)] {
        let updated = actUpdated(page)
        guard let select = matches(#"<select id="Electorates">(.*?)</select>"#, in: page,
                                   options: .dotMatchesLineSeparators).first else { return [] }
        let names = matches(#"<option[^>]*>(.*?)</option>"#, in: select[1], options: .dotMatchesLineSeparators).map { text($0[1]) }
        let tables = matches(#"<table id="ElectorateResults\d+".*?</table>"#, in: page, options: .dotMatchesLineSeparators)
            .map { $0[0] }
        return zip(names, tables).map { (parseACTElectorate(name: $0, table: $1, previousShares: previousShares), updated) }
    }

    /// "Counted as at 12:12pm 21/10/2024" -> "Monday, 21 October 2024 12:12:00" (Canberra time, like the others).
    static func actUpdated(_ page: String) -> String? {
        guard let m = matches(#"Counted as at\s*(\d{1,2}:\d{2})\s*([ap]m)\s*(\d{1,2}/\d{1,2}/\d{4})"#, in: page,
                              options: .caseInsensitive).first else { return nil }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        f.dateFormat = "h:mm a d/M/yyyy"
        guard let d = f.date(from: "\(m[1]) \(m[2].uppercased()) \(m[3])") else { return nil }
        f.locale = Locale(identifier: "en_AU")
        f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
        return f.string(from: d)
    }

    static func actParty(_ group: String) -> (Party, String) {
        let table: [(String, Party, String)] = [
            ("labor", .ALP, "Labor"), ("liberal", .LIB, "Liberal"), ("greens", .GRN, "Greens"),
            ("^ungrouped$|^independent$", .IND, "Independent"), ("labour dlp|democratic labour", .OTH, "Democratic Labour"),
        ]
        let g = group.trimmingCharacters(in: .whitespaces)
        for (pattern, party, name) in table where g.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return (party, name)
        }
        if g == "Belco Party" { return (.OTH, g) }
        let name = g.replacingOccurrences(of: #"^The\s+|\s+Party$"#, with: "", options: .regularExpression)
        return (.OTH, name.isEmpty ? "Independent" : name)
    }

    /// One electorate's table: party groups (candidate rows and a group total), then formal / informal / total
    /// votes, quota and enrolment. Until preferences are distributed (only the data site reads those, from
    /// spreadsheets) each party's seats are projected: one per full quota, the rest to the largest remainders,
    /// filled by its highest-polling candidates. Mirrors build_data.py parse_act_electorate.
    static func parseACTElectorate(name: String, table: String, previousShares: [String: Double]) -> Seat {
        struct Row { let name: String; let party: Party; let partyName: String; let votes: Int }
        var rows: [Row] = []
        var stats: [String: Double] = [:]
        var group: (Party, String)?
        for r in matches(#"<tr class="([^"]*)"[^>]*>(.*?)</tr>"#, in: table, options: .dotMatchesLineSeparators) {
            let cells = matches(#"<td[^>]*>(.*?)</td>"#, in: r[2], options: .dotMatchesLineSeparators).map { text($0[1]) }
            switch r[1] {
            case "group-heading" where !cells.isEmpty: group = actParty(cells[0])
            case "data-row" where cells.count >= 2:
                if let group, let v = number(cells[1]) {
                    rows.append(Row(name: vecName(cells[0]), party: group.0, partyName: group.1, votes: Int(v)))
                }
            case "total-row" where cells.count >= 2: stats[cells[0].lowercased()] = number(cells[1])
            default: break
            }
        }
        rows.sort { $0.votes > $1.votes }
        let formal = rows.reduce(0) { $0 + $1.votes }
        // The party's swing, shown on its leading candidate.
        var swings: [String: Double] = [:]
        for p in Set(rows.map(\.party)).subtracting([.IND, .OTH]) {
            guard let before = previousShares["\(name)|\(p.rawValue)"], let lead = rows.first(where: { $0.party == p }) else { continue }
            let now = rows.filter { $0.party == p }.reduce(0.0) { $0 + pct($1.votes, formal) }
            swings[lead.name] = ((now - before) * 10).rounded(.toNearestOrEven) / 10
        }
        let candidates = rows.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes, pct: pct($0.votes, formal),
                      swing: swings[$0.name], elected: false)
        }
        // Projection. Ungrouped independents stand alone: their votes don't add up to a group's quota.
        let hc = hareClark(rows.map { HareClarkRow(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes,
                                                    group: "\($0.party.rawValue)|\($0.partyName)|\($0.party == .IND ? $0.name : "")") },
                           seats: actMembers)
        let enrolled = Int(stats["enrolment"] ?? 0), total = Int(stats["total votes"] ?? 0)
        return Seat(
            name: name, region: "ACT", mapName: name, key: name, candidates: candidates, tcp: [], winner: hc.winner,
            members: hc.members.isEmpty ? nil : hc.members, formal: formal, margin: nil,
            counted: enrolled > 0 && total > 0 ? (1000 * Double(total) / Double(enrolled)).rounded() / 10 : nil,
            declared: false, enrolled: enrolled > 0 && total > 0 ? enrolled : nil,
            totalVotes: enrolled > 0 && total > 0 ? total : nil, counter: "Elections ACT", quotaSeats: hc.quotaSeats)
    }

    // MARK: Hare-Clark (mirrors build_data.py hare_clark_members)

    /// A candidate in a multi-member electorate. `group` is the ballot group whose votes pool: a party, independents
    /// standing together, or one ungrouped independent.
    struct HareClarkRow { let name: String; let party: Party; let partyName: String; let votes: Int; let group: String }

    struct HareClarkResult { let members: [Winner]; let winner: Winner?; let declared: Bool; let quotaSeats: Int? }

    /// Who fills an electorate's seats. `elected`: candidate name -> order elected, as far as the distribution of
    /// preferences has got. `current`: each candidate's votes part-way through it (excluded candidates at 0); else
    /// first preferences. Until every seat is filled, each group gets the members it has elected or one seat per full
    /// quota of its votes, whichever is more; the seats left go to the largest remainders among groups that still
    /// have candidates in the count, filled by their highest-polling candidates.
    static func hareClark(_ rows: [HareClarkRow], seats: Int, current: [String: Int]? = nil,
                          elected: [String: Int] = [:]) -> HareClarkResult {
        func now(_ r: HareClarkRow) -> Int { current?[r.name] ?? r.votes }
        func inCount(_ r: HareClarkRow) -> Bool { current == nil || now(r) > 0 }
        let order = Dictionary(uniqueKeysWithValues: rows.enumerated().map { ($1.name, $0) })
        let done = rows.filter { elected[$0.name] != nil }.sorted { elected[$0.name]! < elected[$1.name]! }
        let declared = done.count >= seats
        let formal = rows.reduce(0) { $0 + $1.votes }
        var chosen: [HareClarkRow] = []
        var quotaSeats: Int?
        if declared {
            chosen = Array(done.prefix(seats))
        } else if formal > 0 {
            let quota = Double(formal) / Double(seats + 1)
            var votes: [String: Int] = [:], wins: [String: Int] = [:]
            var still = Set<String>()
            for r in rows {
                votes[r.group, default: 0] += now(r)
                if elected[r.name] != nil { wins[r.group, default: 0] += 1 } else if inCount(r) { still.insert(r.group) }
            }
            var won: [String: Int] = [:]
            for (g, v) in votes { won[g] = max(wins[g] ?? 0, min(Int(Double(v) / quota), seats)) }
            let filled = won.values.reduce(0, +)
            quotaSeats = min(filled, seats)
            let left = votes.filter { still.contains($0.key) }
                .map { (rem: Double($0.value) / quota - Double(won[$0.key] ?? 0), votes: $0.value, g: $0.key) }
                .sorted { ($0.rem, $0.votes, $0.g) > ($1.rem, $1.votes, $1.g) }
            for x in left.prefix(max(0, seats - filled)) { won[x.g, default: 0] += 1 }
            for (g, n) in won where n > 0 {
                let mine = done.filter { $0.group == g }
                let rest = rows.filter { $0.group == g && elected[$0.name] == nil && inCount($0) }
                    .sorted { (now($0), -order[$0.name]!) > (now($1), -order[$1.name]!) }
                chosen += (mine + rest).prefix(n)
            }
            chosen.sort { a, b in
                let ea = elected[a.name] ?? Int.max, eb = elected[b.name] ?? Int.max
                return ea != eb ? ea < eb : (now(a), -order[a.name]!) > (now(b), -order[b.name]!)
            }
        }
        let members = chosen.map { Winner(name: $0.name, party: $0.party, partyName: $0.partyName) }
        var count: [Party: Int] = [:], fp: [Party: Int] = [:]
        for m in chosen { count[m.party, default: 0] += 1 }
        for r in rows { fp[r.party, default: 0] += r.votes }
        let winner = count.keys.max { (count[$0]!, fp[$0] ?? 0) < (count[$1]!, fp[$1] ?? 0) }.map { lead in
            Winner(name: "\(count[lead]!) of \(chosen.count) seats", party: lead,
                   partyName: chosen.first { $0.party == lead }!.partyName)
        }
        return HareClarkResult(members: members, winner: winner, declared: declared, quotaSeats: quotaSeats)
    }

    // MARK: Tasmanian Electoral Commission (mirrors tools/fetch_tas_live.py and build_data.py build_tas_live)

    /// Members each Tasmanian division elects (Hare-Clark).
    static let tasMembers = 7

    struct TECCount { let year: Int; let pollingDay: String?; let seats: [Seat]; let updated: String? }

    /// The first of `years` whose House of Assembly count the TEC has up with votes counted, or nil if none has.
    /// Each election's results live at /house-of-assembly/elections-<year>/results/: an index linking a page per
    /// division, each loading a first preferences fragment and (once counting gets to it) a distribution one.
    static func fetchTEC(_ base: URL, years: [Int], previous: [String: Double]) async throws -> TECCount? {
        for year in years {
            let root = base.appending(path: "house-of-assembly/elections-\(year)")
            let index: String
            do { index = try await get(root.appending(path: "results/index.html")) }
            catch LiveResultsError.unavailable { continue }
            catch LiveResultsError.notStarted { continue }
            catch { throw friendly(error) }
            let divisions = Set(matches(#"href="([a-z]+)/index\.html"#, in: index).map { $0[1] }).sorted()
            func page(_ d: String) -> URL { root.appending(path: "results/\(d)/index.html") }
            let pages = try await fetchAll(divisions.map(page))
            var fragments: [String: (fp: URL?, dist: URL?)] = [:]
            for d in divisions {
                for m in matches(#"w3-include-html="([^"]*/(fp|dist)-[^"/]*\.html)""#, in: pages[page(d)] ?? "") {
                    let url = m[1].hasPrefix("/") ? URL(string: m[1], relativeTo: base)?.absoluteURL
                        : root.appending(path: "results/\(d)/\(m[1])")
                    if m[2] == "fp" { fragments[d, default: (nil, nil)].fp = url } else { fragments[d, default: (nil, nil)].dist = url }
                }
            }
            let got = try await fetchAll(fragments.values.flatMap { [$0.fp, $0.dist].compactMap { $0 } })
            var seats: [Seat] = []
            var texts: [String] = []
            for d in divisions {
                guard let fp = fragments[d]?.fp.flatMap({ got[$0] }) else { continue }
                let dist = fragments[d]?.dist.flatMap { got[$0] } ?? ""
                let seat = parseTECDivision(name: d.capitalized, fp: fp, dist: dist, previousShares: previous)
                if seat.formal > 0 { seats.append(seat); texts += [fp, dist] }
            }
            guard !seats.isEmpty else { continue }   // results pages up, but no votes counted yet
            let home = try? await get(root.appending(path: "index.html"))
            let day = matches(#"Saturday (\d{1,2}) ([A-Z][a-z]{2})[a-z]* (\#(year))"#, in: home ?? "").first
                .map { "\($0[1]) \($0[2]) \($0[3])" }
            return TECCount(year: year, pollingDay: day, seats: seats, updated: tecUpdated(texts))
        }
        return nil
    }

    /// "Results as at: 10:46am Tuesday 29 July 2025" -> "Tuesday, 29 July 2025 10:46:00", the latest of the fragments.
    static func tecUpdated(_ fragments: [String]) -> String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Australia/Hobart")
        f.dateFormat = "h:mm a d MMMM yyyy"
        let dates = fragments.compactMap { frag -> Date? in
            guard let m = matches(#"Results as at:(?:&nbsp;|\s)*(\d{1,2}:\d{2})\s*([ap]m)\s+\w+\s+(\d{1,2} [A-Z][a-z]+ \d{4})"#,
                                  in: frag).first else { return nil }
            return f.date(from: "\(m[1]) \(m[2].uppercased()) \(m[3])")
        }
        guard let d = dates.max() else { return nil }
        f.locale = Locale(identifier: "en_AU")
        f.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
        return f.string(from: d)
    }

    static func tecParty(_ group: String) -> (Party, String) {
        let table: [(String, Party, String)] = [
            ("labor", .ALP, "Labor"), ("liberal", .LIB, "Liberal"), ("greens", .GRN, "Greens"),
            ("nationals", .NAT, "Nationals"), ("shooters", .SFF, "Shooters, Fishers and Farmers"),
            ("lambie", .JLN, "Jacqui Lambie Network"), ("^group [a-z]+$|^ungrouped$|^independents?$", .IND, "Independent"),
        ]
        let g = group.trimmingCharacters(in: .whitespaces)
        for (pattern, party, name) in table where g.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return (party, name)
        }
        let name = g.replacingOccurrences(of: #"^The\s+|\s+Party$"#, with: "", options: .regularExpression)
        return (.OTH, name.isEmpty ? "Independent" : name)
    }

    /// A fragment's groups, each with its candidate rows (ballot name, votes, status), and its summary
    /// ("total formal votes", "electors on roll", ...). Commented-out rows are dropped.
    static func tecGroups(_ fragment: String) -> (groups: [(String, [(String, Int, String)])], stats: [String: Double]) {
        let html = fragment.replacingOccurrences(of: #"(?s)<!--.*?-->"#, with: "", options: .regularExpression)
        var groups: [(String, [(String, Int, String)])] = []
        var stats: [String: Double] = [:]
        for part in matches(#"<h3([^>]*)>(.*?)</h3>(.*?)(?=<h3|$)"#, in: html, options: .dotMatchesLineSeparators) {
            var rows: [(String, Int, String)] = []
            for row in matches(#"<tr[^>]*>(.*?)</tr>"#, in: part[3], options: .dotMatchesLineSeparators).map({ $0[1] })
            where row.contains(#"class="ha-table candidate-name"#) {
                let cells = matches(#"<td[^>]*>(.*?)</td>"#, in: row, options: .dotMatchesLineSeparators).map { text($0[1]) }
                guard cells.count >= 3, let v = number(cells[2]) else { continue }
                if row.contains(#"align="right""#) { stats[cells[1].lowercased()] = v }
                else { rows.append((cells[1], Int(v), cells.count > 3 ? cells[3] : "")) }
            }
            if !part[1].contains("summary") { groups.append((text(part[2]), rows)) }
        }
        return (groups, stats)
    }

    /// One division: first preferences by group, enrolment and ballot papers counted, and (once the distribution of
    /// preferences has started) who's elected, in order, and everyone's votes now. Mirrors build_data.py
    /// parse_tec_division.
    static func parseTECDivision(name: String, fp: String, dist: String, previousShares: [String: Double]) -> Seat {
        let (groups, stats) = tecGroups(fp)
        var rows: [HareClarkRow] = []
        var names: [String: String] = [:]   // ballot name -> display name
        for (head, list) in groups {
            let (party, partyName) = tecParty(head)
            let grouped = party == .IND && head.lowercased() != "ungrouped"
            for (ballot, votes, _) in list {
                let n = vecName(ballot)
                names[ballot] = n
                // Independents standing together share their votes, like a party; ungrouped ones stand alone.
                rows.append(HareClarkRow(name: n, party: party, partyName: partyName, votes: votes,
                                         group: grouped ? "IND|\(head)|\(head)" : "\(party.rawValue)|\(partyName)|\(party == .IND ? n : "")"))
            }
        }
        rows.sort { $0.votes > $1.votes }
        let formal = rows.reduce(0) { $0 + $1.votes }
        var swings: [String: Double] = [:]
        for p in Set(rows.map(\.party)).subtracting([.IND, .OTH]) {
            guard let before = previousShares["\(name)|\(p.rawValue)"], let lead = rows.first(where: { $0.party == p }) else { continue }
            let now = rows.filter { $0.party == p }.reduce(0.0) { $0 + pct($1.votes, formal) }
            swings[lead.name] = ((now - before) * 10).rounded(.toNearestOrEven) / 10
        }
        var current: [String: Int]?
        var elected: [String: Int] = [:]
        if dist.range(of: #"Results after count:(?:&nbsp;|\s)*\d+"#, options: .regularExpression) != nil {
            var now: [String: Int] = [:]
            for (_, list) in tecGroups(dist).groups {
                for (ballot, votes, status) in list {
                    guard let n = names[ballot] else { continue }
                    now[n] = votes
                    if let m = matches(#"^Elected\s+(\d+)"#, in: status).first { elected[n] = Int(m[1]) }
                }
            }
            current = now
        }
        let hc = hareClark(rows, seats: tasMembers, current: current, elected: elected)
        let candidates = rows.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes, pct: pct($0.votes, formal),
                      swing: swings[$0.name], elected: elected[$0.name] != nil)
        }
        let enrolled = Int(stats["electors on roll"] ?? 0), total = Int(stats["total ballot papers counted"] ?? 0)
        let known = enrolled > 0 && total > 0
        return Seat(
            name: name, region: "TAS", mapName: name, key: name, candidates: candidates, tcp: [], winner: hc.winner,
            members: hc.members.isEmpty ? nil : hc.members, formal: formal, margin: nil,
            counted: known ? (1000 * Double(total) / Double(enrolled)).rounded() / 10 : nil,
            declared: hc.declared, enrolled: known ? enrolled : nil, totalVotes: known ? total : nil, counter: "TEC",
            quotaSeats: hc.quotaSeats)
    }

    // MARK: NSW Electoral Commission (mirrors tools/fetch_nsw2027.py and build_data.py parse_nswec_district)

    private static func fetchNSWEC(_ base: URL, event: String, previous: [String: Double]) async throws -> [(Seat, String?)] {
        let la = base.appending(path: "\(event)/LA")
        let index: String
        do { index = try await get(la.appending(path: "results")) } catch { throw friendly(error) }
        let skip: Set<String> = ["state", "info", "results", "status"]
        let slugs = Set(matches(#"href="/\#(event)/LA/([a-z0-9-]+)/"#, in: index).map { $0[1] }).subtracting(skip).sorted()
        guard !slugs.isEmpty else { throw LiveResultsError.noDistricts }
        let status = (try? await get(la.appending(path: "status"))) ?? ""
        let elected = (try? await get(la.appending(path: "state/elected"))) ?? ""

        // District -> statuses reached ("check count commenced", ...), and district -> declared member.
        var statuses: [String: [String]] = [:]
        for r in rows(status) where r.count >= 2 { statuses[r[0].lowercased(), default: []].append(r[1].lowercased()) }
        var winners: [String: String] = [:]
        for r in rows(elected) where r.count >= 2 && !r[0].isEmpty && !r[1].isEmpty { winners[r[0].lowercased()] = r[1] }

        // Only ask for the pages the status page says exist.
        var urls: [URL] = []
        // Match status rows to districts on letters only ("Ku-ring-gai" vs "ku-ring-gai", "Badgerys Creek" vs "badgerys-creek").
        func key(_ s: String) -> String { s.lowercased().filter(\.isLetter) }
        var statusByKey: [String: [String]] = [:]
        for (d, st) in statuses { statusByKey[key(d)] = st }
        for slug in slugs {
            let st = statusByKey[key(slug)] ?? []
            var pages = ["fp", "TCP"]
            if st.contains(where: { $0.contains("check count commenced") }) { pages.append("cc/fp_summary") }
            if st.contains(where: { $0.contains("distribution of preferences complete") }) { pages.append("dop/dop") }
            urls += pages.map { la.appending(path: "\(slug)/\($0)") }
        }
        let fetched = try await fetchAll(urls)
        return slugs.compactMap { slug in
            func page(_ p: String) -> String? { fetched[la.appending(path: "\(slug)/\(p)")] }
            let district = page("fp").flatMap(nswDistrictName) ?? slug.replacingOccurrences(of: "-", with: " ")
            return parseNSWDistrict(fp: page("fp"), checkCount: page("cc/fp_summary"), tcp: page("TCP"), dop: page("dop/dop"),
                                    statuses: statuses[district.lowercased()] ?? [], elected: winners[district.lowercased()],
                                    previousShares: previous)
        }
    }

    private static func nswDistrictName(_ page: String) -> String? {
        matches(#"State Electoral District of\s*([^<]+)"#, in: page).first.map { text($0[1]) }
    }

    private struct NSWCandidate { let raw: String; let name: String; let party: Party; let partyName: String; let votes: Int }

    /// First preferences, total votes and enrolment from a district's fp (or check count) page.
    private static func nswFirstPreferences(_ page: String) -> ([NSWCandidate], Int, Int) {
        let tables = matches(#"<table.*?</table>"#, in: page, options: .dotMatchesLineSeparators).map { $0[0] }
        var cands: [NSWCandidate] = []
        if let t = tables.first {
            for row in matches(#"<tr[^>]*>(.*?)</tr>"#, in: t, options: .dotMatchesLineSeparators) {
                let tds = matches(#"<td([^>]*)>(.*?)</td>"#, in: row[1], options: .dotMatchesLineSeparators)
                guard tds.count >= 3, let v = number(text(tds[2][2])) else { continue }
                let raw = text(tds[0][2])
                if raw.uppercased().hasPrefix("TOTAL") { continue }
                let full = matches(#"title="([^"]*)""#, in: tds[1][1]).first.map { text($0[1]) } ?? ""
                let (party, partyName) = NSWParty.match(short: text(tds[1][2]), full: full)
                cands.append(NSWCandidate(raw: raw, name: nswName(raw), party: party, partyName: partyName, votes: Int(v)))
            }
        }
        var total = 0
        outer: for t in tables.dropFirst() {
            for r in rows(t, headers: true) where r.first?.lowercased().hasPrefix("total votes / ballot papers") == true {
                if let last = r.dropFirst().filter({ !$0.contains("%") }).compactMap(number).last { total = Int(last) }
                break outer
            }
        }
        let enrolled = matches(#"Electors Enrolled[^<]*:\s*</strong>\s*([\d,]+)"#, in: page).first.flatMap { number($0[1]) } ?? 0
        return (cands, total, Int(enrolled))
    }

    /// The two-candidate count: the final distribution of preferences once done, else the TCP page.
    private static func nswTwoCandidate(tcp: String?, dop: String?, _ cands: [NSWCandidate]) -> [(NSWCandidate, Int)] {
        func cand(_ label: String) -> NSWCandidate? {
            let l = label.uppercased()
            return cands.first { $0.raw.uppercased() == l } ?? cands.first { l.hasPrefix($0.raw.uppercased()) }
        }
        let tables = { (p: String) in matches(#"<table.*?</table>"#, in: p, options: .dotMatchesLineSeparators).map { $0[0] } }
        if let dop {
            var out: [(NSWCandidate, Int)] = []
            for t in tables(dop) {
                for r in rows(t) where r.count >= 3 && !r.contains("EXCLUDED") {
                    guard let c = cand(r[0]) else { continue }
                    // "11,814", or "ELECTED 28,184" for the winner: the last count's total is the last number.
                    let nums = r.dropFirst().filter { !$0.contains("%") }
                        .compactMap { number($0.replacingOccurrences(of: #"[A-Za-z ]"#, with: "", options: .regularExpression)) }
                    if let last = nums.last { out.append((c, Int(last))) }
                }
            }
            if out.count == 2 { return out }
        }
        guard let tcp, !tcp.contains("choose TCP candidates") else { return [] }
        // A summary table listing the two finalists ("SURNAME Given | party | votes | %").
        for t in tables(tcp) {
            var out: [(NSWCandidate, Int)] = []
            for r in rows(t) where r.count >= 2 {
                guard let c = cand(r[0]),
                      let v = r.dropFirst().filter({ !$0.contains("%") }).compactMap(number).first else { continue }
                out.append((c, Int(v)))
            }
            if out.count == 2 { return out }
        }
        // Or a venue table with the two finalists as columns ("CLANCY (LIB)") and a "Total" row.
        let col = #"^[A-Z'\- ]+\s*\("#
        for t in tables(tcp) {
            let rs = rows(t, headers: true)
            guard let head = rs.first(where: { $0.filter { $0.range(of: col, options: .regularExpression) != nil }.count == 2 }) else { continue }
            let totals = rs.filter { $0.first?.lowercased().hasPrefix("total") == true }
            guard let row = totals.first(where: { !($0.last ?? "").hasSuffix("%") }) else { continue }
            var out: [(NSWCandidate, Int)] = []
            for (i, h) in head.enumerated() where h.range(of: col, options: .regularExpression) != nil {
                let sur = h.components(separatedBy: "(")[0].trimmingCharacters(in: .whitespaces).uppercased()
                if let c = cands.first(where: { $0.raw.uppercased().hasPrefix(sur + " ") }), i < row.count, let v = number(row[i]) {
                    out.append((c, Int(v)))
                }
            }
            if out.count == 2 { return out }
        }
        return []
    }

    static func parseNSWDistrict(fp: String?, checkCount: String?, tcp: String?, dop: String?, statuses: [String],
                                 elected: String?, previousShares: [String: Double]) -> (Seat, String?)? {
        guard let first = fp ?? checkCount, let name = nswDistrictName(first) else { return nil }
        var (cands, total, enrolled) = nswFirstPreferences(first)
        if let checkCount {
            let (cc, ccTotal, ccEnrolled) = nswFirstPreferences(checkCount)
            // The check count recounts everything; use it once it has caught up with the initial count.
            if !cc.isEmpty, ccTotal >= total || statuses.contains(where: { $0.contains("check count complete") }) {
                (cands, total, enrolled) = (cc, ccTotal, ccEnrolled > 0 ? ccEnrolled : enrolled)
            }
        }
        let formal = cands.reduce(0) { $0 + $1.votes }
        let pairs = nswTwoCandidate(tcp: tcp, dop: dop, cands)
        let tcpTotal = pairs.reduce(0) { $0 + $1.1 }
        let tcpSeats = pairs.sorted { $0.1 > $1.1 }.map {
            Candidate(name: $0.0.name, party: $0.0.party, partyName: $0.0.partyName, votes: $0.1,
                      pct: pct($0.1, tcpTotal), swing: nil, elected: nil)
        }
        let byVotes = cands.sorted { $0.votes > $1.votes }
        let declared = elected != nil || statuses.contains { $0.contains("declared elected") }
        var leader = tcpSeats.first?.name ?? byVotes.first?.name
        var inDoubt = false, tooClose = false
        var wrongPair = false
        if !declared, tcpSeats.count == 2, byVotes.count >= 2 {
            wrongPair = Set(tcpSeats.map(\.name)) != Set(byVotes.prefix(2).map(\.name))
            let fpLead = pct(byVotes[0].votes, formal) - pct(byVotes[1].votes, formal)
            if wrongPair, tcpSeats[0].name != byVotes[0].name {
                leader = nil
                inDoubt = true
            } else if tcpSeats[0].pct - 50 < 1 || (wrongPair && wrongPairTooClose(fpLead: fpLead, leader: byVotes[0].party, second: byVotes[1].party, tcpLeaderPct: tcpSeats[0].pct)) {
                leader = nil
                tooClose = true
            }
        } else if !declared, tcpSeats.isEmpty, byVotes.count >= 2, pct(byVotes[0].votes, formal) < 50 {
            // No preference count yet: a first-preference lead only counts if it's a clear majority.
            leader = nil
            tooClose = true
        }
        if declared, let elected {
            let n = nswName(elected).lowercased()
            leader = cands.first { $0.name.lowercased() == n }?.name ?? leader
        }
        let candidates = byVotes.map { c -> Candidate in
            let share = pct(c.votes, formal)
            let swing = [Party.IND, .OTH].contains(c.party) ? nil
                : previousShares["\(name)|\(c.party.rawValue)"].map { ((share - $0) * 10).rounded(.toNearestOrEven) / 10 }
            return Candidate(name: c.name, party: c.party, partyName: c.partyName, votes: c.votes,
                             pct: share, swing: swing, elected: declared && c.name == leader)
        }
        let winner = candidates.first { $0.name == leader }.map { Winner(name: $0.name, party: $0.party, partyName: $0.partyName) }
        let seat = Seat(
            name: name, region: "NSW", mapName: name, key: name,
            candidates: candidates, tcp: tcpSeats, winner: winner, members: nil, formal: formal,
            margin: tcpSeats.count == 2 && !inDoubt && !wrongPair ? ((tcpSeats[0].pct - 50) * 100).rounded() / 100 : nil,
            counted: enrolled > 0 && total > 0 ? (1000 * Double(total) / Double(enrolled)).rounded() / 10 : nil,
            declared: declared, inDoubt: inDoubt ? true : nil, tooClose: tooClose ? true : nil, tcpPending: nil,
            enrolled: enrolled > 0 && total > 0 ? enrolled : nil, totalVotes: enrolled > 0 && total > 0 ? total : nil)
        return (seat, nswUpdated(first))
    }

    /// "Page content last changed: 21/04/2023 20:10:00" -> "Friday, 21 April 2023 20:10:00" (the VEC's style).
    private static func nswUpdated(_ page: String) -> String? {
        guard let raw = matches(#"Page content last changed:\s*(?:<br\s*/?>)?\s*(\d{2}/\d{2}/\d{4} \d{2}:\d{2}:\d{2})"#, in: page).first?[1]
        else { return nil }
        let inF = DateFormatter(); inF.locale = Locale(identifier: "en_AU"); inF.dateFormat = "dd/MM/yyyy HH:mm:ss"
        inF.timeZone = TimeZone(identifier: "Australia/Sydney")
        guard let d = inF.date(from: raw) else { return nil }
        let outF = DateFormatter(); outF.locale = Locale(identifier: "en_AU"); outF.dateFormat = "EEEE, d MMMM yyyy HH:mm:ss"
        outF.timeZone = TimeZone(identifier: "Australia/Sydney")
        return outF.string(from: d)
    }

    /// "DAVERN Eli" -> "Eli Davern", "McKEOWN Karen" -> "Karen McKeown", "AMON Roderick (Rory)" -> "Rory Amon".
    static func nswName(_ raw: String) -> String {
        let nick = matches(#"\(([^)]+)\)"#, in: raw).first?[1]
        let words = raw.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .split(separator: " ").map(String.init)
        var surname: [String] = []
        for w in words {
            let letters = w.filter(\.isLetter).replacingOccurrences(of: #"^(Mc|Mac)"#, with: "", options: .regularExpression)
            if !letters.isEmpty, letters == letters.uppercased(),
               !surname.isEmpty || letters.count > 1 || words.count == 1, surname.count < words.count - 1 {
                surname.append(w)
            } else { break }
        }
        guard !surname.isEmpty else { return raw.capitalized }
        let given = nick ?? words.dropFirst(surname.count).joined(separator: " ")
        // vecName("MCKEOWN, X") -> "X McKeown": reuse its surname casing.
        let sur = String(vecName(surname.joined(separator: " ").uppercased() + ", X").dropFirst(2))
        return "\(given) \(sur)".trimmingCharacters(in: .whitespaces)
    }

    // MARK: Parsing (mirrors tools/build_data.py parse_vec_district)

    static func parseDistrict(_ page: String, previousShares: [String: Double]) -> (Seat, String?)? {
        guard let name = matches(#"<h1[^>]*>\s*(.*?)\s+District results"#, in: page, options: [.caseInsensitive, .dotMatchesLineSeparators]).first.map({ text($0[1]) })
        else { return nil }
        let tables = matches(#"<table.*?</table>"#, in: page, options: .dotMatchesLineSeparators).map { $0[0] }

        var raw: [(name: String, party: Party, partyName: String, votes: Int)] = []
        var rawNames: [String] = []   // the VEC's "SURNAME, First", to match the 3CP table's column headings
        if let t = tables.first {
            for row in rows(t) where row.count >= 3 {
                guard let v = number(row[2]) else { continue }
                rawNames.append(row[0])
                let pn = PartyMatcher.clean(row[1])
                raw.append((vecName(row[0]), row[1].isEmpty ? .IND : PartyMatcher.party(row[1]), pn.isEmpty ? "Independent" : pn, Int(v)))
            }
        }
        var tcpRaw: [(name: String, party: Party, partyName: String, votes: Int)] = []
        var distributed = false
        if tables.count > 1 {
            let tcpRows = rows(tables[1], headers: true)
            if let header = tcpRows.first, header.count > 1, header.first?.isEmpty == true,
               let totals = tcpRows.first(where: { ["3CP", "2CP"].contains($0.first?.uppercased() ?? "") }) {
                // A 3-candidate count: candidates across the top, totals in the "3CP" row.
                for (head, value) in zip(header.dropFirst(), totals.dropFirst()) {
                    guard let v = number(value),
                          let i = rawNames.firstIndex(where: { head.uppercased().hasPrefix($0.uppercased()) }) else { continue }
                    let c = raw[i]
                    tcpRaw.append((c.name, c.party, c.partyName, Int(v)))
                }
            } else {
                // The VEC reverses the Candidate and Party columns after distributing preferences.
                let distribution = tcpRows.first?.prefix(3).elementsEqual(["Candidate", "Party", "Votes after distribution"]) == true
                for row in rows(tables[1]) where row.count >= 3 {
                    guard let v = number(row[2]) else { continue }
                    guard let i = rawNames.firstIndex(of: row[distribution ? 0 : 1]) else { return nil }
                    let c = raw[i]
                    tcpRaw.append((c.name, c.party, c.partyName, Int(v)))
                }
                distributed = distribution && tcpRaw.count == 2
            }
        }
        let formal = raw.reduce(0) { $0 + $1.votes }
        let tcpTotal = tcpRaw.reduce(0) { $0 + $1.votes }
        let tcp = tcpRaw.sorted { $0.votes > $1.votes }.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes,
                      pct: pct($0.votes, tcpTotal), swing: nil, elected: nil)
        }

        let declaredBox = matches(#"(?:Elected member</h2>|Successful candidate</h3>)(.*?)</div>"#, in: page,
                                  options: .dotMatchesLineSeparators).first.map { text($0[1]).lowercased() } ?? ""
        let elected = raw.indices.first {
            declaredBox.hasPrefix(rawNames[$0].lowercased()) || declaredBox.hasPrefix(raw[$0].name.lowercased())
        }
        let declared = elected != nil
        var leader = tcp.first?.name ?? raw.max { $0.votes < $1.votes }?.name
        // The VEC picks the two finalists before polling day. If the count shows a different top two and
        // its two-candidate leader isn't ahead on first preferences either, the seat is in doubt.
        let byVotes = raw.sorted { $0.votes > $1.votes }
        var inDoubt = false, tooClose = false, tcpPending = false, abcProjection = false
        if let elected {
            leader = raw[elected].name
        } else if distributed {
            // The actual finalists can differ from the first-preference leaders.
            if tcp[0].votes == tcp[1].votes {
                leader = nil
                tooClose = true
            }
        } else if !tcp.isEmpty, tcpTotal == 0 {
            // The VEC has picked a new pair and reset its two-candidate count while it rechecks the votes.
            leader = nil
            inDoubt = true
            tcpPending = true
        } else if tcp.count >= 3 {
            // A three-way count: whoever is knocked out third decides it on preferences.
            leader = nil
            inDoubt = true
        } else if tcp.count == 2, byVotes.count >= 2 {
            let wrongPair = Set(tcp.map(\.name)) != Set(byVotes.prefix(2).map(\.name))
            let fpLead = pct(byVotes[0].votes, formal) - pct(byVotes[1].votes, formal)
            if wrongPair, tcp[0].name != byVotes[0].name {
                leader = nil
                inDoubt = true
            } else if tcp[0].pct - 50 < 1 || (wrongPair && wrongPairTooClose(fpLead: fpLead, leader: byVotes[0].party, second: byVotes[1].party, tcpLeaderPct: tcp[0].pct)) {
                // Too close to call: under a point ahead, or a narrow first-preference lead.
                leader = nil
                tooClose = true
            }
        } else if tcp.isEmpty, byVotes.count >= 2, pct(byVotes[0].votes, formal) < 50 {
            // https://www.abc.net.au/news/elections/vic/2026/guide/ripo
            if name == "Ripon", page.contains("removed the 2-candidate-preferred totals"),
               let i = rawNames.firstIndex(of: "READ, Megan") {
                leader = raw[i].name
                abcProjection = true
            } else {
                leader = nil
                tooClose = true
            }
        }

        let candidates = raw.sorted { $0.votes > $1.votes }.map { c -> Candidate in
            let share = pct(c.votes, formal)
            let swing = [Party.IND, .OTH].contains(c.party) ? nil
                : previousShares["\(name)|\(c.party.rawValue)"].map { ((share - $0) * 10).rounded(.toNearestOrEven) / 10 }
            return Candidate(name: c.name, party: c.party, partyName: c.partyName, votes: c.votes,
                             pct: share, swing: swing, elected: declared && c.name == leader)
        }
        let winner = (candidates.first { $0.name == leader } ?? (inDoubt || tooClose ? nil : tcp.first)).map {
            Winner(name: $0.name, party: $0.party, partyName: $0.partyName)
        }
        let enrolled = number(stat(page, "Total enrolled voters:")) ?? 0
        let total = number(stat(page, "Total votes:").components(separatedBy: "(").first ?? "") ?? 0
        let seat = Seat(
            name: name, region: "VIC", mapName: name, key: name,
            candidates: candidates, tcp: tcp, winner: winner, members: nil, formal: formal,
            margin: tcp.count == 2 && !inDoubt && (distributed ? leader != nil : Set(tcp.map(\.name)) == Set(byVotes.prefix(2).map(\.name)))
                ? ((tcp[0].pct - 50) * 100).rounded() / 100 : nil,
            counted: enrolled > 0 ? (1000 * total / enrolled).rounded() / 10 : nil,
            declared: declared, inDoubt: inDoubt ? true : nil, tooClose: tooClose ? true : nil,
            tcpPending: tcpPending ? true : nil,
            enrolled: enrolled > 0 ? Int(enrolled) : nil, totalVotes: total > 0 ? Int(total) : nil,
            preferencesDistributed: distributed ? true : nil, abcProjection: abcProjection ? true : nil)
        let updated = matches(#"Last updated:\s*([^<]+)"#, in: page).first.map { $0[1].trimmingCharacters(in: .whitespacesAndNewlines) }
        return (seat, updated)
    }

    static func assemble(base: Election, seats: [Seat], updated: String?) -> Election {
        var votes: [Party: Int] = [:]
        var won: [Party: Int] = [:]
        for s in seats {
            for c in s.candidates { votes[c.party, default: 0] += c.votes }
            if let members = s.members {   // multi-member electorates (ACT)
                for m in members { won[m.party, default: 0] += 1 }
            } else if let w = s.winner { won[w.party, default: 0] += 1 }
        }
        let total = votes.values.reduce(0, +)
        let summary = votes.sorted { $0.value > $1.value }.map {
            PartyTotal(party: $0.key, votes: $0.value, pct: pct($0.value, total), seats: won[$0.key] ?? 0)
        }
        let counted = seats.compactMap(\.counted)
        return Election(
            id: base.id, jurisdiction: base.jurisdiction, title: base.title, year: base.year, date: base.date,
            boundarySet: base.boundarySet, seatCount: won.values.reduce(0, +) + seats.filter { $0.winner == nil && $0.members == nil }.count, summary: summary, seats: seats,
            provisional: seats.contains { $0.declared != true },
            updated: updated ?? base.updated,
            counted: counted.isEmpty ? nil : (10 * counted.reduce(0, +) / Double(counted.count)).rounded() / 10)
    }

    // MARK: Helpers

    private static func get(_ url: URL) async throws -> String {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        req.setValue("VoteMap/0.1 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: req)
        // The NSWEC redirects an event that hasn't started to its archive site.
        if let final = response.url?.host, final != url.host { throw LiveResultsError.notStarted }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw [429, 503].contains(http.statusCode) ? LiveResultsError.busy : LiveResultsError.unavailable
        }
        return String(decoding: data, as: UTF8.self)
    }

    /// Turn network errors into short messages a person can act on.
    private static func friendly(_ error: Error) -> Error {
        if error is LiveResultsError || error is CancellationError { return error }
        if let u = error as? URLError {
            switch u.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed: return LiveResultsError.offline
            case .cancelled: return CancellationError()
            default: return LiveResultsError.unavailable
            }
        }
        return LiveResultsError.unavailable
    }

    private static func rows(_ table: String, headers: Bool = false) -> [[String]] {
        // `headers` also reads <th> cells (the 3CP table's candidate headings).
        let cell = headers ? #"<t[hd][^>]*>(.*?)</t[hd]>"# : #"<td[^>]*>(.*?)</td>"#
        return matches(#"<tr[^>]*>(.*?)</tr>"#, in: table, options: .dotMatchesLineSeparators).map { row in
            matches(cell, in: row[1], options: .dotMatchesLineSeparators).map { text($0[1]) }
        }
    }

    private static func stat(_ page: String, _ label: String) -> String {
        let p = NSRegularExpression.escapedPattern(for: label) + #"\s*</p>\s*<p[^>]*>(.*?)</p>"#
        return matches(p, in: page, options: .dotMatchesLineSeparators).first.map { text($0[1]) } ?? ""
    }

    /// "PULFORD, Adam" -> "Adam Pulford"
    static func vecName(_ raw: String) -> String {
        let parts = raw.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 2 else { return raw.capitalized }
        let surname = parts[0].lowercased().split(separator: " ").map { word in
            word.split(separator: "-").map { w -> String in
                var s = w.capitalized
                if s.hasPrefix("Mc"), s.count > 2 { s = "Mc" + s.dropFirst(2).capitalized }
                if s.hasPrefix("O'"), s.count > 2 { s = "O'" + s.dropFirst(2).capitalized }
                return s
            }.joined(separator: "-")
        }.joined(separator: " ")
        return "\(parts[1]) \(surname)"
    }

    private static func number(_ s: String) -> Double? {
        Double(s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespaces))
    }

    private static func pct(_ n: Int, _ d: Int) -> Double {
        d > 0 ? (10000 * Double(n) / Double(d)).rounded() / 100 : 0
    }

    static func text(_ html: String) -> String {
        var s = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        for (k, v) in ["&quot;": "\"", "&lt;": "<", "&gt;": ">", "&nbsp;": " "] {
            s = s.replacingOccurrences(of: k, with: v)
        }
        // Numeric entities, e.g. "Lu&#226;n" -> "Luân", "&#x2013;" -> "–".
        for m in matches(#"&#(x?)([0-9A-Fa-f]+);"#, in: s).reversed() {
            if let code = UInt32(m[2], radix: m[1].isEmpty ? 10 : 16), let scalar = Unicode.Scalar(code) {
                s = s.replacingOccurrences(of: m[0], with: String(Character(scalar)))
            }
        }
        s = s.replacingOccurrences(of: "&amp;", with: "&")
        return s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func matches(_ pattern: String, in s: String,
                                options: NSRegularExpression.Options = []) -> [[String]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options) else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                let r = m.range(at: i)
                return r.location == NSNotFound ? "" : ns.substring(with: r)
            }
        }
    }
}

/// Maps a party name as printed by an electoral commission to a Party (mirrors tools/build_data.py).
enum PartyMatcher {
    private static let aliases: [Party: [String]] = [
        .ALP: ["alp", "labor", "australian labor party", "australian labor"],
        .LIB: ["lp", "liberal", "lib", "liberal party"],
        .LNP: ["lnp", "liberal national", "liberal national party"],
        .NAT: ["np", "national", "nationals", "the nationals", "national party"],
        .CLP: ["clp", "country liberal", "country liberals", "country liberal party"],
        .GRN: ["grn", "greens", "the greens", "australian greens"],
        .IND: ["ind", "independent", ""],
        .ONP: ["on", "one nation", "pauline hanson's one nation"],
        .KAP: ["kap", "katter's australian", "katter's australian party"],
        .UAP: ["uap", "united australia", "united australia party", "trumpet of patriots"],
        .CA: ["ca", "centre alliance"],
        .SFF: ["shooters, fishers and farmers", "shooters, fishers and farmers party", "sff"],
        .JLN: ["jacqui lambie network", "lambie", "jln"],
    ]
    private static let lookup: [String: Party] = {
        var d: [String: Party] = [:]
        for (p, names) in aliases { for n in names { d[n] = p } }
        return d
    }()

    static func clean(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        for pattern in [#"\s*\((current|[A-Za-z]{2,3})\)$"#, #"\s+(VIC|NSW|QLD|WA|SA|TAS|NT|ACT)$"#, #"\s+Victoria$"#] {
            s = s.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s
    }

    static func party(_ raw: String) -> Party { lookup[clean(raw).lowercased()] ?? .OTH }
}

/// NSW Electoral Commission party names (registered names like "The Liberal Party of Australia, New South Wales
/// Division", or the initial count's short "Liberal") -> party and display name. Mirrors build_data.NSWEC_PARTIES.
enum NSWParty {
    private static let table: [(String, Party, String)] = [
        ("liberal democrat", .OTH, "Liberal Democrats"),
        ("labor", .ALP, "Labor"),
        ("liberal party of australia|^liberal$", .LIB, "Liberal"),
        ("national", .NAT, "Nationals"),
        ("greens", .GRN, "Greens"),
        ("shooters", .SFF, "Shooters, Fishers and Farmers"),
        ("one nation", .ONP, "One Nation"),
        ("^independent$|^ind$", .IND, "Independent"),
    ]

    static func match(short: String, full: String) -> (Party, String) {
        if short.trimmingCharacters(in: .whitespaces).isEmpty && full.trimmingCharacters(in: .whitespaces).isEmpty {
            return (.IND, "Independent")
        }
        for raw in [full, short] {
            let low = PartyMatcher.clean(raw).lowercased().trimmingCharacters(in: .whitespaces)
            guard !low.isEmpty else { continue }
            for (pattern, party, name) in table where low.range(of: pattern, options: .regularExpression) != nil {
                return (party, name)
            }
        }
        // Another party, tidied: "Sustainable Australia Party - Stop Overdevelopment / Corruption" -> "Sustainable Australia".
        var name = (full.isEmpty ? short : full).components(separatedBy: " - ")[0]
        for p in [#"\s*\([^)]*\)"#, #"\s+Incorporated$"#, #"\s+Inc\.?$"#, #"\s+(NSW|New South Wales)\b"#, #"\s+Party$"#] {
            name = name.replacingOccurrences(of: p, with: "", options: .regularExpression)
        }
        name = name.trimmingCharacters(in: .whitespaces)
        return (PartyMatcher.party(name), name.isEmpty ? "Independent" : name)
    }
}

extension ISO8601DateFormatter {
    /// "2024-11-13T14:43:03.615625+10:00" (the ECQ's timestamps, with fractional seconds).
    nonisolated(unsafe) static let withFractions: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}
