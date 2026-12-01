import SwiftUI

/// How far a bill has got: introduced, through the house it started in, through the other house (where there is
/// one), and into law. Worked out from the recorded votes the app has (last six months) and, federally, the
/// Federal Register of Legislation (Royal Assent), or for the states, their legislation registers (matched by the
/// Act's name). Parliament House's own bill pages can't be read automatically.
///
/// Many stages pass "on the voices" without a recorded vote, so a stage counts as reached when something later
/// shows it must have happened: a vote in the other house means the first house passed the bill; the first
/// house voting on the other house's amendments means the other house passed it; Royal Assent means all of it.
struct BillJourney {
    /// A house of parliament: its key in the vote data ("representatives", "senate", "assembly", "council")
    /// and its short name.
    struct House: Equatable {
        let key: String
        var short: String {
            switch key { case "senate": "Senate"; case "council": "Council"; case "assembly": "Assembly"; default: "House" }
        }
    }
    let origin: House
    /// The other house, or nil where the parliament has only one (Queensland, the ACT, the NT).
    let other: House?
    let passedOrigin: Bool
    let passedOther: Bool
    let assent: String?
    /// The assent date is when it was reported (NSW), so the bill became law on or before it.
    var assentApprox = false
    /// The house where a final vote on the bill failed, if one did (and it didn't become law).
    let defeatedIn: House?
    /// The second house changed the bill, so it went back to the first house to agree to the changes.
    var returnedWithAmendments = false
    /// State bills: no Royal Assent data, so "Law" is never confirmed for two houses (see status).
    var isState = false

    var isLaw: Bool { assent != nil }
    /// One house: passing it is the last step before assent, which follows as a formality.
    private var passedParliament: Bool { passedOrigin && (other == nil || passedOther) }
    var steps: Int { other == nil ? 3 : 4 }
    /// Steps reached (introduced, passed each house, law).
    var reached: Int {
        if isLaw { return steps }
        var n = 1 + (passedOrigin ? 1 : 0)
        if other != nil && passedOrigin && passedOther { n += 1 }
        return n
    }
    var stepLabels: [String] {
        other.map { ["Introduced", origin.short, $0.short, "Law"] } ?? ["Introduced", origin.short, "Law"]
    }

    var status: String {
        if isLaw {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
            let when = assent.flatMap { f.date(from: $0) }?.formatted(.dateTime.day().month(.abbreviated).year())
            return "Became law" + (when.map { assentApprox ? " by \($0)" : " \($0)" } ?? "")
        }
        if let d = defeatedIn { return "Voted down in the \(d.short)" }
        if let o = other, returnedWithAmendments { return "Amended by the \(o.short) · back in the \(origin.short)" }
        if passedParliament {
            return other == nil ? "Passed the \(origin.short) · awaiting assent" : "Passed both houses · awaiting assent"
        }
        if passedOrigin, let o = other { return "Passed the \(origin.short) · now in the \(o.short)" }
        return "Before the \(origin.short)"
    }

    /// The journey of the bill a vote was about, or nil when it wasn't about a bill.
    static func of(_ vote: PolicyVote, in all: [PolicyVote]) -> BillJourney? {
        if vote.isState { return stateBill(vote, in: all) }
        if let bill = vote.bills?.first { return of(bill, in: all) }
        return nil
    }

