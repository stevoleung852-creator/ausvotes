import SwiftUI

// Plain-language reasons for a live seat that isn't called yet ("In doubt" or "Too close").

extension Seat {
    /// Short name of the electoral commission counting this seat, for explanations ("the VEC is counting…").
    var commission: String { counter ?? Seat.commission(region: region) }

    static func commission(region: String?) -> String {
        switch region?.uppercased() {
        case "NSW": "NSWEC"
        case "VIC": "VEC"
        case "QLD": "ECQ"
        case "ACT": "Elections ACT"
        case "WA": "WAEC"
        case "TAS": "TEC"
        case "SA": "ECSA"
        default: "electoral commission"
        }
    }

    /// No two-candidate count published yet (early on election night in NSW): only first preferences.
    var awaitingPreferences: Bool { tcp.isEmpty && isTooClose }

    /// The commission's two-candidate count isn't between the top two on first preferences.
    var tcpIsWrongPair: Bool {
        preferencesDistributed != true && tcp.count == 2 && candidates.count >= 2
            && Set(tcp.map(\.name)) != Set(candidates.prefix(2).map(\.name))
    }
}

private func pctText(_ v: Double) -> String { String(format: "%.1f%%", v) }
private func who(_ c: Candidate) -> String { "\(c.name) (\(c.party.name))" }
private func share(_ c: Candidate) -> String { "\(pctText(c.pct)) (\(c.votes.formatted()) votes)" }

/// Seat page: why this seat isn't called, what the numbers say, and what happens next.
struct SeatStatusExplainer: View {
    let seat: Seat

