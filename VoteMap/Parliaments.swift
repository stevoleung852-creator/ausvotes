import SwiftUI

// The Policies tab starts with a tile for every parliament, each with a half-circle chart of its lower house.
// Tapping one opens that parliament's votes and policies.

/// Who holds the seats in one parliament's lower house, from its latest election.
struct ParliamentSeats: Identifiable {
    let jurisdiction: Jurisdiction
    let election: Election
    let previous: Election?
    /// Party of whoever leads the government now.
    let government: Party?
    /// The upper house now (nil for Queensland, the ACT and the NT, which have none).
    var upper: UpperHouse? = nil
    var id: Jurisdiction { jurisdiction }

    struct Row: Identifiable {
        let party: Party
        let seats: Int
        let change: Int?
        var id: Party { party }
    }

    var total: Int { election.seatCount }
    var majority: Int { total / 2 + 1 }
    var isCounting: Bool { election.isProvisional }

    /// Parties with seats, most seats first, with the change since the election before.
    var rows: [Row] {
        election.summary.filter { $0.seats > 0 }.sorted { $0.seats > $1.seats }.map { t in
            Row(party: t.party, seats: t.seats,
                change: previous.map { p in t.seats - (p.summary.first { $0.party == t.party }?.seats ?? 0) })
        }
    }
    /// Seats nobody has won yet (still counting).
    var uncalled: Int { max(0, total - election.summary.reduce(0) { $0 + $1.seats }) }

    /// One colour per seat, left to right: Labor, Greens, crossbench, seats not called yet, then the Coalition.
    var seatColors: [Color] {
        let order: [Party] = [.ALP, .GRN, .IND, .JLN, .KAP, .CA, .SFF, .ONP, .UAP, .OTH, .CLP, .NAT, .LNP, .LIB]
        let rank = { (p: Party) in order.firstIndex(of: p) ?? 9 }
        let won = election.summary.filter { $0.seats > 0 }.sorted { rank($0.party) < rank($1.party) }
        var colors: [Color] = []
        for t in won where rank(t.party) < rank(.CLP) { colors += Array(repeating: t.party.color, count: t.seats) }
        colors += Array(repeating: Hemicycle.uncalledColor, count: uncalled)
        for t in won where rank(t.party) >= rank(.CLP) { colors += Array(repeating: t.party.color, count: t.seats) }
        return Array(colors.prefix(total))
    }

    /// The chamber that decides who governs.
    var houseName: String {
        switch jurisdiction {
        case .federal: "House of Representatives"
        case .sa, .tas: "House of Assembly"
        default: "Legislative Assembly"
        }
    }

    /// What the app can show for this parliament's votes.
    var votesNote: (text: String, icon: String, available: Bool) {
        switch jurisdiction {
        case .federal: ("Votes and policies", "checklist", true)
        case .nsw, .vic, .qld, .sa, .tas, .act, .nt: ("Latest votes", "list.bullet.rectangle", true)
        default: ("Votes not available yet", "clock", false)
        }
    }

    @MainActor
    /// The parliament after one election: its seats, the election before it for the change, the government
    /// formed after it, and that election's upper house count where there is one.
    static func load(_ j: Jurisdiction, store: DataStore, electionID id: String) -> ParliamentSeats? {
        let list = store.elections(for: j)
        guard let i = list.firstIndex(where: { $0.id == id }) else { return nil }
        if i == list.count - 1 { return load(j, store: store) }
        guard let e = store.election(id) else { return nil }
        let info = list[i]
        let previous = i > 0 ? store.election(list[i - 1].id) : nil
        let leader = store.leaders(of: j).after(election: id, date: info.date, provisional: info.isProvisional)
        return ParliamentSeats(jurisdiction: j, election: e, previous: previous, government: leader?.party,
                               upper: j == .tas ? nil : store.councils[id].flatMap { $0.regions.isEmpty ? nil : $0 })
    }

    @MainActor
    static func load(_ j: Jurisdiction, store: DataStore) -> ParliamentSeats? {
        let list = store.elections(for: j)
        guard let latest = list.last, let e = store.election(latest.id) else { return nil }
        let previous = list.dropLast().last.flatMap { store.election($0.id) }
        let leader = store.leaders(of: j).last { $0.isCurrent }
        return ParliamentSeats(jurisdiction: j, election: e, previous: previous, government: leader?.party,
                               upper: store.currentCouncil(j))
    }
}

/// Seats drawn as dots in a half circle, like a parliament seen from above, with a dashed line where a
/// majority is reached.
struct Hemicycle: View {
    let colors: [Color]
    let majority: Int
    static let uncalledColor = Color(.systemGray4)

