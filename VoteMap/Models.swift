import SwiftUI

enum Jurisdiction: String, Codable, CaseIterable, Identifiable {
    case federal, nsw, vic, qld, wa, sa, tas, act, nt
    var id: String { rawValue }
    var label: String {
        switch self {
        case .federal: "Federal"
        case .nsw: "New South Wales"
        case .vic: "Victoria"
        case .qld: "Queensland"
        case .wa: "Western Australia"
        case .sa: "South Australia"
        case .tas: "Tasmania"
        case .act: "ACT"
        case .nt: "Northern Territory"
        }
    }
    /// When the next election is held, as of late 2026. Fixed-term places have set dates;
    /// Federal and Tasmania don't, so they show the latest possible date instead.
    /// Sources: APH Parliamentary Library (federal), NSW Government (13 Mar 2027 move), Hawker Britton calendar.
    var nextElection: String {
        switch self {
        case .federal: "Next due by 23 Sep 2028"
        case .nsw: "Next election 13 Mar 2027"
        case .vic: "Next election 30 Nov 2030"
        case .qld: "Next election 28 Oct 2028"
        case .wa: "Next election 10 Mar 2029"
        case .sa: "Next election 16 Mar 2030"
        case .tas: "Next due by mid-2029 (no fixed date)"
        case .act: "Next election 21 Oct 2028"
        case .nt: "Next election 26 Aug 2028"
        }
    }

    /// Fixed election dates still to come, soonest first (Federal and Tasmania have no fixed date).
    static var upcoming: [(Jurisdiction, Date)] {
        let dates: [Jurisdiction: String] = [.nsw: "2027-03-13", .qld: "2028-10-28", .wa: "2029-03-10",
                                             .sa: "2030-03-16", .vic: "2030-11-30", .act: "2028-10-21", .nt: "2028-08-26"]
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "Australia/Sydney")
        return dates.compactMap { j, s in f.date(from: s).map { (j, $0) } }
            .filter { $0.1 >= Calendar.current.startOfDay(for: .now) }
            .sorted { $0.1 < $1.1 }
    }

    var shortLabel: String {
        switch self {
        case .federal: "Federal"
        default: rawValue.uppercased()
        }
    }
    var seatWord: String { self == .federal ? "division" : "district" }
}

struct ElectionInfo: Codable, Identifiable, Hashable {
    let id: String
    let jurisdiction: Jurisdiction
    let title: String
    let year: Int
    let date: String
    let boundarySet: String
    let seatCount: Int
    /// True while votes are still being counted (results are leads, not winners).
    let provisional: Bool?
    let updated: String?
    let counted: Double?
    var isProvisional: Bool { provisional == true }
}

struct Election: Codable {
    let id: String
    let jurisdiction: Jurisdiction
    let title: String
    let year: Int
    let date: String
    let boundarySet: String
    let seatCount: Int
    let summary: [PartyTotal]
    let seats: [Seat]
    let provisional: Bool?
    /// Electoral commission's "last updated" time for a live count.
    let updated: String?
    /// Average share of enrolled voters counted so far, for a live count.
    let counted: Double?
    var isProvisional: Bool { provisional == true }
}

