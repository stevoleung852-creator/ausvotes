import SwiftUI

/// How far a federal bill has got: introduced, through the house it started in, through the other house, and
/// into law. Worked out from the recorded votes the app has (both houses, last six months) and the Federal
/// Register of Legislation (Royal Assent). Parliament House's own bill pages can't be read automatically.
///
/// Many stages pass "on the voices" without a recorded vote, so a stage counts as reached when something later
/// shows it must have happened: a vote in the other house means the first house passed the bill; the first
/// house voting on the other house's amendments means the other house passed it; Royal Assent means all of it.
struct BillJourney {
    enum House: String { case representatives, senate
        var short: String { self == .senate ? "Senate" : "House" }
        var other: House { self == .senate ? .representatives : .senate }
    }
    let origin: House
    let passedOrigin: Bool
    let passedOther: Bool
    let assent: String?
    /// The house where a final vote on the bill failed, if one did (and it didn't become law).
    let defeatedIn: House?
    /// The second house changed the bill, so it went back to the first house to agree to the changes.
    var returnedWithAmendments = false

    var isLaw: Bool { assent != nil }
    /// Steps reached, 1 to 4 (introduced, passed the first house, passed the second, law).
    var reached: Int { isLaw ? 4 : 1 + (passedOrigin ? 1 : 0) + (passedOrigin && passedOther ? 1 : 0) }
    var stepLabels: [String] { ["Introduced", origin.short, origin.other.short, "Law"] }

    var status: String {
        if isLaw {
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
            let when = assent.flatMap { f.date(from: $0) }?.formatted(.dateTime.day().month(.abbreviated).year())
            return "Became law" + (when.map { " \($0)" } ?? "")
        }
        if let d = defeatedIn { return "Voted down in the \(d.short)" }
        if returnedWithAmendments { return "Amended by the \(origin.other.short) · back in the \(origin.short)" }
        if passedOrigin && passedOther { return "Passed both houses · awaiting Royal Assent" }
        if passedOrigin { return "Passed the \(origin.short) · now in the \(origin.other.short)" }
        return "Before the \(origin.short)"
    }

    /// The journey of a vote's first bill, or nil when it isn't a federal bill (state bills have no ids).
    static func of(_ vote: PolicyVote, in all: [PolicyVote]) -> BillJourney? {
        guard let bill = vote.bills?.first else { return nil }
        return of(bill, in: all)
    }

    static func of(_ bill: VoteBill, in all: [PolicyVote]) -> BillJourney? {
        // Parliament House ids: "r…" bills start in the House of Representatives, "s…" in the Senate.
        let origin: House
        switch bill.id.first {
        case "r": origin = .representatives
        case "s": origin = .senate
        default: return nil
        }
        let name = bill.title.lowercased()
        // Votes on this bill: tagged with its id, or (Senate votes, which aren't tagged) naming it.
        let votes = all.filter { v in
            (v.bills ?? []).contains { $0.id == bill.id } || (!name.isEmpty && v.title.lowercased().contains(name))
        }
        let inOrigin = votes.filter { $0.house == origin.rawValue }
        let inOther = votes.filter { $0.house == origin.other.rawValue }
        let finalPassed = { (v: PolicyVote) in v.voteKind == .thirdReading && v.passed }
        // The first house voting on the other house's amendments or message: the other house has passed it.
        let otherWord = origin == .representatives ? "senate" : "house"
        let onAmendments = inOrigin.filter { v in
            let t = v.title.lowercased()
            return t.contains("\(otherWord) amendments") || t.contains("\(otherWord) message")
                || (origin == .senate && t.contains("amendments of the house"))
        }
        let returned = !onAmendments.isEmpty
        // A vote on the other house's amendments that passed: the first house agreed, so both have passed it.
        // (Failed votes there are often motions to change them, so they don't settle it.)
        let agreed = onAmendments.contains { $0.passed && $0.voteKind != .procedure }
        let passedOrigin = bill.isLaw || !inOther.isEmpty || returned || inOrigin.contains(where: finalPassed)
        let passedOther = bill.isLaw || returned || inOther.contains(where: finalPassed)
        let failedFinal = votes.first { $0.voteKind == .thirdReading && !$0.passed }
        return BillJourney(origin: origin, passedOrigin: passedOrigin, passedOther: passedOther,
                           assent: bill.assent,
                           defeatedIn: bill.isLaw ? nil : failedFinal.flatMap { House(rawValue: $0.house) },
                           returnedWithAmendments: returned && !agreed && !bill.isLaw)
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
                ForEach(0..<4, id: \.self) { i in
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
                    .overlay(alignment: i == 0 ? .topLeading : i == 3 ? .topTrailing : .top) {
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