    var body: some View {
        Canvas { ctx, size in
            let (dots, rows, r) = Self.layout(count: colors.count)
            guard !dots.isEmpty else { return }
            let scale = min(size.width / (2 + 2 * r), size.height / (1 + 2 * r))
            let center = CGPoint(x: size.width / 2, y: (size.height - (1 + 2 * r) * scale) / 2 + (1 + r) * scale)
            func point(_ radius: Double, _ angle: Double) -> CGPoint {
                CGPoint(x: center.x + cos(angle) * radius * scale, y: center.y - sin(angle) * radius * scale)
            }
            for (i, d) in dots.enumerated() {
                let p = point(d.radius, d.angle), size = r * scale
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                         with: .color(colors[i]))
            }
            // Majority line: in each row, between the last seat before a majority and the first after it.
            guard majority > 0, majority < dots.count else { return }
            let gap = rows.count > 1 ? (rows[1] - rows[0]) / 2 : r * 1.5
            var line = Path()
            for (j, radius) in rows.enumerated() {
                let inRow = dots.enumerated().filter { abs($0.element.radius - radius) < 1e-9 }
                let left = inRow.filter { $0.offset < majority }.map(\.element.angle)
                let right = inRow.filter { $0.offset >= majority }.map(\.element.angle)
                let angle: Double
                switch (left.min(), right.max()) {
                case let (l?, rr?): angle = (l + rr) / 2
                case (nil, _): angle = .pi
                case (_, nil): angle = 0
                }
                let a = point(radius - gap, angle), b = point(radius + gap, angle)
                if j == 0 { line.move(to: a) } else { line.addLine(to: a) }
                line.addLine(to: b)
            }
            ctx.stroke(line, with: .color(.primary.opacity(0.75)),
                       style: StrokeStyle(lineWidth: max(1, scale * 0.012), lineCap: .round, dash: [3, 2.5]))
        }
        .aspectRatio(2, contentMode: .fit)
        .accessibilityHidden(true)
    }

    /// Dot centres (radius and angle, outer radius 1) sorted left to right, the row radii, and the dot size.
    static func layout(count n: Int) -> (dots: [(radius: Double, angle: Double)], rows: [Double], dot: Double) {
        guard n > 0 else { return ([], [], 0) }
        let inner = 0.38
        // Choose how many rows so that seats are as far apart along a row as the rows are from each other.
        var best: (rows: [Double], spacing: Double, score: Double)?
        for count in 1...16 {
            let radii = (0..<count).map { count == 1 ? 1.0 : inner + (1 - inner) * Double($0) / Double(count - 1) }
            let spacing = radii.reduce(0, +) * .pi / Double(n)
            let rowGap = (1 - inner) / Double(max(count - 1, 1))
            let score = abs(log(spacing / rowGap))
            if best == nil || score < best!.score { best = (radii, spacing, score) }
        }
        let (radii, spacing, _) = best!
        // Share the seats between rows by length, giving the leftovers to the rows that lost most to rounding.
        let exact = radii.map { $0 * .pi / spacing }
        var counts = exact.map { Int($0) }
        let order = exact.indices.sorted { exact[$0] - Double(counts[$0]) > exact[$1] - Double(counts[$1]) }
        var left = n - counts.reduce(0, +), k = 0
        while left > 0 { counts[order[k % order.count]] += 1; left -= 1; k += 1 }
        while counts.reduce(0, +) > n, let i = counts.indices.max(by: { counts[$0] < counts[$1] }) { counts[i] -= 1 }

        var dots: [(radius: Double, angle: Double)] = []
        for (radius, c) in zip(radii, counts) where c > 0 {
            for i in 0..<c {
                dots.append((radius, c == 1 ? .pi / 2 : .pi - Double(i) * .pi / Double(c - 1)))
            }
        }
        dots.sort { abs($0.angle - $1.angle) > 1e-9 ? $0.angle > $1.angle : $0.radius < $1.radius }
        let rowGap = radii.count > 1 ? (1 - inner) / Double(radii.count - 1) : spacing
        return (dots, radii, min(spacing, rowGap) * 0.42)
    }
}