extension Election {
    /// Live counts: how many of `party`'s seats the electoral commission has declared (members, for multi-member
    /// electorates). The rest of its seats are only leading.
    func declaredSeats(_ party: Party) -> Int {
        seats.filter { $0.declared == true }.reduce(0) { n, s in
            if let m = s.members { return n + m.filter { $0.party == party }.count }
            return n + (s.winner?.party == party ? 1 : 0)
        }
    }
    var declaredSeatCount: Int { seats.filter { $0.declared == true }.count }
    var allVictoriaSeatsCalled: Bool {
        id == "vic-2026" && seatCount == 88 && summary.reduce(0) { $0 + $1.seats } == seatCount
    }
    var coalitionSeats: Int {
        summary.filter { Party.coalitionMembers.contains($0.party) }.reduce(0) { $0 + $1.seats }
    }
    var majorityCaption: String {
        let needed = seatCount / 2 + 1
        if allVictoriaSeatsCalled, coalitionSeats >= needed {
            return "Coalition majority · \(coalitionSeats) of \(seatCount) seats · \(needed) needed"
        }
        return "\(needed) seats needed for a majority"
    }
    /// "Leading in the count · no seats declared yet", or how many are declared, for a live count.
    var leadingCaption: String {
        let d = declaredSeatCount
        if allVictoriaSeatsCalled { return "All \(seatCount) seats called · \(d) declared by the VEC" }
        if d == 0 { return "Seats leading in the count · none declared yet" }
        return "\(d) of \(seats.count) seats declared · the rest are leading"
    }
    /// The ABC's live results page for this election (its own projection), e.g. abc.net.au/news/elections/vic/2026/results.
    var abcResultsURL: URL? { URL(string: "https://www.abc.net.au/news/elections/\(jurisdiction.rawValue)/\(year)/results?sortBy=latest&filter=all&selectedRegion=all&selectedParty=all&partyWonBy=all&partyHeldBy=all") }
}

struct PartyTotal: Codable, Identifiable {
    let party: Party
    let votes: Int
    let pct: Double
    let seats: Int
    var id: Party { party }
}

struct Seat: Codable, Identifiable {
    let name: String
    let region: String
    let mapName: String
    /// Stable identity across renames (e.g. Batman and Cooper share "Cooper").
    let key: String
    let candidates: [Candidate]
    let tcp: [Candidate]
    let winner: Winner?
    /// Everyone elected, for multi-member electorates (Tasmania, ACT). Nil for single-member seats.
    let members: [Winner]?
    let formal: Int
    let margin: Double?
    /// Live counts only: share of enrolled voters counted, and whether the result is declared.
    let counted: Double?
    let declared: Bool?
    /// Live counts only: the commission's two-candidate count is between the wrong pair (its leader
    /// doesn't lead on first preferences either), so nobody is shown as ahead yet.
    var inDoubt: Bool? = nil
    var id: String { name }
    var isInDoubt: Bool { inDoubt == true }
    /// Live counts only: too close to call (under a point ahead, or a narrow first-preference lead when
    /// the two-candidate count is between the wrong pair). Nobody is shown as ahead.
    var tooClose: Bool? = nil
    var isTooClose: Bool { tooClose == true }
    /// Live counts only: the commission has picked a new pair for its two-candidate count and reset it to zero
    /// while it rechecks the votes. Shown as in doubt, with the pair it's now counting.
    var tcpPending: Bool? = nil
    var isTCPPending: Bool { tcpPending == true }
    /// Live counts only: enrolled voters and votes counted so far (formal and informal).
    var enrolled: Int? = nil
    var totalVotes: Int? = nil
    /// Who is counting it, when the region doesn't say ("AEC" for a federal live count; NSW/VIC regions are
    /// otherwise read as the state commission).
    var counter: String? = nil
    /// Live ACT counts only, before preferences are distributed: how many of the electorate's members are won on
    /// full quotas of first preferences. The rest of `members` is projected from the largest remainders.
    var quotaSeats: Int? = nil
    /// The VEC's preference distribution supersedes its indicative two-candidate count.
    var preferencesDistributed: Bool? = nil
    /// Used only while the VEC has withheld the Ripon preference count.
    var abcProjection: Bool? = nil
    /// Ahead in a count that isn't finished: show "leading" rather than "won".
    var isLeadOnly: Bool { declared == false }

    /// First-preference share for one party (or the Coalition parties combined).
    func share(of party: Party) -> Double {
        let set = party == .coalition ? Party.coalitionMembers : [party]
        return candidates.filter { set.contains($0.party) }.reduce(0) { $0 + $1.pct }
    }
}