    var body: some View {
        if seat.isInDoubt || seat.isTooClose {
            VStack(alignment: .leading, spacing: 10) {
                Label(seat.isInDoubt ? "In doubt" : "Too close to call",
                      systemImage: seat.isInDoubt ? "questionmark.circle.fill" : "equal.circle.fill")
                    .font(.title3.bold())
                Text(reason).font(.subheadline.weight(.semibold))
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(points, id: \.self) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•")
                            Text(p)
                        }
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("What happens next").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(next).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var top2: [Candidate] { Array(seat.candidates.prefix(2)) }
    private var vec: String { seat.commission }

    private var reason: String {
        if seat.awaitingPreferences {
            return "The \(vec) hasn't published a preference count for this seat yet, and nobody has more than half the first-preference votes."
        }
        if seat.isTCPPending { return "The \(vec) is redoing its preference count between a new pair of candidates." }
        if seat.tcp.count >= 3 { return "A three-way contest: the \(vec) is counting preferences between three candidates." }
        if seat.isInDoubt { return "The \(vec) is counting preferences between the wrong two candidates." }
        if seat.tcpIsWrongPair, top2.count == 2 {
            let gap = top2[0].pct - top2[1].pct
            return "The \(vec) is counting preferences between a different pair, and the top two on first preferences are only \(String(format: "%.1f", gap)) points apart."
        }
        return "Less than a point separates the top two after preferences."
    }

    private var points: [String] {
        var out: [String] = []
        let pair = seat.tcp.map { $0.party.name }.joined(separator: " v ")
        if seat.awaitingPreferences, top2.count == 2 {
            out.append("Top two on first preferences: \(who(top2[0])) \(share(top2[0])) and \(who(top2[1])) \(share(top2[1])).")
        } else if seat.tcp.count >= 3 {
            out.append("The three-candidate count so far: " + seat.tcp.map { "\(who($0)) \(pctText($0.pct))" }.joined(separator: ", ") + ".")
            out.append("Whoever finishes third is knocked out, and their voters' preferences decide between the other two, so a lead here can disappear.")
        } else if seat.isTCPPending {
            if top2.count == 2 {
                out.append("Top two on first preferences: \(who(top2[0])) \(share(top2[0])) and \(who(top2[1])) \(share(top2[1])).")
            }
            if seat.tcp.count == 2 {
                out.append("The \(vec) now expects \(who(seat.tcp[0])) and \(who(seat.tcp[1])) to be the final two, and has set that count back to zero while it rechecks the votes.")
            }
            let rest = seat.candidates.dropFirst(2).prefix(2).map { "\($0.party.name) \(pctText($0.pct))" }
            if !rest.isEmpty {
                out.append("Preferences from the other candidates (\(rest.joined(separator: ", ")) and others) will decide it.")
            }
        } else if seat.isInDoubt || seat.tcpIsWrongPair {
            if top2.count == 2 {
                out.append("Top two on first preferences: \(who(top2[0])) \(share(top2[0])) and \(who(top2[1])) \(share(top2[1])).")
            }
            if !pair.isEmpty {
                out.append("Before polling day the \(vec) expected \(pair) to be the final two, so its preference count can't show who's really ahead.")
            }
            let rest = seat.candidates.dropFirst(2).prefix(2).map { "\($0.party.name) \(pctText($0.pct))" }
            if !rest.isEmpty {
                out.append("Preferences from the other candidates (\(rest.joined(separator: ", ")) and others) will decide it.")
            }
        } else if seat.tcp.count == 2 {
            let a = seat.tcp[0], b = seat.tcp[1]
            out.append("\(who(a)) leads \(who(b)) by \((a.votes - b.votes).formatted()) votes, \(pctText(a.pct)) to \(pctText(b.pct)).")
        }
        if let enrolled = seat.enrolled, let total = seat.totalVotes, enrolled > total {
            let left = enrolled - total
            out.append("\(total.formatted()) of \(enrolled.formatted()) enrolled voters counted (\(pctText(100 * Double(total) / Double(enrolled)))). "
                       + "Up to \(left.formatted()) more votes could still come in from postal, early, absent and provisional votes.")
            if let gap = gapVotes, gap < left {
                out.append(seat.tcp.count >= 3
                    ? "That's more than the \(gap.formatted())-vote gap between the top two on first preferences, so the order can still change."
                    : "That's more than the \(gap.formatted())-vote gap between the top two, so the order can still change.")
            }
        } else if let c = seat.counted {
            out.append("About \(Int(c.rounded()))% of enrolled voters have been counted so far.")
        }
        return out
    }

    /// Votes between the two candidates who matter: first preferences when the \(vec) is counting the
    /// wrong pair, otherwise its two-candidate count.
    private var gapVotes: Int? {
        if seat.isInDoubt || seat.tcpIsWrongPair || seat.isTCPPending || seat.tcp.count >= 3 {
            return top2.count == 2 ? top2[0].votes - top2[1].votes : nil
        }
        return seat.tcp.count == 2 ? seat.tcp[0].votes - seat.tcp[1].votes : nil
    }

    private var next: String {
        if seat.awaitingPreferences {
            return "We'll show a leader once the \(vec) starts counting preferences between the top two, or someone passes 50% of first preferences."
        }
        if seat.tcp.count >= 3 {
            return "The \(vec) will finish counting and then distribute preferences to decide the seat. We'll show a leader once a two-way count is clear."
        }
        if seat.isTCPPending {
            return "Preference totals will appear as the \(vec) rechecks the votes, usually over the next few days. We'll show a leader once they do."
        }
        if seat.isInDoubt || seat.tcpIsWrongPair {
            return "As counting goes on, the \(vec) redoes the preference count between the real top two. We'll show a leader once it does."
        }
        return "Postal, early and absentee votes are still being counted and could change the lead."
    }
}

/// Map legend: tap "In doubt" or "Too close" for what it means.
struct SeatStatusLegendItem: View {
    let title: String
    let count: Int
    let color: Color
    let explanation: String
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 12, height: 12)
                Text("\(title) \(count)").font(.caption.weight(.medium))
                Image(systemName: "info.circle").font(.caption2)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Explains what \(title) means")
        .popover(isPresented: $showing) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline).foregroundStyle(Color.primary)
                Text(explanation).font(.subheadline).foregroundStyle(Color.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(idealWidth: 320)
            .padding()
            .presentationCompactAdaptation(.popover)
        }
    }

    static func inDoubtText(_ commission: String) -> String {
        "Before polling day the \(commission) picks the two candidates it expects to finish on top in each seat and counts preferences between them. In these seats the votes show a different top two, so that count can't say who's ahead. Tap a grey seat for its numbers."
    }
    static func tooCloseText(_ commission: String) -> String {
        "Less than a point separates the top two after preferences, or the top two are within 10 points on first preferences while the \(commission) is counting a different pair, or there's no preference count yet and nobody has half the first-preference votes. Tap a light grey seat for its numbers."
    }
}