/// One parliament on the Policies screen.
struct ParliamentTile: View {
    let seats: ParliamentSeats

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The parliament and who governs it.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(seats.jurisdiction.label).font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                if seats.isCounting {
                    Text("Counting").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.orange.opacity(0.15), in: .capsule)
                } else if let g = seats.government {
                    HStack(spacing: 5) {
                        Circle().fill(g.color).frame(width: 8, height: 8)
                        Text("\(g.shortName) government").font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                }
            }
            // Both houses side by side: the lower house (where government is formed) and the upper house.
            HStack(alignment: .top, spacing: 14) {
                HouseColumn(role: seats.upper == nil ? "One house" : "Lower house",
                            title: seats.jurisdiction == .federal ? "House of Reps" : seats.houseName,
                            total: seats.total, colors: seats.seatColors, majority: seats.majority,
                            rows: seats.rows.prefix(3).map { ($0.party.shortName, $0.party.color, $0.seats) },
                            pending: seats.uncalled > 0 ? ("Not called", seats.uncalled) : nil)
                if let u = seats.upper {
                    Divider()
                    HouseColumn(role: "Upper house", title: u.house, total: u.seats, colors: u.seatColors, majority: u.majority,
                                rows: u.makeup.prefix(3).map { (Self.short($0.party, $0.name), $0.color, $0.seats) },
                                pending: u.undecided > 0 ? ("Not decided", u.undecided) : nil)
                } else {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No upper house").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text("Laws pass with a vote of the \(seats.houseName) alone.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Divider()
            let note = seats.votesNote
            HStack {
                Label(note.text, systemImage: note.icon).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(note.available ? Color.accentColor : .secondary)
        }
        .padding(14)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    /// A short party name for a narrow column ("Lib/Nat" for the joint ticket).
    static func short(_ party: String, _ name: String) -> String {
        Party(rawValue: party)?.shortName ?? (party == "COAL" ? "Lib/Nat" : name)
    }

    private var accessibilityText: String {
        var parts = ["\(seats.jurisdiction.label) Parliament", "\(seats.total) seats"]
        if seats.isCounting { parts.append("votes still being counted") }
        else if let g = seats.government { parts.append("\(g.name) government") }
        parts += seats.rows.prefix(3).map { "\($0.party.name) \($0.seats)" }
        if let u = seats.upper {
            parts.append("\(u.house) \(u.seats) seats")
            parts += u.makeup.prefix(3).map { "\($0.name) \($0.seats)" }
        }
        parts.append(seats.votesNote.text)
        return parts.joined(separator: ", ")
    }
}

/// One house in a parliament tile: its name and size, a half-circle seat chart and the biggest parties.
private struct HouseColumn: View {
    /// "Lower house", "Upper house" or "One house", above the chamber's own name.
    let role: String
    let title: String
    let total: Int
    let colors: [Color]
    let majority: Int
    let rows: [(name: String, color: Color, seats: Int)]
    var pending: (label: String, seats: Int)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(role.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text("\(title) · \(total)").font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            Hemicycle(colors: colors, majority: majority)
                .allowsHitTesting(false)   // taps on the chart open the parliament, like the rest of the tile
                .padding(.vertical, 2)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(rows, id: \.name) { r in
                    line(r.name, r.color, r.seats)
                }
                if let pending { line(pending.label, Hemicycle.uncalledColor, pending.seats) }
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ name: String, _ color: Color, _ seats: Int) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(name).lineLimit(1)
            Spacer(minLength: 4)
            Text("\(seats)").monospacedDigit().fontWeight(.semibold)
        }
    }
}

// MARK: - Blocs (government, opposition, crossbench)

extension ParliamentSeats {
    struct Bloc {
        let name: String
        let color: Color
        let seats: Int
        /// How a combined total is made up ("Liberal 45 + Nationals 10"); empty for a single party.
        var breakdown = ""
        /// The same, abbreviated for narrow spaces ("Lib 45 + Nat 10").
        var breakdownShort = ""
    }

    /// The Coalition parties count together; everyone else on their own.
    private func members(_ p: Party) -> Set<Party> { Party.coalitionMembers.contains(p) ? Party.coalitionMembers : [p] }
    private func bloc(_ p: Party) -> Bloc {
        let set = members(p)
        let parts = election.summary.filter { set.contains($0.party) && $0.seats > 0 }.sorted { $0.seats > $1.seats }
        let name = set.count > 1 && parts.count > 1 ? "Coalition" : (parts.first?.party ?? p).shortName
        let short: [Party: String] = [.LIB: "Lib", .NAT: "Nat", .LNP: "LNP", .CLP: "CLP"]
        return Bloc(name: name, color: (parts.first?.party ?? p).color, seats: parts.reduce(0) { $0 + $1.seats },
                    breakdown: parts.count > 1 ? parts.map { "\($0.party.name) \($0.seats)" }.joined(separator: " + ") : "",
                    breakdownShort: parts.count > 1 ? parts.map { "\(short[$0.party] ?? $0.party.shortName) \($0.seats)" }.joined(separator: " + ") : "")
    }

