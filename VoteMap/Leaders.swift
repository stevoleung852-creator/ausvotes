import SwiftUI

// MARK: - Data (built by tools/fetch_leaders.py from Wikidata)

/// A premier, chief minister or prime minister and their time in office.
struct Leader: Codable, Identifiable, Hashable {
    let name: String
    let party: Party
    let partyName: String
    let start: String
    /// Empty for whoever is in office now.
    let end: String
    var id: String { name + start }
    var isCurrent: Bool { end.isEmpty }

    /// "2023–now", "2011–2014", "2013" (one calendar year).
    var years: String {
        let a = String(start.prefix(4))
        guard !end.isEmpty else { return "\(a)–now" }
        let b = String(end.prefix(4))
        return a == b ? a : "\(a)–\(b)"
    }

    /// "since March 2023" / "March 2011 – December 2014".
    var span: String {
        isCurrent ? "since \(Self.month(start))" : "\(Self.month(start)) – \(Self.month(end))"
    }

    /// Time in office, e.g. "3 years 8 months".
    var length: String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
        guard let a = f.date(from: start) else { return "" }
        let b = end.isEmpty ? Date.now : (f.date(from: end) ?? .now)
        let c = Calendar.current.dateComponents([.year, .month], from: a, to: b)
        let y = c.year ?? 0, m = c.month ?? 0
        let parts = [y > 0 ? "\(y) year\(y == 1 ? "" : "s")" : nil, m > 0 ? "\(m) month\(m == 1 ? "" : "s")" : nil]
        return parts.compactMap { $0 }.joined(separator: " ").ifEmpty("under a month")
    }

    /// Party as people say it ("Labor", "Liberal", "Liberal National").
    var partyLabel: String { party == .OTH ? partyName : party.name }

    private static func month(_ iso: String) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
        guard let d = f.date(from: iso) else { return iso }
        return d.formatted(.dateTime.month(.wide).year())
    }
}

private extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}

extension Jurisdiction {
    /// "Prime minister", "Premier" or "Chief minister".
    var leaderTitle: String {
        switch self {
        case .federal: "Prime minister"
        case .act, .nt: "Chief minister"
        default: "Premier"
        }
    }
    var leaderTitlePlural: String {
        switch self {
        case .federal: "Prime ministers"
        case .act, .nt: "Chief ministers"
        default: "Premiers"
        }
    }
}

// MARK: - Views

/// "Premier: Chris Minns (Labor), since March 2023".
struct CurrentLeaderRow: View {
    let jurisdiction: Jurisdiction
    let leader: Leader

    var body: some View {
        HStack(spacing: 12) {
            MemberAvatar(name: leader.name, party: leader.party, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(jurisdiction.leaderTitle).font(.caption).foregroundStyle(.secondary)
                Text(leader.name).font(.headline)
                Text("\(leader.partyLabel) · \(leader.span)").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PartyChip(party: leader.party, label: leader.party == .OTH ? leader.partyName : leader.party.shortName)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Everyone who has led a jurisdiction since 2005: a coloured timeline, then each leader, newest first.
struct LeadersSection: View {
    let jurisdiction: Jurisdiction
    let leaders: [Leader]

    var body: some View {
        if !leaders.isEmpty {
            Section {
                LeaderTimeline(leaders: leaders)
                    .padding(.vertical, 6)
                ForEach(leaders.reversed()) { l in
                    HStack(spacing: 12) {
                        RoundedRectangle(cornerRadius: 2).fill(l.party.color).frame(width: 4, height: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(l.name).font(.subheadline.weight(.semibold))
                                if l.isCurrent {
                                    Text("NOW").font(.caption2.weight(.bold))
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(l.party.color, in: .capsule).foregroundStyle(.white)
                                }
                            }
                            Text("\(l.partyLabel) · \(l.span)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(l.length).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .multilineTextAlignment(.trailing)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("\(jurisdiction.leaderTitlePlural) since 2005")
            } footer: {
                Text("From Wikidata. A leader who took over mid-term, without an election, is listed from the day they were sworn in.")
            }
        }
    }
}

/// One bar across the years since 2005, a block per leader in their party's colour.
private struct LeaderTimeline: View {
    let leaders: [Leader]

    private static let from: Date = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.date(from: "2005-01-01")!
    }()
    private func date(_ s: String) -> Date {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
        return s.isEmpty ? .now : (f.date(from: s) ?? .now)
    }

    var body: some View {
        let total = Date.now.timeIntervalSince(Self.from)
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    ForEach(leaders) { l in
                        let s = max(date(l.start), Self.from), e = date(l.end)
                        let x = geo.size.width * s.timeIntervalSince(Self.from) / total
                        let w = max(1, geo.size.width * e.timeIntervalSince(s) / total)
                        Rectangle().fill(l.party.color.opacity(l.isCurrent ? 1 : 0.8))
                            .frame(width: w - 1)
                            .offset(x: x)
                    }
                }
            }
            .frame(height: 14)
            .clipShape(.capsule)
            HStack {
                Text("2005"); Spacer(); Text("2015"); Spacer(); Text("Now")
            }
            .font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityLabel(leaders.map { "\($0.name), \($0.years)" }.joined(separator: "; "))
    }
}
