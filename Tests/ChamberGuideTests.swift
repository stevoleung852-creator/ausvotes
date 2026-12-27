import Foundation
import Testing
@testable import AusVotes

struct ChamberGuideTests {
    private let now = ISO8601DateFormatter().date(from: "2026-12-21T13:15:00Z")!
    private let day = "2026-12-22"

    @Test func midnight() {
        #expect(ChamberGuide.date(.vic, at: now) == day)
        #expect(ChamberGuide.date(.wa, at: now) == "2026-12-21")
        #expect(ChamberGuide.date(.sa, at: now) == "2026-12-21")
        #expect(ChamberGuide.date(.nt, at: now) == "2026-12-21")
    }

    @Test func filterOutCommittees() throws {
        let federal = Data(#"{"SelectedDate":"2026-12-22","Events":[{"DetailedType":"House Sitting","DateTimeFrom":"2026-12-22"},{"DetailedType":"Senate Committee","DateTimeFrom":"2026-12-22"},{"DetailedType":"Senate Sitting","DateTimeFrom":"2026-12-23"}]}"#.utf8)
        let report = try ChamberGuide.federal(federal, day: day)
        #expect(report[.house] == .today)
        #expect(report[.senate] == .unscheduled)
        let sa = Data(#"[{"date":"2026-12-22","eventType":{"title":"Sitting Day - Legislative Council Only"}}]"#.utf8)
        let south = try ChamberGuide.southAustralia(sa, day: day)
        #expect(south[.assembly] == .unscheduled)
        #expect(south[.council] == .today)
        let nt = #"<a href="?SQ_CALENDAR_DATE=2026-12-21">21</a><span>Estimates Hearings</span></td>"#
        #expect(ChamberGuide.page(nt, place: .nt, at: now)[.assembly] == .unscheduled)
        #expect(ChamberGuide.page(nt.replacingOccurrences(of: "Estimates Hearings", with: "House meeting dates"),
                                  place: .nt, at: now)[.assembly] == .today)
    }

    @Test func holdingScreens() {
        let player = #"<playr date="2026-12-22T00:00:00" :live-stream="true" :stream-disabled="false">"#
        #expect(ChamberGuide.victoria(player, day: day, minutes: Data(#"{"feedItems":null}"#.utf8)) == .today)
        let minutes = Data(#"{"feedItems":[{"text":"Questions"}]}"#.utf8)
        #expect(ChamberGuide.victoria(player, day: day, minutes: minutes) == .live)
        #expect(ChamberGuide.victoria(player, day: "2026-12-23", minutes: minutes) != .live)
        let ended = Data(#"{"feedItems":[{"text":"The house adjourned at 4pm"}]}"#.utf8)
        #expect(ChamberGuide.victoria(player, day: day, minutes: ended) == .offAir)
        let act = #"<div id="live_msg" data-msgid="clse"></div><div id="live_vid" style="display: none"><video></video>"#
        #expect(ChamberGuide.page(act, place: .act, at: now)[.assembly] == .offAir)
        #expect(ChamberGuide.page(act.replacingOccurrences(of: "none", with: "block"), place: .act, at: now)[.assembly] == .live)
    }

    @Test func activeLinksOnly() {
        let qld = "<h4>Assembly Live Broadcasts</h4>The assembly is not broadcasting at the moment.<h4>Committees Live Broadcasts</h4>Watch live"
        #expect(ChamberGuide.page(qld, place: .qld, at: now)[.assembly] == .offAir)
        let nsw = #"<a href="/webcasts/lc-webcast">Legislative Council</a>"#
        #expect(ChamberGuide.page(nsw, place: .nsw, at: now)[.council] == .live)
        #expect(ChamberGuide.page(nsw + "There are no active webcasts.", place: .nsw, at: now)[.council] == .offAir)
        let wa = "<h3>Legislative Council</h3>Watch Live<h6>Documents</h6><h3>Legislative Assembly</h3>The Legislative Assembly will next sit at 2pm"
        let report = ChamberGuide.page(wa, place: .wa, at: now)
        #expect(report[.council] == .live)
        #expect(report[.assembly] == .offAir)
        let tas = "<a>House of Assembly - Tuesday 22 December 2026 at 9:30am</a>"
        #expect(ChamberGuide.page(tas, place: .tas, at: now)[.assembly] == .today)
        #expect(ChamberGuide.page("Unavailable", place: .nsw, at: now).isEmpty)
    }

    @Test func expiryAndIdentity() {
        let stream = ChamberBroadcast.Stream(place: .federal, chamber: .house, video: "abc12345678", embed: true)
        let bad = ChamberBroadcast.Stream(place: .federal, chamber: .house, video: "abc12345#'? ", embed: true)
        let snapshot = ChamberBroadcast.Snapshot(checked: now, streams: [stream, bad])
        #expect(snapshot.current(at: now).count == 1)
        #expect(snapshot.current(at: now.addingTimeInterval(721)).isEmpty)
        #expect(snapshot.current(at: now.addingTimeInterval(-120)).isEmpty)
        #expect(Set(ChamberBroadcast.directory.map(\.place)) == Set(Jurisdiction.allCases))
        #expect(ChamberBroadcast.directory.allSatisfy { $0.url.scheme == "https" })
    }
}