    /// Whoever governs; while counting, whichever of Labor and the Coalition is ahead.
    var governmentBloc: Bloc {
        if isCounting || government == nil {
            let labor = bloc(.ALP), coalition = bloc(.LIB)
            return labor.seats >= coalition.seats ? labor : coalition
        }
        return bloc(government!)
    }
    /// The official opposition can be a third party. Keep independents separate.
    var oppositionBloc: Bloc {
        if election.id == "vic-2026", !isCounting { return bloc(.GRN) }
        let labor = bloc(.ALP), coalition = bloc(.LIB)
        let traditional = governmentBloc.name == labor.name ? coalition : labor
        guard !isCounting else { return traditional }
        let parties: [Party] = [.GRN, .ONP, .KAP, .JLN, .SFF]
        return parties.map(bloc).filter { $0.name != governmentBloc.name }
            .reduce(traditional) { $1.seats > $0.seats ? $1 : $0 }
    }
    var crossbench: Int { max(0, total - governmentBloc.seats - oppositionBloc.seats - uncalled) }
    var hasMajority: Bool { governmentBloc.seats >= majority }
}

// MARK: - Overview

/// A parliament at a glance: who governs, the seat chart, and every party's seats. Fills the right-hand
/// column on wide screens, or its own page on narrow ones.
struct ParliamentOverview: View {
    /// The parliament now (after its latest election).
    private let latest: ParliamentSeats
    /// An earlier election picked in the year strip (nil: the latest).
    @State private var pickedElection: String?
    /// What the page shows: the latest parliament, or the one after the picked election.
    private var seats: ParliamentSeats {
        pickedElection.flatMap { ParliamentSeats.load(latest.jurisdiction, store: store, electionID: $0) } ?? latest
    }
    private var isLatest: Bool { seats.election.id == latest.election.id }
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Off in the right-hand column, where the large heading already names the parliament.
    var showsTitle = true
    /// Opened on its own (from Home): also show the newest votes, so the page answers "who's in charge and
    /// what are they voting on" without another tap.
    var showsVotes = false
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app
    /// The width the headline numbers have, to choose between three cards and one.
    @State private var contentWidth: CGFloat = 0

