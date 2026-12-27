import Foundation

/// Stable official player pages. Terms, captions and controls stay with the broadcaster.
struct ChamberBroadcast: Identifiable, Sendable {
    enum Chamber: String, Decodable, Sendable {
        case house, senate, federation, assembly, council
    }
    enum Status: Sendable {
        case checking, live, today, offAir, unscheduled, unknown

        var label: String {
            switch self {
            case .checking: "Checking…"
            case .live: "Live"
            case .today: "Sitting today"
            case .offAir: "Off air"
            case .unscheduled: "No sitting scheduled"
            case .unknown: "Status unavailable"
            }
        }
    }
    let place: Jurisdiction
    let chamber: Chamber
    let url: URL
    var status: Status = .checking
    var stream: Stream?
    var id: String { place.rawValue + "." + chamber.rawValue }
    var name: String {
        switch chamber {
        case .house: "House of Representatives"
        case .senate: "Senate"
        case .federation: "Federation Chamber"
        case .assembly: [.tas, .sa].contains(place) ? "House of Assembly" : "Legislative Assembly"
        case .council: "Legislative Council"
        }
    }

    struct Stream: Decodable, Sendable {
        let place: Jurisdiction
        let chamber: Chamber
        let video: String?
        let embed: Bool?
    }
    struct Snapshot: Decodable, Sendable {
        let checked: Date
        let streams: [Stream]

        func current(at now: Date) -> [Stream] {
            // A Pages deployment can be late, even after a successful HTTP request.
            guard (-30...720).contains(now.timeIntervalSince(checked)) else { return [] }
            return streams.filter { s in
                switch s.place {
                case .tas: return [.assembly, .council].contains(s.chamber) && s.video == nil
                case .federal:
                    return [.house, .senate, .federation].contains(s.chamber) &&
                        s.video?.count == 11 && s.video?.has(#"^[A-Za-z0-9_-]{11}$"#) == true
                default: return false
                }
            }
        }
    }