struct Candidate: Codable, Identifiable {
    let name: String
    let party: Party
    let partyName: String
    let votes: Int
    let pct: Double
    let swing: Double?
    let elected: Bool?
    var id: String { name + partyName }
}

struct Winner: Codable {
    let name: String
    let party: Party
    let partyName: String
}

enum Party: String, Codable, CaseIterable, Identifiable {
    case ALP, LIB, LNP, NAT, CLP, GRN, IND, ONP, KAP, UAP, CA, SFF, JLN, OTH
    /// Virtual party used for "Coalition" comparisons (Liberal + LNP + Nationals + CLP).
    case coalition = "COAL"

    var id: String { rawValue }
    static let coalitionMembers: Set<Party> = [.LIB, .LNP, .NAT, .CLP]

    var name: String {
        switch self {
        case .ALP: "Labor"
        case .LIB: "Liberal"
        case .LNP: "Liberal National"
        case .NAT: "Nationals"
        case .CLP: "Country Liberal"
        case .GRN: "Greens"
        case .IND: "Independent"
        case .ONP: "One Nation"
        case .KAP: "Katter's Australian"
        case .UAP: "United Australia"
        case .CA: "Centre Alliance"
        case .SFF: "Shooters, Fishers & Farmers"
        case .JLN: "Jacqui Lambie Network"
        case .OTH: "Other"
        case .coalition: "Coalition"
        }
    }

    /// Official party website. Each address was checked by loading it (Nov 2026); nil where none was found.
    var website: URL? {
        let s: String? = switch self {
        case .ALP: "https://www.alp.org.au"
        case .LIB: "https://www.liberal.org.au"
        case .NAT: "https://www.nationals.org.au"
        case .LNP: "https://lnp.org.au"
        case .CLP: "https://clp.org.au"
        case .GRN: "https://greens.org.au"
        case .ONP: "https://www.onenation.org.au"
        case .KAP: "https://kattersaustralianparty.org.au"
        case .UAP: "https://www.unitedaustraliaparty.org.au"
        case .SFF: "https://www.shootersfishersandfarmers.org.au"
        case .JLN: "https://lambienetwork.com.au"
        case .CA, .IND, .OTH, .coalition: nil
        }
        return s.flatMap(URL.init(string:))
    }

    /// The party's own policies page, where it has an obvious one.
    var policiesPage: URL? {
        let s: String? = switch self {
        case .ALP: "https://www.alp.org.au/policies"
        case .LIB: "https://www.liberal.org.au/our-plan"
        case .NAT: "https://www.nationals.org.au/plan"
        case .GRN: "https://greens.org.au/policies"
        default: nil
        }
        return s.flatMap(URL.init(string:))
    }

    /// Compact name for tight spaces (chips, small labels).
    var shortName: String {
        switch self {
        case .LNP: "LNP"
        case .IND: "Ind."
        case .ONP: "One Nation"
        case .KAP: "KAP"
        case .UAP: "UAP"
        case .CA: "Centre All."
        case .SFF: "SFF"
        case .JLN: "Lambie"
        case .CLP: "CLP"
        default: name
        }
    }

    var color: Color {
        switch self {
        case .ALP: Color(hex: 0xDE3533)
        case .LIB: Color(hex: 0x1C4F9C)
        case .LNP: Color(hex: 0x3C7DD9)
        case .NAT: Color(hex: 0x00704A)
        case .CLP: Color(hex: 0xF08A24)
        case .GRN: Color(hex: 0x10A84E)
        case .IND: Color(hex: 0x1FA9A0)
        case .ONP: Color(hex: 0xF36C21)
        case .KAP: Color(hex: 0x8B1A1A)
        case .UAP: Color(hex: 0xE5B800)
        case .CA: Color(hex: 0xFF7A00)
        case .SFF: Color(hex: 0x8A6D3B)
        case .JLN: Color(hex: 0x6B3FA0)
        case .OTH: Color(hex: 0x9A9AA0)
        case .coalition: Color(hex: 0x1C4F9C)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255)
    }
}