    init(seats: ParliamentSeats, showsTitle: Bool = true, showsVotes: Bool = false) {
        latest = seats
        self.showsTitle = showsTitle
        self.showsVotes = showsVotes
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(seats.jurisdiction == .federal ? "Federal Parliament" : "\(seats.jurisdiction.label) Parliament")
                            .font(.title2.bold())
                        if seats.isCounting {
                            Text("Counting").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(.orange.opacity(0.15), in: .capsule)
                        }
                    }
                    Text("\(seats.houseName) · \(seats.total) seats · \(String(seats.election.year)) election")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if isLatest {
                    NavigationLink {
                        CurrentParliamentScreen(embedded: true, jurisdiction: seats.jurisdiction)
                    } label: {
                        Label("Current Parliament and changes", systemImage: "person.3.fill")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                metrics
                if showsVotes && isLatest && hasVotes { latestVotes }
                card {
                    VStack(spacing: 10) {
                        Hemicycle(colors: seats.seatColors, majority: seats.majority)
                            .frame(maxWidth: 520)
                        HStack(spacing: 6) {
                            Image(systemName: "line.diagonal").rotationEffect(.degrees(45)).font(.caption2)
                            Text("\(seats.majority) seats needed to govern alone")
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
                card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Seats by party").font(.headline)
                            Spacer()
                            if let p = seats.previous {
                                Text("Change since \(String(p.year))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        ForEach(seats.rows) { row in
                            PartySeatRow(name: row.party.name, color: row.party.color, seats: row.seats,
                                         total: seats.total, change: seats.previous == nil ? nil : row.change ?? 0)
                        }
                        if seats.uncalled > 0 {
                            PartySeatRow(name: "Not called yet", color: Hemicycle.uncalledColor, seats: seats.uncalled,
                                         total: seats.total, change: nil)
                        }
                    }
                }
                if let u = seats.upper { upperHouseCard(u) }
                AskAIRow(prompt: askPrompt,
                         subtitle: seats.upper == nil ? "Who holds power and what it means for passing laws"
                                                  : "Who holds power in both houses and what it means for passing laws")
                    .padding(16)
                    .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                // No votes to show: the note goes last, after the seats, rather than ahead of them.
                if showsVotes && isLatest && !hasVotes { latestVotes }
                Text(footer).font(.footnote).foregroundStyle(.secondary)
                NavigationLink {
                    ResultsScreen(embedded: true).onAppear { openResults() }
                } label: {
                    Label("Every \(seats.jurisdiction.seatWord)'s result in \(String(seats.election.year))", systemImage: "list.number")
                        .font(.subheadline.weight(.medium))
                }
                .simultaneousGesture(TapGesture().onEnded { openResults() })
                if isLatest, let abc = seats.election.abcResultsURL {
                    Link("ABC News lower house results", destination: abc).font(.footnote)
                }
            }
            .padding(20)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .top) {
            ParliamentYearStrip(elections: store.elections(for: latest.jurisdiction), selected: seats.election.id) { id in
                withAnimation(.snappy) { pickedElection = id == latest.election.id ? nil : id }
            }
            .background(.bar)
        }
        .navigationTitle(showsTitle ? seats.jurisdiction.shortLabel : "")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Points Results at the election shown here, for the seat-by-seat list.
    private func openResults() {
        app.jurisdiction = seats.jurisdiction
        app.select(seats.election.id)
    }

    private var hasVotes: Bool {
        let j = seats.jurisdiction
        return !((j == .federal ? store.policyData : store.stateVotes(j))?.latestVotes ?? []).isEmpty
    }

    /// The newest few votes, with a link to them all (and, federally, to the policy report cards).
    @ViewBuilder private var latestVotes: some View {
        let j = seats.jurisdiction
        let data = j == .federal ? store.policyData : store.stateVotes(j)
        card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Latest votes").font(.headline)
                    Spacer()
                    if let data, let all = data.latestVotes, !all.isEmpty {
                        NavigationLink { LatestVotesView(data: data) } label: {
                            Text("See all \(all.count)").font(.subheadline)
                        }
                    }
                }
                .padding(.bottom, 6)
                if j == .vic && seats.election.year > 2022 {
                    Text(data?.hasVotesSinceVic2026 == true
                         ? "Votes before the 28 November 2026 election are from the parliament elected in 2022."
                         : "Votes of the parliament elected in 2022. None recorded yet from the one elected in \(String(seats.election.year)).")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.bottom, 4)
                }
                if let data, let all = data.latestVotes, !all.isEmpty {
                    ForEach(Array(all.prefix(sizeClass == .regular ? 5 : 4).enumerated()), id: \.element.id) { i, vote in
                        if i > 0 { Divider() }
                        let lists = data.divisionVotes?[vote.id]
                        Group {
                            if let lists {
                                NavigationLink { VoteDetailView(vote: vote, lists: lists, data: data) } label: {
                                    HStack(alignment: .center) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(vote.displayDate).font(.caption).foregroundStyle(.secondary)
                                            LatestVoteRow(vote: vote, lists: lists, all: all)
                                        }
                                        Spacer(minLength: 8)
                                        Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                    }
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            } else {
                                LatestVoteRow(vote: vote, lists: nil, all: all)
                            }
                        }
                        .padding(.vertical, 10)
                    }
                    if j == .federal {
                        Divider()
                        NavigationLink { PoliciesScreen(embedded: true, parliament: .federal) } label: {
                            HStack {
                                Label("Policies and how each party votes on them", systemImage: "list.bullet.rectangle")
                                    .font(.subheadline)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 10)
                    }
                } else {
                    Text("The \(j.label) Parliament doesn't publish its votes in a form the app can read automatically yet, so they can't be shown here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let url = j.parliamentURL {
                        Link(destination: url) {
                            Label("Read its records on the \(j.label) Parliament website", systemImage: "arrow.up.right.square")
                                .font(.subheadline)
                        }
                        .padding(.top, 8)
                    }
                }
            }
        }
    }

    /// Three headline numbers: government, opposition, crossbench. Separate cards when there's room, one card
    /// with three columns on a phone.
    @ViewBuilder private var metrics: some View {
        let g = seats.governmentBloc, o = seats.oppositionBloc
        if sizeClass == .regular {
            // Separate cards need room: in a narrow column (the open Duo's right-hand side) their labels would
            // break mid-word ("GOV-ERN-MENT"), so fall back to the one card with three columns.
            Group {
                if contentWidth == 0 || contentWidth >= 560 {
                    HStack(alignment: .top, spacing: 12) { metricCards(g, o) }
                        .fixedSize(horizontal: false, vertical: true)   // cards the same height
                } else {
                    compactMetrics(g, o)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { contentWidth = $0 }
        } else {
            compactMetrics(g, o)
        }
    }

    private func compactMetrics(_ g: ParliamentSeats.Bloc, _ o: ParliamentSeats.Bloc) -> some View {
        Group {
            card {
                HStack(alignment: .top, spacing: 0) {
                    MetricColumn(value: g.seats, name: g.name, color: g.color,
                                 role: seats.isCounting ? "Ahead" : (seats.hasMajority ? "Govt · majority" : "Govt · minority"),
                                 detail: g.breakdownShort)
                    Divider()
                    MetricColumn(value: o.seats, name: o.name, color: o.color,
                                 role: seats.isCounting ? "Behind" : "Opposition", detail: o.breakdownShort)
                    Divider()
                    if seats.isCounting {
                        MetricColumn(value: seats.uncalled, name: "Not called", color: Hemicycle.uncalledColor, role: "Still counting")
                    } else {
                        MetricColumn(value: seats.crossbench, name: "Crossbench", color: Party.IND.color, role: "Minor & Ind.")
                    }
                }
            }
        }
    }

    @ViewBuilder private func metricCards(_ g: ParliamentSeats.Bloc, _ o: ParliamentSeats.Bloc) -> some View {
        MetricCard(title: seats.isCounting ? "Ahead" : "Government", value: g.seats, caption: g.name, color: g.color,
                   detail: g.breakdown, badge: seats.isCounting ? nil : (seats.hasMajority ? "Majority" : "Minority"),
                   badgeGood: seats.hasMajority)
        MetricCard(title: seats.isCounting ? "Behind" : "Opposition", value: o.seats, caption: o.name, color: o.color,
                   detail: o.breakdown)
        if seats.isCounting {
            MetricCard(title: "Not called", value: seats.uncalled, caption: "\(seats.crossbench) crossbench",
                       color: Hemicycle.uncalledColor)
        } else {
            MetricCard(title: "Crossbench", value: seats.crossbench, caption: "Minor parties & independents",
                       color: Party.IND.color)
        }
    }

    /// The upper house: a half circle and each party's seats, with what the numbers are from.
    private func upperHouseCard(_ u: UpperHouse) -> some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Upper house: \(u.house)").font(.headline)
                    Text("\(u.seats) seats · \(u.majority) for a majority").font(.caption).foregroundStyle(.secondary)
                }
                Hemicycle(colors: u.seatColors, majority: u.majority)
                    .frame(maxWidth: 420).frame(maxWidth: .infinity)
                ForEach(u.makeup, id: \.name) { p in
                    PartySeatRow(name: p.name, color: p.color, seats: p.seats, total: u.seats, change: nil)
                }
                if u.undecided > 0 {
                    PartySeatRow(name: u.hasCalls ? "In doubt" : "Not decided yet", color: Hemicycle.uncalledColor,
                                 seats: u.undecided, total: u.seats, change: nil)
                }
                Text(upperNote(u)).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if u.hasCalls, let s = u.callsSource, let url = u.callsUrl.flatMap(URL.init(string:)) {
                    Link("\(s) upper house results", destination: url).font(.caption)
                }
            }
        }
    }

    /// The question for Ask AI, with the seats in each house.
    private var askPrompt: AskAIPrompt {
        let g = seats.governmentBloc, o = seats.oppositionBloc
        let name = seats.jurisdiction == .federal ? "Federal Parliament" : "\(seats.jurisdiction.label) Parliament"
        var facts = ["\(seats.houseName) (\(seats.total) seats, \(seats.majority) for a majority) after the \(String(seats.election.year)) election\(seats.isCounting ? ", still counting" : "")"]
        facts.append("\(seats.isCounting ? "Ahead" : "Government"): \(g.name) \(g.seats)\(g.breakdown.isEmpty ? "" : " (\(g.breakdown))")")
        facts.append("\(seats.isCounting ? "Behind" : "Opposition"): \(o.name) \(o.seats)")
        facts.append("Crossbench: \(seats.crossbench)" + (seats.uncalled > 0 ? "; not called yet: \(seats.uncalled)" : ""))
        if let u = seats.upper {
            facts.append("\(u.house) (\(u.seats) seats, \(u.majority) for a majority): " + u.makeup.prefix(8).map { "\($0.name) \($0.seats)" }.joined(separator: ", ")
                         + (u.undecided > 0 ? ", undecided \(u.undecided)" : ""))
        } else {
            facts.append("No upper house: laws pass with the \(seats.houseName) alone")
        }
        return AskAIPrompt(question: "Explain the balance of power in the \(name): who governs, whether they control \(seats.upper == nil ? "the parliament" : "both houses"), and what that means for passing laws.",
                           context: facts, source: "electoral commission results")
    }

    private func upperNote(_ u: UpperHouse) -> String {
        if seats.jurisdiction == .tas {
            return "Tasmania's Legislative Council is elected separately: two or three of its 15 divisions vote each May. Most members are independents." + (u.source.map { " Source: \($0)." } ?? "")
        }
        let year = u.id.split(separator: "-").last.map(String.init) ?? ""
        if !u.isFinal && u.composition == nil {
            if let credit = u.callsCredit {
                return "Still counting the \(year) election: seats shown are ones each party has won or is likely to win. \(credit)"
            }
            return "Still counting the \(year) election: seats shown are ones already won on a full quota of first preferences."
        }
        if u.id == "vic-2026" {
            return "All 40 seats declared by the VEC. The Coalition won 16 seats, the Greens and One Nation won 9 each, and Labor won 6."
        }
        return "After the \(year) election\(u.isHalf ? ", counting members elected at the election before" : "")." + (u.source.map { " Source: \($0)." } ?? "") + " Governments rarely hold a majority here, so they need other parties or independents to pass laws."
    }

    private func card<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
    }

    private var footer: String {
        let won = seats.isCounting ? "Seats leading in the count so far" : "Seats won at the \(seats.election.year) election"
        let lower = seats.isCounting && seats.election.abcResultsURL != nil
            ? " Lower house seat calls follow the electoral commission's count and ABC News." : ""
        let calls = seats.upper?.hasCalls == true ? " Upper house seat calls are from \(seats.upper?.callsSource ?? "ABC News") until the count is final." : ""
        return "\(won), from the electoral commission's results.\(lower)\(calls) Members can change between elections, through by-elections or leaving their party."
    }
}