    /// The bill's name from a state vote's title: "Mount Pleasant Mine Bill 2026 — Third Reading" gives
    /// "Mount Pleasant Mine Bill 2026".
    static func stateBillName(_ title: String) -> String? {
        let name = title.components(separatedBy: " — ").first?.trimmingCharacters(in: .whitespaces) ?? ""
        guard name.range(of: #"\bBill\b"#, options: .regularExpression) != nil, !name.hasPrefix("Motion") else { return nil }
        return name
    }

    /// State bills have no ids, so their votes are matched by name. Most bills start in the lower house; one
    /// counts as starting in the upper house only when its upper house votes came first and it later reached the
    /// lower house.
    static func stateBill(_ vote: PolicyVote, in all: [PolicyVote]) -> BillJourney? {
        guard let name = stateBillName(vote.title) else { return nil }
        let votes = all.filter { $0.source == vote.source && stateBillName($0.title) == name }
        let twoHouses = !["qld", "act", "nt"].contains(vote.source ?? "")
        let lower = House(key: "assembly"), upper = House(key: "council")
        let firstLower = votes.filter { $0.house == "assembly" }.map(\.date).min()
        let firstUpper = votes.filter { $0.house == "council" }.map(\.date).min()
        let startsUpper = twoHouses && firstUpper != nil && firstLower != nil && firstUpper! < firstLower!
        let origin = startsUpper ? upper : lower
        let other: House? = twoHouses ? (startsUpper ? lower : upper) : nil
        // Royal Assent from the state's legislation register, matched to the bill when the data was built.
        let act = votes.lazy.compactMap { $0.bills?.first(where: \.isLaw) }.first
        var j = journey(votes: votes, origin: origin, other: other, assent: act?.assent, isState: true)
        j.assentApprox = act?.approx == true
        return j
    }

    static func of(_ bill: VoteBill, in all: [PolicyVote]) -> BillJourney? {
        // Parliament House ids: "r…" bills start in the House of Representatives, "s…" in the Senate.
        let origin: House, other: House
        switch bill.id.first {
        case "r": origin = House(key: "representatives"); other = House(key: "senate")
        case "s": origin = House(key: "senate"); other = House(key: "representatives")
        default: return nil
        }
        let name = bill.title.lowercased()
        // Votes on this bill: tagged with its id, or (Senate votes, which aren't tagged) naming it.
        let votes = all.filter { v in
            (v.bills ?? []).contains { $0.id == bill.id } || (!name.isEmpty && v.title.lowercased().contains(name))
        }
        return journey(votes: votes, origin: origin, other: other, assent: bill.assent, isState: false)
    }

    private static func journey(votes: [PolicyVote], origin: House, other: House?, assent: String?, isState: Bool) -> BillJourney {
        let isLaw = assent != nil
        let inOrigin = votes.filter { $0.house == origin.key }
        let inOther = other.map { o in votes.filter { $0.house == o.key } } ?? []
        let finalPassed = { (v: PolicyVote) in v.voteKind == .thirdReading && v.passed }
        // The first house voting on the other house's amendments or message: the other house has passed it.
        let otherWords: [String] = {
            switch other?.key {
            case "senate": ["senate amendments", "senate message"]
            case "representatives": ["house amendments", "house message", "amendments of the house"]
            case "council": ["council amendments", "council's amendments", "message from the legislative council"]
            case "assembly": ["assembly amendments", "assembly's amendments", "message from the legislative assembly"]
            default: []
            }
        }()
        let onAmendments = inOrigin.filter { v in otherWords.contains { v.title.lowercased().contains($0) } }
        let returned = !onAmendments.isEmpty
        // A vote on the other house's amendments that passed: the first house agreed, so both have passed it.
        // (Failed votes there are often motions to change them, so they don't settle it.)
        let agreed = onAmendments.contains { $0.passed && $0.voteKind != .procedure }
        let passedOrigin = isLaw || !inOther.isEmpty || returned || inOrigin.contains(where: finalPassed)
        let passedOther = other != nil && (isLaw || returned || inOther.contains(where: finalPassed))
        let failedFinal = votes.first { $0.voteKind == .thirdReading && !$0.passed }
        let defeated = isLaw ? nil : failedFinal.flatMap { v in [origin, other].compactMap { $0 }.first { $0.key == v.house } }
        return BillJourney(origin: origin, other: other, passedOrigin: passedOrigin, passedOther: passedOther,
                           assent: assent, defeatedIn: defeated,
                           returnedWithAmendments: returned && !agreed && !isLaw, isState: isState)
    }
}

/// Four steps joined by a line, filled up to how far the bill has got, with its status underneath.
struct BillJourneyBar: View {
    let journey: BillJourney

    var body: some View {
        let reached = journey.reached
        let tint: Color = journey.defeatedIn != nil ? .red : journey.isLaw ? .green : .accentColor
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                ForEach(0..<journey.steps, id: \.self) { i in
                    if i > 0 {
                        Rectangle().fill(i < reached ? tint : Color.secondary.opacity(0.3)).frame(height: 2)
                    }
                    ZStack {
                        Circle().fill(i < reached ? tint : Color.secondary.opacity(0.3)).frame(width: 9, height: 9)
                        if journey.defeatedIn != nil && i == reached {
                            Image(systemName: "xmark").font(.system(size: 7, weight: .heavy)).foregroundStyle(.red)
                        }
                    }
                    // Each label sits under its own dot (the end ones line up with the ends of the bar).
                    .overlay(alignment: i == 0 ? .topLeading : i == journey.steps - 1 ? .topTrailing : .top) {
                        Text(journey.stepLabels[i]).font(.system(size: 9))
                            .foregroundStyle(i < reached ? .primary : .secondary)
                            .fixedSize()
                            .offset(y: 13)
                    }
                }
            }
            .padding(.bottom, 13)
            Text("Bill: \(journey.status)").font(.caption2.weight(.medium)).foregroundStyle(tint)
        }
        .frame(maxWidth: 280, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bill progress: \(journey.status)")
    }
}