    static let directory: [Self] = {
        func page(_ place: Jurisdiction, _ chamber: Chamber, _ path: String) -> Self {
            Self(place: place, chamber: chamber, url: URL(string: "https://" + path)!)
        }
        let federal = "www.youtube.com/@AUSParliamentLive/streams"
        return [
            page(.federal, .house, federal), page(.federal, .senate, federal), page(.federal, .federation, federal),
            page(.nsw, .assembly, "www.parliament.nsw.gov.au/webcasts/la-webcast"),
            page(.nsw, .council, "www.parliament.nsw.gov.au/webcasts/lc-webcast"),
            page(.vic, .assembly, "www.parliament.vic.gov.au/assembly"),
            page(.vic, .council, "www.parliament.vic.gov.au/council"),
            page(.qld, .assembly, "www.parliament.qld.gov.au/work-of-the-assembly/live-and-archived-broadcasts/live"),
            page(.wa, .assembly, "www.parliament.wa.gov.au/watch"),
            page(.wa, .council, "www.parliament.wa.gov.au/watch"),
            page(.sa, .assembly, "www.parliament.sa.gov.au/about-parliament/broadcast-pages/hoa"),
            page(.sa, .council, "www.parliament.sa.gov.au/about-parliament/broadcast-pages/lc"),
            page(.tas, .assembly, "www.parliament.tas.gov.au/stream/house-of-assembly"),
            page(.tas, .council, "www.parliament.tas.gov.au/stream/legislative-council"),
            page(.act, .assembly, "broadcast.parliament.act.gov.au/live"),
            page(.nt, .assembly, "parliament.nt.gov.au/about/broadcast/video-broadcast")
        ]
    }()
}

private extension String {
    func has(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
    func match(_ pattern: String) -> String? {
        guard let range = range(of: pattern, options: .regularExpression) else { return nil }
        return String(self[range])
    }
}

/// Dates always belong to the chamber, even when the phone is overseas.
enum ChamberGuide {
    typealias Status = ChamberBroadcast.Status
    typealias Chamber = ChamberBroadcast.Chamber
    typealias Report = [Chamber: Status]
    static func calendar(_ place: Jurisdiction) -> Calendar {
        let city: String = switch place {
        case .vic: "Melbourne"
        case .tas: "Hobart"
        case .sa: "Adelaide"
        case .wa: "Perth"
        case .qld: "Brisbane"
        case .nt: "Darwin"
        default: "Sydney"
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Australia/" + city)!
        return calendar
    }

    static func date(_ place: Jurisdiction, at now: Date, format: String = "yyyy-MM-dd", offset: Int = 0) -> String {
        let calendar = calendar(place)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_AU")
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f.string(from: calendar.date(byAdding: .day, value: offset, to: now)!)
    }

    static func federal(_ data: Data, day: String) throws -> Report {
        struct Calendar: Decodable {
            struct Event: Decodable { let DateTimeFrom, DetailedType: String }
            let SelectedDate: String
            let Events: [Event]
        }
        let response = try JSONDecoder().decode(Calendar.self, from: data)
        guard response.SelectedDate.hasPrefix(day) else { return [:] }
        let events = response.Events.filter { $0.DateTimeFrom.hasPrefix(day) }.map(\.DetailedType)
        return [.house: events.contains("House Sitting") ? .today : .unscheduled,
                .senate: events.contains("Senate Sitting") ? .today : .unscheduled]
    }

    static func southAustralia(_ data: Data, day: String) throws -> Report {
        struct Event: Decodable {
            struct Kind: Decodable { let title: String }
            let date: String
            let eventType: Kind
        }
        let events = try JSONDecoder().decode([Event].self, from: data)
        var result: Report = [.assembly: .unscheduled, .council: .unscheduled]
        for event in events where event.date.hasPrefix(day) {
            let title = event.eventType.title.lowercased()
            if title.contains("both houses") || ["opening day", "budget day"].contains(title) {
                return [.assembly: .today, .council: .today]
            }
            if title.contains("sitting day") && title.contains("assembly") { result[.assembly] = .today }
            if title.contains("sitting day") && title.contains("council") { result[.council] = .today }
        }
        return result
    }

    static func page(_ html: String, place: Jurisdiction, at now: Date) -> Report {
        let s = html.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let bothOff: Report = [.assembly: .offAir, .council: .offAir]
        switch place {
        case .nsw:
            if s.contains("there are no active webcasts") { return bothOff }
            // Only active chamber links count. A committee webcast is not a chamber sitting.
            var result: Report = [:]
            if s.contains("/webcasts/la-webcast") { result[.assembly] = .live }
            if s.contains("/webcasts/lc-webcast") { result[.council] = .live }
            return result
        case .qld:
            guard let block = s.components(separatedBy: "assembly live broadcasts</h4>").dropFirst().first?
                .components(separatedBy: "committees live broadcasts").first else { return [:] }
            if block.contains("assembly is not broadcasting") { return [.assembly: .offAir] }
            if block.has(#"<video\b|<iframe\b|watch live|/live[/?]|broadcast-player|is currently broadcasting"#) {
                return [.assembly: .live]
            }
        case .act:
            // An invisible video element and default offline message exist in the page template.
            if s.has(#"id="live_vid"[^>]*style="display:\s*block"#) { return [.assembly: .live] }
            if s.has(#"id="live_msg"[^>]*data-msgid="clse""#) { return [.assembly: .offAir] }
        case .wa:
            var result: Report = [:]
            for (chamber, title) in [(Chamber.assembly, "assembly"), (.council, "council")] {
                guard let block = s.components(separatedBy: "<h3>legislative \(title)</h3>").dropFirst().first?
                    .components(separatedBy: "<h6>").first?.components(separatedBy: "<h3>").first else { continue }
                if block.contains("watch live") { result[chamber] = .live }
                else if block.contains("will next sit") { result[chamber] = .offAir }
            }
            return result
        case .nt:
            let day = date(.nt, at: now)
            guard let cell = s.match(#"sq_calendar_date="# + day + #""[^<]*</a>.*?</td>"#) else { return [:] }
            return [.assembly: cell.contains("house meeting") ? .today : .unscheduled]
        case .tas:
            var result: Report = [:]
            let day = date(.tas, at: now, format: "d MMMM").lowercased()
            let year = date(.tas, at: now, format: "yyyy")
            for (chamber, title) in [(Chamber.assembly, "house of assembly"), (.council, "legislative council")] {
                guard let row = s.match(">" + title + #" (?:-|–) [^<]+</a>"#) else { continue }
                if row.contains("live now") { result[chamber] = .live }
                else if row.has(#"\b"# + day + "(?: " + year + ")? at ") { result[chamber] = .today }
                else if row.contains(" at ") { result[chamber] = .unscheduled }
            }
            return result
        default: break
        }
        return [:]
    }

    /// Victoria's homepage says "Live now" even before proceedings start.
    /// Require a current, enabled chamber player AND activity in its live minutes.
    static func victoria(_ html: String, day: String, minutes: Data?) -> Status {
        guard let player = html.match(#"(?s)<playr\b[^>]*>"#), player.contains("date=\"\(day)T") else {
            return html.contains("Parliament next sitting") || html.contains("sittingday:false") ? .unscheduled : .unknown
        }
        guard player.contains(#":live-stream="true""#), player.contains(#":stream-disabled="false""#),
              !player.contains(#"display&quot;:true"#),
              let minutes, let root = try? JSONSerialization.jsonObject(with: minutes) as? [String: Any],
              let items = root["feedItems"] as? [[String: Any]], !items.isEmpty else { return .today }
        let newest = items[0].values.compactMap { $0 as? String }.joined(separator: " ").lowercased()
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        if newest.has(#"\b(?:house|council|assembly|sitting) (?:is |was |has )?(?:adjourned|suspended)\b"#) { return .offAir }
        return .live
    }
}

enum BroadcastService {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.timeoutIntervalForResource = 12
        c.httpShouldSetCookies = false
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private static func read(_ url: URL, body: Data? = nil) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("text/html,application/json;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        var allowed = response.url?.scheme == "https"
        #if DEBUG
        // Match project.yml's loopback-only development server.
        if url.host == "localhost", response.url?.host == "localhost" { allowed = true }
        #endif
        guard (response as? HTTPURLResponse)?.statusCode == 200, allowed,
              !data.isEmpty, data.count <= 1_500_000 else { throw URLError(.badServerResponse) }
        return data
    }

    static func snapshot(base: URL?) async -> ChamberBroadcast.Snapshot? {
        guard let base, let data = try? await read(base.appending(path: "broadcasts.json")) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ChamberBroadcast.Snapshot.self, from: data)
    }

    private static func victoria(_ url: URL, day: String) async -> ChamberBroadcast.Status {
        guard let data = try? await read(url) else { return .unknown }
        let html = String(decoding: data, as: UTF8.self)
        var minutes: Data?
        if let id = html.match(#"(?<=/api/live-minutes\?feedId=)\d+"#),
           let source = URL(string: "https://www.parliament.vic.gov.au/api/live-minutes?feedId=" + id) {
            minutes = try? await read(source)
        }
        return ChamberGuide.victoria(html, day: day, minutes: minutes)
    }

    static func check(_ place: Jurisdiction, now: Date) async -> ChamberGuide.Report {
        let day = ChamberGuide.date(place, at: now)
        let tomorrow = ChamberGuide.date(place, at: now, offset: 1)
        do {
            let url: URL
            switch place {
            case .federal:
                let calendar = URL(string: "https://www.aph.gov.au/api/calendarEvents?startDateTime=\(day)&endDateTime=\(tomorrow)")!
                return try ChamberGuide.federal(await read(calendar), day: day)
            case .sa:
                // Same public date and event filters as Parliament's yearly sitting calendar.
                let calendar = URL(string: "https://intranet-prod-criticaldates-webapp.azurewebsites.net/api/calendar/listEventsByDateRange")!
                let body = try JSONSerialization.data(withJSONObject: [
                    "startDate": day + "T00:00:00", "endDate": tomorrow + "T00:00:00",
                    "eventTypeIds": [1,28,9,2,3,4,26,31,18,5,6]
                ])
                return try ChamberGuide.southAustralia(await read(calendar, body: body), day: day)
            case .vic:
                let pages = ChamberBroadcast.directory.filter { $0.place == .vic }
                async let lower = victoria(pages[0].url, day: day)
                async let upper = victoria(pages[1].url, day: day)
                return await [.assembly: lower, .council: upper]
            case .nsw: url = URL(string: "https://www.parliament.nsw.gov.au/webcasts")!
            case .nt: url = URL(string: "https://parliament.nt.gov.au/")!
            case .tas: url = URL(string: "https://www.parliament.tas.gov.au/broadcast")!
            case .act, .qld, .wa: url = ChamberBroadcast.directory.first { $0.place == place }!.url
            }
            let html = String(decoding: try await read(url), as: UTF8.self)
            return ChamberGuide.page(html, place: place, at: now)
        } catch { return [:] }
    }
}