private struct MetricColumn: View {
    let value: Int
    let name: String
    let color: Color
    let role: String
    var detail = ""
    var body: some View {
        VStack(spacing: 4) {
            Text("\(value)").font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
            }
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            Text(role).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

private struct MetricCard: View {
    let title: String
    let value: Int
    let caption: String
    let color: Color
    /// What a combined number is made up of, e.g. "Liberal 45 + Nationals 10".
    var detail = ""
    var badge: String? = nil
    var badgeGood = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge).font(.caption2.weight(.semibold))
                        .foregroundStyle(badgeGood ? .green : .orange)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background((badgeGood ? Color.green : .orange).opacity(0.15), in: .capsule)
                }
            }
            Text("\(value)").font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(caption).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
            }
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

/// A party's seats with a bar for its share of the chamber.
private struct PartySeatRow: View {
    let name: String
    let color: Color
    let seats: Int
    let total: Int
    let change: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(name).font(.subheadline.weight(.medium))
                Spacer(minLength: 8)
                Text("\(seats)").font(.subheadline.weight(.semibold)).monospacedDigit()
                if let change { ChangeLabel(change: change).font(.caption).frame(minWidth: 38, alignment: .trailing) }
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(.tertiarySystemFill))
                    Capsule().fill(color).frame(width: max(4, geo.size.width * Double(seats) / Double(max(total, 1))))
                }
            }
            .frame(height: 6)
        }
        .accessibilityElement(children: .combine)
    }
}

