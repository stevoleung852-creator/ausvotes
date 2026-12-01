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

extension Array where Element == Leader {
    /// Who led the government formed after an election ("7 Sep 2013"): in office a month later, so a new
    /// leader sworn in after the count is counted; for a count still under way, whoever is in office now.
    func after(election id: String, date: String, provisional: Bool) -> Leader? {
        let f = DateFormatter(); f.dateFormat = "d MMM yyyy"; f.locale = Locale(identifier: "en_AU")
        let iso = DateFormatter(); iso.dateFormat = "yyyy-MM-dd"; iso.locale = Locale(identifier: "en_AU")
        // State results only record the year: use the polling day.
        let day = f.date(from: date) ?? Self.pollingDays[id].flatMap(iso.date(from:))
        guard !provisional, let d = day else { return last { $0.isCurrent } ?? last }
        let target = iso.string(from: Swift.min(d.addingTimeInterval(30 * 86_400), .now))
        return last { $0.start <= target && ($0.end.isEmpty || $0.end > target) }
    }

    /// Polling days of state and territory elections (electoral commissions).
    static let pollingDays: [String: String] = [
        "nsw-2007": "2007-03-24", "nsw-2011": "2011-03-26", "nsw-2015": "2015-03-28", "nsw-2019": "2019-03-23", "nsw-2023": "2023-03-25",
        "vic-2006": "2006-11-25", "vic-2010": "2010-11-27", "vic-2014": "2014-11-29", "vic-2018": "2018-11-24", "vic-2022": "2022-11-26",
        "qld-2009": "2009-03-21", "qld-2012": "2012-03-24", "qld-2015": "2015-01-31", "qld-2017": "2017-11-25", "qld-2020": "2020-10-31", "qld-2024": "2024-10-26",
        "wa-2008": "2008-09-06", "wa-2013": "2013-03-09", "wa-2017": "2017-03-11", "wa-2021": "2021-03-13", "wa-2025": "2025-03-08",
        "sa-2010": "2010-03-20", "sa-2014": "2014-03-15", "sa-2018": "2018-03-17", "sa-2022": "2022-03-19", "sa-2026": "2026-03-21",
        "tas-2010": "2010-03-20", "tas-2014": "2014-03-15", "tas-2018": "2018-03-03", "tas-2021": "2021-05-01", "tas-2024": "2024-03-23", "tas-2025": "2025-07-19",
        "act-2008": "2008-10-18", "act-2012": "2012-10-20", "act-2016": "2016-10-15", "act-2020": "2020-10-17", "act-2024": "2024-10-19",
        "nt-2008": "2008-08-09", "nt-2012": "2012-08-25", "nt-2016": "2016-08-27", "nt-2020": "2020-08-22", "nt-2024": "2024-08-24",
    ]
}

// MARK: - Views

/// "Premier: Chris Minns (Labor), since March 2023".
struct CurrentLeaderRow: View {
    let jurisdiction: Jurisdiction
    let leader: Leader
    /// "after the 2013 election", or nil for whoever is in office now.
    var context: String? = nil
    /// Whoever leads now, when it's someone else (shown underneath).
    var now: Leader? = nil

    var body: some View {
        HStack(spacing: 12) {
            MemberAvatar(name: leader.name, party: leader.party, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.map { "\(jurisdiction.leaderTitle) \($0)" } ?? jurisdiction.leaderTitle)
                    .font(.caption).foregroundStyle(.secondary)
                Text(leader.name).font(.headline)
                Text("\(leader.partyLabel) · \(leader.span)").font(.caption).foregroundStyle(.secondary)
                if let now, now != leader {
                    Text("Now: \(now.name) (\(now.partyLabel))").font(.caption2).foregroundStyle(.secondary)
                }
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
                        MemberAvatar(name: l.name, party: l.party, size: 40)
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
                Text("From Wikidata; photos from Wikimedia Commons. A leader who took over mid-term, without an election, is listed from the day they were sworn in.")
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
                    // The current leader is drawn last with a minimum width, so a leader only weeks into the job
                    // still shows as a visible block at the "Now" end instead of a sliver hidden by the rounded end.
                    ForEach(leaders.filter { !$0.isCurrent } + leaders.filter(\.isCurrent)) { l in
                        let s = max(date(l.start), Self.from), e = date(l.end)
                        let minW: CGFloat = l.isCurrent ? 14 : 1
                        let w = max(minW, geo.size.width * e.timeIntervalSince(s) / total)
                        let x = min(geo.size.width * s.timeIntervalSince(Self.from) / total, geo.size.width - w)
                        Rectangle().fill(l.party.color.opacity(l.isCurrent ? 1 : 0.8))
                            .frame(width: l.isCurrent ? w : w - 1)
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
