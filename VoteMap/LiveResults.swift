import Foundation

/// Where to fetch a live count for an election that is still being counted.
struct LiveSource: Sendable {
    let base: URL
    let indexPath: String
    let districtPathPrefix: String
    /// Election to compare against for swings (same district names).
    let previousElectionID: String

    static let byElectionID: [String: LiveSource] = [
        "vic-2026": LiveSource(
            base: URL(string: "https://www.vec.vic.gov.au")!,
            indexPath: "/results/2026-results/district-election-page",
            districtPathPrefix: "/results/2026-results/district-election-page/results-by-district/",
            previousElectionID: "vic-2022"),
    ]
}

enum LiveResultsError: LocalizedError {
    case noDistricts, nothingParsed, busy, offline, unavailable
    var errorDescription: String? {
        switch self {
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
    /// How often the app refreshes a live count while it's on screen. Kept modest: every device
    /// running the app fetches ~90 pages from the electoral commission per refresh.
    static let refreshInterval: Duration = .seconds(10 * 60)
    /// Wait after consecutive failures: 10, 20, then 30 minutes.
    static func retryDelay(afterFailures n: Int) -> Duration { .seconds(min(n + 1, 3) * 10 * 60) }
    private static let maxConcurrentRequests = 2

    static func fetch(_ source: LiveSource, base: Election, previous: Election?) async throws -> Election {
        let index: String
        do { index = try await get(source.base.appending(path: source.indexPath)) } catch { throw friendly(error) }
        let paths = Array(Set(matches(#"href="(\#(NSRegularExpression.escapedPattern(for: source.districtPathPrefix))[^"]+)""#, in: index).map { $0[1] }))
            .sorted()
        guard !paths.isEmpty else { throw LiveResultsError.noDistricts }

        // Previous result for swings: (district, party) -> first-preference %.
        var prevShare: [String: Double] = [:]
        for s in previous?.seats ?? [] {
            for c in s.candidates { prevShare["\(s.name)|\(c.party.rawValue)", default: 0] += c.pct }
        }
        let prev = prevShare

        // Fetch a few pages at a time to go easy on the electoral commission's site.
        var pages: [String] = []
        try await withThrowingTaskGroup(of: String?.self) { group in
            var it = paths.makeIterator()
            for _ in 0..<maxConcurrentRequests {
                guard let p = it.next() else { break }
                group.addTask { try? await get(source.base.appending(path: p)) }
            }
            while let page = try await group.next() {
                if let page { pages.append(page) }
                if let p = it.next() { group.addTask { try? await get(source.base.appending(path: p)) } }
            }
        }

        var seats: [Seat] = []
        var updated: [String] = []
        for page in pages {
            guard let (seat, upd) = parseDistrict(page, previousShares: prev), !seat.candidates.isEmpty else { continue }
            seats.append(seat)
            if let upd { updated.append(upd) }
        }
        guard !seats.isEmpty else { throw LiveResultsError.nothingParsed }
        // Keep districts we couldn't refresh this time, so the map never loses a seat.
        let got = Set(seats.map(\.name))
        seats += base.seats.filter { !got.contains($0.name) }
        seats.sort { $0.name < $1.name }
        return assemble(base: base, seats: seats, updated: updated.max { $0.suffix(8) < $1.suffix(8) })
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
                for row in rows(tables[1]) where row.count >= 3 {
                    guard let v = number(row[2]) else { continue }
                    let pn = PartyMatcher.clean(row[0])
                    tcpRaw.append((vecName(row[1]), PartyMatcher.party(row[0]), pn.isEmpty ? "Independent" : pn, Int(v)))
                }
            }
        }
        let formal = raw.reduce(0) { $0 + $1.votes }
        let tcpTotal = tcpRaw.reduce(0) { $0 + $1.votes }
        let tcp = tcpRaw.sorted { $0.votes > $1.votes }.map {
            Candidate(name: $0.name, party: $0.party, partyName: $0.partyName, votes: $0.votes,
                      pct: pct($0.votes, tcpTotal), swing: nil, elected: nil)
        }

        let declaredBox = matches(#"Successful candidate</h3>(.*?)</div>"#, in: page, options: .dotMatchesLineSeparators).first?[1]
        let declared = declaredBox.map { !$0.contains("will display here") } ?? false
        var leader = tcp.first?.name ?? raw.max { $0.votes < $1.votes }?.name
        // The VEC picks the two finalists before polling day. If the count shows a different top two and
        // its two-candidate leader isn't ahead on first preferences either, the seat is in doubt.
        let byVotes = raw.sorted { $0.votes > $1.votes }
        var inDoubt = false, tooClose = false, tcpPending = false
        if !declared, !tcp.isEmpty, tcpTotal == 0 {
            // The VEC has picked a new pair and reset its two-candidate count while it rechecks the votes.
            leader = nil
            inDoubt = true
            tcpPending = true
        } else if !declared, tcp.count >= 3 {
            // A three-way count: whoever is knocked out third decides it on preferences.
            leader = nil
            inDoubt = true
        } else if !declared, tcp.count == 2, byVotes.count >= 2 {
            let wrongPair = Set(tcp.map(\.name)) != Set(byVotes.prefix(2).map(\.name))
            let fpLead = pct(byVotes[0].votes, formal) - pct(byVotes[1].votes, formal)
            if wrongPair, tcp[0].name != byVotes[0].name {
                leader = nil
                inDoubt = true
            } else if tcp[0].pct - 50 < 1 || (wrongPair && fpLead < 5) {
                // Too close to call: under a point ahead, or a narrow first-preference lead.
                leader = nil
                tooClose = true
            }
        }
        if declared, let box = declaredBox.map(text) {
            leader = raw.first { box.localizedCaseInsensitiveContains($0.name) }?.name ?? leader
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
            // No margin when the VEC's count is against someone outside the top two: it would overstate the lead.
            margin: tcp.count == 2 && !inDoubt && Set(tcp.map(\.name)) == Set(byVotes.prefix(2).map(\.name))
                ? ((tcp[0].pct - 50) * 100).rounded() / 100 : nil,
            counted: enrolled > 0 ? (1000 * total / enrolled).rounded() / 10 : nil,
            declared: declared, inDoubt: inDoubt ? true : nil, tooClose: tooClose ? true : nil,
            tcpPending: tcpPending ? true : nil,
            enrolled: enrolled > 0 ? Int(enrolled) : nil, totalVotes: total > 0 ? Int(total) : nil)
        let updated = matches(#"Last updated:\s*([^<]+)"#, in: page).first.map { $0[1].trimmingCharacters(in: .whitespacesAndNewlines) }
        return (seat, updated)
    }

    private static func assemble(base: Election, seats: [Seat], updated: String?) -> Election {
        var votes: [Party: Int] = [:]
        var won: [Party: Int] = [:]
        for s in seats {
            for c in s.candidates { votes[c.party, default: 0] += c.votes }
            if let w = s.winner { won[w.party, default: 0] += 1 }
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
        return matches(#"<tr>(.*?)</tr>"#, in: table, options: .dotMatchesLineSeparators).map { row in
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