/// The first row of a parliament's list: a small chart and who governs. Opens the overview.
struct ParliamentSummaryRow: View {
    let seats: ParliamentSeats

    var body: some View {
        let g = seats.governmentBloc
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(seats.isCounting ? "Results not final" : "\(g.name) government")
                    .font(.headline)
                Text(seats.upper == nil ? "Seats by party" : "Seats in both houses")
                    .font(.caption.weight(.medium)).foregroundStyle(Color.accentColor)
            }
            // Both houses side by side, like the parliament's tile.
            HStack(alignment: .top, spacing: 14) {
                house(role: seats.upper == nil ? "One house" : "Lower house",
                      name: seats.jurisdiction == .federal ? "House of Reps" : seats.houseName,
                      colors: seats.seatColors, majority: seats.majority,
                      line: seats.isCounting ? "\(g.name) ahead, \(g.seats) of \(seats.total)"
                                             : "\(g.name) \(g.seats) of \(seats.total) · \(seats.hasMajority ? "majority" : "minority")",
                      color: g.color)
                if let u = seats.upper, let top = u.makeup.first {
                    let counting = u.undecided > 0 && u.composition == nil
                    house(role: "Upper house", name: u.house, colors: u.seatColors, majority: u.majority,
                          line: counting ? "Still counting"
                                         : "\(ParliamentTile.short(top.party, top.name)) \(top.seats) of \(u.seats) · \(top.seats >= u.majority ? "majority" : "no majority")",
                          color: counting ? Hemicycle.uncalledColor : top.color)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func house(role: String, name: String, colors: [Color], majority: Int, line: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(role.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            Hemicycle(colors: colors, majority: majority)
                .frame(maxWidth: 150)
                .allowsHitTesting(false)
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(line).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ChangeLabel: View {
    let change: Int
    var body: some View {
        Group {
            if change > 0 {
                Label("\(change)", systemImage: "arrowtriangle.up.fill").foregroundStyle(.green)
            } else if change < 0 {
                Label("\(-change)", systemImage: "arrowtriangle.down.fill").foregroundStyle(.red)
            } else {
                Text("–").foregroundStyle(.secondary)
            }
        }
        .labelStyle(ChangeLabelStyle())
        .monospacedDigit()
        .accessibilityLabel(change == 0 ? "no change" : change > 0 ? "up \(change)" : "down \(-change)")
    }
}

private struct ChangeLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.font(.caption2); configuration.title }
    }
}

/// The Policies tab: a tile per parliament. On wide screens a tile opens that parliament's policies side by
/// side with their details; on narrow screens it pushes them on with a normal Back button.
struct ParliamentsScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @Environment(AppState.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var open: Jurisdiction?
    @State private var path: [Jurisdiction] = []

    private var wide: Bool { sizeClass == .regular && !embedded }

    var body: some View {
        Group {
            if wide, let open {
                PoliciesScreen(parliament: open, onBack: { withAnimation(.snappy) { self.open = nil } })
                    .id(open)
                    .transition(.move(edge: .trailing))
            } else if embedded {
                grid
            } else if wide {
                // On iPad the tab bar is placed by the layout the tab starts with. Start as a two-column
                // layout (with the grid filling it) like the parliament pages, so their toolbar sits below
                // the tab bar instead of on top of it.
                NavigationSplitView(columnVisibility: .constant(.detailOnly)) {
                    Color.clear.toolbar(removing: .sidebarToggle)
                } detail: {
                    NavigationStack(path: $path) { grid }
                }
            } else {
                NavigationStack(path: $path) { grid }
            }
        }
        .onAppear { openRequested() }
        .onChange(of: app.openParliament) { openRequested() }
        // Folding or unfolding the Duo switches between the two layouts: keep the same parliament open.
        .onChange(of: wide) { _, isWide in
            if isWide, let j = path.last { path = []; open = j }
            else if !isWide, let j = open, !embedded {
                open = nil
                // Push once the stack exists, or it shows the parliament with no Back button.
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(80))
                    path = [j]
                }
            }
        }
    }

    /// Open the parliament Home asked for, if any.
    private func openRequested() {
        guard let j = app.openParliament else { return }
        app.openParliament = nil
        // Let the tab finish appearing first: swapping in the two-column screen in the same instant leaves the
        // iPad's tab bar inset doubled at the top.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            if wide { withAnimation(.snappy) { open = j } } else if !embedded { path = [j] }
        }
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Who holds the seats in each parliament. The lower house is where government is formed; the upper house reviews and votes on its laws. Tap a parliament to see what it's been voting on.")
                    .font(.subheadline).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: wide ? 420 : 320), spacing: 12)], spacing: 12) {
                    ForEach(Jurisdiction.allCases) { j in
                        if let seats = ParliamentSeats.load(j, store: store) {
                            if wide {
                                Button { withAnimation(.snappy) { open = j } } label: { ParliamentTile(seats: seats) }
                                    .buttonStyle(TilePressStyle())
                            } else {
                                NavigationLink(value: j) { ParliamentTile(seats: seats) }
                                    .buttonStyle(TilePressStyle())
                            }
                        }
                    }
                }
                Text("Seats from each parliament's latest election (Tasmania's Legislative Council is elected separately). Votes come from They Vote For You and Parliament House (Federal), the NSW Parliament's Hansard, the Parliament of Victoria's minutes, the Queensland Parliament's Record of Proceedings and the Parliament of South Australia's minutes.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(.top, 4)
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Policies")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: Jurisdiction.self) { j in
            PoliciesScreen(embedded: true, parliament: j)
        }
        .task {
            // Elections still being counted (Victoria in late 2026) get their latest count.
            for j in Jurisdiction.allCases {
                if let id = store.elections(for: j).last?.id, store.isLive(id) { await store.refreshLive(id) }
            }
        }
    }
}

/// Tiles shrink a little while pressed.
private struct TilePressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}


/// The years of a parliament's elections, to see it after any of them. Same look as the Results year strip.
private struct ParliamentYearStrip: View {
    let elections: [ElectionInfo]
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(elections) { e in
                        let isOn = e.id == selected
                        Button { pick(e.id) } label: {
                            HStack(spacing: 4) {
                                if e.isProvisional { Circle().fill(.orange).frame(width: 7, height: 7) }
                                Text(String(e.year))
                            }
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(isOn ? Color.accentColor : Color.secondary.opacity(0.15), in: .capsule)
                            .foregroundStyle(isOn ? Color.white : Color.primary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(e.year) election")
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                        .id(e.id)
                    }
                }
                .padding(.horizontal)
            }
            .onAppear { proxy.scrollTo(selected, anchor: .trailing) }
            .onChange(of: selected) { _, id in withAnimation { proxy.scrollTo(id, anchor: .center) } }
        }
        .padding(.vertical, 6)
    }
}
