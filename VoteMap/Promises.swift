import SwiftUI
import Charts

// The Promise tracker: the federal government's measurable election promises, each checked against an official
// figure the app already has (tools/data/promises.json, merged into economy.json). The same rules judge every
// promise, so the verdict comes from the data, not from anyone's opinion.

struct PromiseData: Codable, Identifiable {
    /// "nsw-minns" (each government's own file); nil in the older single-government format.
    var key: String? = nil
    var place: String? = nil
    let government: String
    let party: String
    /// When the government took office and left it (nil while it's in office).
    var from: String? = nil
    var to: String? = nil
    /// When the official figures for this government's promises were last checked for new releases ("2026-12-01").
    var checked: String? = nil
    let promises: [Promise]
    var id: String { key ?? "\(place ?? "federal")-\(government)" }
    var isCurrent: Bool { to == nil }
    var partyValue: Party { Party(rawValue: party) ?? .OTH }
    /// "2007–2013" or "since 2023".
    var years: String {
        let y = { (s: String?) in s.map { String($0.prefix(4)) } }
        if let f = y(from), let t = y(to) { return "\(f)–\(t)" }
        return y(from).map { "since \($0)" } ?? ""
    }
    enum CodingKeys: String, CodingKey { case key = "id", place, government, party, from, to, checked, promises, series }
    /// Official figures for promises the economy data doesn't cover (tools/data/promise_series.json).
    var series: [String: PromiseSeries]? = nil
}

/// One official figure kept just for the Promise tracker, each point dated, with its source.
struct PromiseSeries: Codable {
    let title: String
    let unit: String?
    let freq: String?
    let source: String
    let url: String?
    let notes: String?
    let points: [[PointValue]]
    /// A point is ["2025-06-30", -28.9]: a date string then a number.
    enum PointValue: Codable {
        case date(String), number(Double)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { self = .number(d) } else { self = .date(try c.decode(String.self)) }
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            switch self { case .date(let s): try c.encode(s); case .number(let d): try c.encode(d) }
        }
    }
    var values: [(date: String, value: Double)] {
        points.compactMap { p in
            guard p.count >= 2, case .date(let d) = p[0], case .number(let v) = p[1] else { return nil }
            return (d, v)
        }
    }
}

struct Promise: Codable, Identifiable {
    struct Measure: Codable {
        /// The app's figure (an economy series id), or nil while the data isn't in the app yet.
        let series: String?
        /// "cumulative" (add up since the start), "level" (latest value), "change" / "changePct" (change in a
        /// level since the start), "every" (must hold in every period since the start).
        let kind: String
        let start: String?
        let target: Double?
        let unit: String?
        /// "atLeast" or "atMost".
        let direction: String?
        /// Multiplies the series value into `unit` (homes completed are in thousands: 1000).
        let scale: Double?
        /// The starting value for a running total that began at zero (homes, batteries, enrolments).
        let base: Double?
        /// "extra" reads an indicator's second figure (the budget balance in $bn rather than % of GDP).
        let field: String?
        let note: String?
    }
    struct DataNeeded: Codable {
        let name: String
        let publisher: String?
        let url: String?
        let frequency: String?
    }
    let id: String
    let title: String
    let wording: String?
    let made: String?
    let election: Int?
    let deadline: String?
    let category: String
    let measure: Measure
    let dataNeeded: DataNeeded?
    let source: String
    let sourceUrl: String?
}

/// A Freedom of Information request about a promise, published on Right to Know (righttoknow.org.au): someone asked
/// a government agency for its documents, and this is what they asked and how it turned out.
struct FOIRequest: Codable, Identifiable {
    /// Right to Know's id for the request ("briefings_on_national_housing_ac").
    let url: String
    let title: String
    /// The agency that was asked.
    let body: String
    /// When the request was made ("2024-07-31").
    let date: String
    /// Right to Know's outcome ("successful", "partially_successful", "rejected", "waiting_response"...).
    let status: String
    /// One plain-English line on how it relates to the promise.
    let why: String?
    var id: String { url }
    var link: URL? { URL(string: "https://www.righttoknow.org.au/request/\(url)") }

    /// The outcome in plain words, with a colour and symbol.
    var outcome: (label: String, color: Color, symbol: String) {
        switch status {
        case "successful": ("Released", .green, "checkmark.circle.fill")
        case "partially_successful": ("Partly released", .teal, "circle.lefthalf.filled")
        case "rejected": ("Refused", .red, "xmark.circle.fill")
        case "not_held": ("No documents found", .gray, "questionmark.circle.fill")
        case "waiting_response", "waiting_clarification", "gone_postal", "attention_requested":
            // Right to Know only knows what the person asking reports back; after a year, "waiting" usually just
            // means nobody updated it.
            PromiseChecker.date(date).map { $0 < .now.addingTimeInterval(-365 * 86400) } == true
                ? ("No reply recorded", .gray, "clock.badge.questionmark") : ("Still waiting", .orange, "clock.fill")
        case "internal_review": ("Under review", .orange, "arrow.triangle.2.circlepath")
        case "user_withdrawn": ("Withdrawn", .gray, "minus.circle.fill")
        default: ("Other outcome", .gray, "circle.fill")
        }
    }
}

/// How a promise is going, worked out from the data.
struct PromiseCheck {
    enum Status: String {
        case onTrack = "On track", offTrack = "Off track", delivered = "Delivered", late = "Delivered late",
             notDelivered = "Not delivered", unfinished = "Unfinished", awaiting = "Awaiting data",
             notYet = "Not met yet"
        var color: Color {
            switch self {
            case .onTrack: .teal
            case .delivered: .green
            case .late: Color(red: 0.62, green: 0.84, blue: 0.36)
            case .offTrack: .orange
            case .notDelivered: .red
            case .unfinished: .purple
            case .awaiting: .gray
            case .notYet: .indigo
            }
        }
        var symbol: String {
            switch self {
            case .onTrack: "arrow.up.forward.circle.fill"
            case .delivered: "checkmark.seal.fill"
            case .late: "clock.badge.checkmark.fill"
            case .offTrack: "exclamationmark.triangle.fill"
            case .notDelivered: "xmark.seal.fill"
            case .unfinished: "door.left.hand.open"
            case .awaiting: "clock.fill"
            case .notYet: "hourglass"
            }
        }
    }
    let status: Status
    /// How far towards the target (1 = reached), where that makes sense.
    let progress: Double?
    /// Where a straight line from the start to the target by the deadline would be by now.
    let expected: Double?
    let latest: String
    let target: String
    /// One sentence on how the verdict was reached.
    let explanation: String
    /// The figure since the start, in the promise's units (a running total for "add up" promises), for the chart.
    let points: [(date: Date, value: Double)]
    let targetValue: Double?
    let asOf: Date?
}

enum PromiseChecker {
    private static let iso: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
        f.timeZone = TimeZone(identifier: "Australia/Sydney"); return f
    }()
    static func date(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) } }
    static func dateLabel(_ d: Date?) -> String { d?.formatted(.dateTime.day().month(.abbreviated).year()) ?? "" }

    static func format(_ v: Double, unit: String?) -> String {
        switch unit ?? "" {
        case "%", "per cent": return String(format: "%.1f%%", v)
        case "pts", "points": return String(format: "%+.1f pts", v)
        case "$bn": return String(format: v < 0 ? "−$%.1fbn" : "$%.1fbn", abs(v))
        case "$": return (v < 0 ? "−$" : "$") + abs(v).formatted(.number.precision(.fractionLength(abs(v) < 100 && abs(v).rounded() != abs(v) ? 2 : 0)))
        case "": return String(format: "%.1f", v)
        default:
            let a = abs(v)
            let n = a >= 1_000_000 ? String(format: "%.2fm", a / 1_000_000)
                : a.rounded() == a || a >= 1000 ? a.rounded().formatted(.number.precision(.fractionLength(0)))
                : String(format: a < 10 ? "%.1f" : "%.0f", a)
            return (v < 0 ? "−" : "") + n + " " + (unit ?? "")
        }
    }

    /// The figure behind a promise, as dates and values in the promise's units.
    @MainActor static func series(for m: Promise.Measure, store: DataStore, own owned: [String: PromiseSeries]? = nil) -> [(date: Date, value: Double)]? {
        guard let id = m.series else { return nil }
        let scale = m.scale ?? 1
        if let own = (owned ?? store.economyData?.promises?.series)?[id] {
            return own.values.compactMap { p in date(p.date).map { ($0, p.value * scale) } }
        }
        if m.field == "extra", let ind = store.economyData?.indicators?.first(where: { $0.id == id }) {
            return ind.points.compactMap { p in
                guard let x = p.extra, let d = date(p.date) else { return nil }
                return (d, x * scale)
            }
        }
        guard let s = store.econSeries[id] else { return nil }
        // The cash rate gets a "now" point for charts; drop it so it doesn't count as a new reading.
        let pts = id == "cashRate" ? Array(s.points.dropLast()) : s.points
        return pts.map { ($0.date, $0.value * scale) }
    }

    /// The figure's name: an economy series, or one of the tracker's own.
    @MainActor static func title(of id: String?, store: DataStore, own: [String: PromiseSeries]? = nil) -> String {
        guard let id else { return "" }
        return (own ?? store.economyData?.promises?.series)?[id]?.title ?? store.econSeries[id]?.title ?? id
    }

    /// Judges a promise. A government that has left office (`ended`) is judged only on figures up to that day;
    /// where its deadline came later, a promise not met by then is "unfinished", not "not delivered".
    @MainActor static func check(_ p: Promise, store: DataStore, own: [String: PromiseSeries]? = nil, ended: String? = nil) -> PromiseCheck? {
        guard let end = date(ended) else { return evaluate(p, store: store, own: own, cutoff: nil) }
        let deadline = date(p.deadline)
        let cut = deadline.map { $0 > end } ?? true
        // Judged at the end of its term, the latest figure published by then is final: no waiting for a figure dated
        // exactly on its last day (a Census every five years, an annual report).
        guard let c = evaluate(p, store: store, own: own, cutoff: end, deadlineOverride: cut ? end : nil, final: cut) else { return nil }
        guard cut else { return c }
        // A count reached in office is done for good ("delivered"). A level (emissions, a rate) met early can still
        // slip before the deadline, so like a sitting government's it isn't final: it stays "unfinished".
        let metInOffice = c.status == .delivered || c.status == .late
        let final = p.measure.kind == "cumulative" || p.measure.kind == "every" || deadline == nil
        let status: PromiseCheck.Status = metInOffice && final ? .delivered : c.status == .awaiting ? .awaiting : .unfinished
        let leftOn = "The government left office on \(dateLabel(end))\(deadline.map { ", before the \(dateLabel($0)) deadline" } ?? "")"
        let why = status == .delivered ? "Met before the government left office on \(dateLabel(end)). \(c.explanation)"
            : status == .unfinished ? "\(leftOn). By then: \(c.latest)\(metInOffice ? ", which met the target at that point" : "")."
            : c.explanation
        return PromiseCheck(status: status, progress: c.progress, expected: nil, latest: c.latest, target: c.target,
                            explanation: why, points: c.points, targetValue: c.targetValue, asOf: c.asOf)
    }

    @MainActor private static func evaluate(_ p: Promise, store: DataStore, own: [String: PromiseSeries]?, cutoff: Date?,
                                            deadlineOverride: Date? = nil, final: Bool = false) -> PromiseCheck? {
        let m = p.measure
        guard var all = series(for: m, store: store, own: own), !all.isEmpty else { return nil }
        if let cutoff { all = all.filter { $0.date <= cutoff } }
        guard !all.isEmpty else { return nil }
        let start = date(m.start) ?? date(p.made)
        let deadline = deadlineOverride ?? date(p.deadline)
        let atMost = m.direction == "atMost"
        let target = m.target
        let fmt = { (v: Double) in format(v, unit: m.unit) }
        guard let last = all.last else { return nil }
        // A sitting government with no official figure from after the promise yet (a new government, or a yearly
        // report not out): nothing to judge it on, so wait rather than call it on or off track.
        if !final, cutoff == nil, m.kind != "every", let start, last.date <= start, !(deadline.map { $0 < .now } ?? false) {
            // An empty bar where things stand (a fixed zero like 2005 emissions can put the start part-way along).
            var startProgress = 0.0
            if m.kind == "level", let base = m.base, let t = m.target, t != base {
                startProgress = min(1, max(0, (last.value - base) / (t - base)))
            }
            return PromiseCheck(status: .awaiting, progress: startProgress, expected: nil,
                                latest: "\(format(last.value, unit: m.unit)) at \(dateLabel(last.date)), before the promise",
                                target: (m.kind == "level" ? (atMost ? "at most " : "at least ") : "") + (m.target.map { m.kind == "changePct" ? String(format: "%+.1f%%", $0) : format($0, unit: m.unit) } ?? ""),
                                explanation: "The latest official figure (\(dateLabel(last.date))) is from before \(dateLabel(start)), so there's nothing to judge yet.",
                                points: all.filter { $0.date >= start.addingTimeInterval(-370 * 86400) }, targetValue: m.target, asOf: last.date)
        }
        // Data reaches the deadline when its newest reading is within about a quarter of it.
        let dataPastDeadline = final || (deadline.map { last.date >= $0.addingTimeInterval(-80 * 86400) } ?? false)
        let deadlinePassed = deadline.map { $0 < .now } ?? false
        func expected(at d: Date) -> Double? {
            guard let start, let deadline, deadline > start else { return nil }
            return min(1, max(0, d.timeIntervalSince(start) / deadline.timeIntervalSince(start)))
        }
        func verdict(meets: Bool, progress: Double?, expectedNow: Double?, final: Bool = false) -> PromiseCheck.Status {
            if deadlinePassed { return dataPastDeadline ? (meets ? .delivered : .notDelivered) : .awaiting }
            // Met with no deadline to wait for, or a count that has already reached its total: delivered.
            if meets && (deadline == nil || final) { return .delivered }
            if meets { return .onTrack }
            // No deadline means no pace to be ahead of or behind: it isn't off track, just not met yet.
            if deadline == nil { return .notYet }
            if let progress, let expectedNow { return progress >= expectedNow * 0.95 ? .onTrack : .offTrack }
            return .offTrack
        }
        let upTo = deadline ?? .distantFuture

        switch m.kind {
        case "cumulative":
            guard let target, target != 0, let start else { return nil }
            var running = 0.0
            var pts: [(date: Date, value: Double)] = []
            for pt in all where pt.date > start && pt.date <= upTo {
                running += pt.value
                pts.append((pt.date, running))
            }
            let progress = running / target
            let exp = pts.last.flatMap { expected(at: $0.date) }
            let status = verdict(meets: progress >= 1, progress: progress, expectedNow: exp, final: true)
            let pace = exp.map { String(format: "a straight line to the target would be at %.0f%% by now", $0 * 100) } ?? ""
            return PromiseCheck(status: status, progress: progress, expected: exp,
                                latest: "\(fmt(running)) so far", target: fmt(target),
                                explanation: "Adds up \(title(of: m.series, store: store, own: own).lowercased()) since \(dateLabel(start)): \(String(format: "%.0f%%", progress * 100)) of the target\(pace.isEmpty ? "" : "; " + pace).",
                                points: pts, targetValue: target, asOf: pts.last?.date)

        case "level":
            guard let target else { return nil }
            let atDeadline = deadlinePassed ? (all.last { $0.date <= upTo } ?? last) : last
            let v = atDeadline.value
            let meets = atMost ? v <= target : v >= target
            let nowMeets = atMost ? last.value <= target : last.value >= target
            var progress: Double?
            var exp = expected(at: atDeadline.date)
            let atStart = start.flatMap { st in (all.last { $0.date <= st } ?? all.first)?.value }
            if let base = m.base, base != target {
                // Progress from a fixed zero (2005 emissions, or a count that started at nothing). The steady pace
                // runs from where things stood when the promise was made to the target by the deadline.
                progress = (v - base) / (target - base)
                if let atStart, let e = exp {
                    let s0 = (atStart - base) / (target - base)
                    exp = s0 + e * (1 - s0)
                }
            } else if let v0 = atStart, v0 != target {
                progress = (v - v0) / (target - v0)
            }
            if meets, let p = progress, p < 1 { progress = 1 }
            var status = verdict(meets: meets, progress: progress, expectedNow: progress == nil ? nil : exp)
            // Missed at the deadline but met since: say so, rather than leaving it as not delivered.
            var latestText = fmt(v)
            if status == .notDelivered && nowMeets {
                status = .late
                progress = progress == nil ? nil : 1
                latestText = "\(fmt(last.value)) now (\(fmt(v)) at the deadline)"
            }
            let pts = all.filter { start == nil || $0.date >= start!.addingTimeInterval(-370 * 86400) }
            return PromiseCheck(status: status, progress: progress, expected: progress == nil ? nil : exp,
                                latest: latestText, target: (atMost ? "at most " : "at least ") + fmt(target),
                                explanation: status == .late ? "Missed at the deadline (\(fmt(v))), but the latest figure, \(fmt(last.value)), meets the target." : meets ? "The latest figure, \(fmt(v)), meets the target." : "The latest figure, \(fmt(v)), doesn't meet the target of \(fmt(target)) yet.",
                                points: pts, targetValue: target, asOf: atDeadline.date)

        case "change", "changePct":
            guard let target, target != 0, let start,
                  let base = all.last(where: { $0.date <= start }) ?? all.first else { return nil }
            let atDeadline = deadlinePassed ? (all.last { $0.date <= upTo } ?? last) : last
            let change = m.kind == "change" ? atDeadline.value - base.value : (atDeadline.value / base.value - 1) * 100
            let meets = atMost ? change <= target : change >= target
            let progress = change / target
            let exp = expected(at: atDeadline.date)
            let status = verdict(meets: meets, progress: progress, expectedNow: exp)
            let unitFmt = { (v: Double) in m.kind == "changePct" ? String(format: "%+.1f%%", v) : fmt(v) }
            let pts = all.filter { $0.date >= base.date }.map { pt in
                (pt.date, m.kind == "change" ? pt.value - base.value : (pt.value / base.value - 1) * 100)
            }
            return PromiseCheck(status: status, progress: progress, expected: exp,
                                latest: "\(unitFmt(change)) since \(dateLabel(base.date))", target: unitFmt(target),
                                explanation: "Compares the latest figure with \(dateLabel(base.date)): a change of \(unitFmt(change)) against a target of \(unitFmt(target)).",
                                points: pts, targetValue: target, asOf: atDeadline.date)

        case "compoundAnnual":
            // The figure is a yearly % change each quarter (electricity prices). Chain those changes from the start
            // to get the total change since then: each reading compounds onto the one a year earlier, and readings
            // in the first year compound onto the start for the part of the year they cover.
            guard let target, let start else { return nil }
            let after = all.filter { $0.date > start }
            guard !after.isEmpty else { return nil }
            var index: [(date: Date, value: Double)] = []
            for pt in after {
                let yearEarlier = pt.date.addingTimeInterval(-365.25 * 86400)
                let prior = index.last { abs($0.date.timeIntervalSince(yearEarlier)) < 40 * 86400 }
                let level: Double
                if let prior {
                    level = prior.value * (1 + pt.value / 100)
                } else {
                    let years = pt.date.timeIntervalSince(start) / (365.25 * 86400)
                    level = pow(1 + pt.value / 100, min(1, years))
                }
                index.append((pt.date, level))
            }
            let atDeadline = deadlinePassed ? (index.last { $0.date <= upTo } ?? index.last!) : index.last!
            let change = (atDeadline.value - 1) * 100
            let meets = atMost ? change <= target : change >= target
            let status: PromiseCheck.Status = deadlinePassed ? (dataPastDeadline ? (meets ? .delivered : .notDelivered) : .awaiting)
                : (meets ? .onTrack : .offTrack)
            let sign = { (v: Double) in String(format: "%+.1f%%", v) }
            return PromiseCheck(status: status, progress: nil, expected: nil,
                                latest: "\(sign(change)) since \(dateLabel(start))",
                                target: atMost ? "no higher than \(sign(target))" : "at least \(sign(target))",
                                explanation: "Chains the yearly price changes since \(dateLabel(start)): prices are \(sign(change)) by \(dateLabel(atDeadline.date)).",
                                points: index.map { ($0.date, ($0.value - 1) * 100) }, targetValue: target, asOf: atDeadline.date)

        case "every":
            let threshold = target ?? 0
            let periods = all.filter { (start == nil || $0.date > start!) && $0.date <= upTo }
            guard !periods.isEmpty else {
                return PromiseCheck(status: .awaiting, progress: 0, expected: nil, latest: "No figures yet",
                                    target: (atMost ? "at most " : "at least ") + fmt(threshold) + " each period",
                                    explanation: "No figures have been published since the promise yet.",
                                    points: [], targetValue: threshold, asOf: nil)
            }
            let met = periods.filter { atMost ? $0.value <= threshold : $0.value >= threshold }.count
            let allMet = met == periods.count
            let status: PromiseCheck.Status = deadlinePassed ? (dataPastDeadline ? (allMet ? .delivered : .notDelivered) : .awaiting)
                : (allMet ? .onTrack : .offTrack)
            return PromiseCheck(status: status, progress: Double(met) / Double(periods.count), expected: nil,
                                latest: "\(met) of \(periods.count) met", target: (atMost ? "at most " : "at least ") + fmt(threshold) + " each time",
                                explanation: "Checks every figure published since the promise: \(met) of \(periods.count) met the target.",
                                points: periods, targetValue: threshold, asOf: periods.last?.date)

        default:
            return nil
        }
    }
}

// MARK: - Screens

/// The Promise tracker (Home tile): pick a parliament and government, then every promise grouped by topic.
struct PromisesScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @State private var place = "federal"
    @State private var governmentID: String?

    /// Every government with promises: each one's own file, or the older single federal file.
    private var governments: [PromiseData] {
        if let all = store.economyData?.promiseGovernments, !all.isEmpty { return all }
        return store.economyData?.promises.map { [$0] } ?? []
    }

    var body: some View {
        let all = governments
        let places = Jurisdiction.allCases.map(\.rawValue).filter { p in all.contains { ($0.place ?? "federal") == p } }
        let here = all.filter { ($0.place ?? "federal") == place }.sorted { ($0.from ?? "") > ($1.from ?? "") }
        let chosen = here.first { $0.id == governmentID } ?? here.first { $0.isCurrent } ?? here.first
        StackRoot(embedded: embedded) {
            Group {
                if let chosen {
                    PromiseList(data: chosen, header: AnyView(picker(places: places, here: here, chosen: chosen)))
                        .id(chosen.id)
                } else {
                    ContentUnavailableView("No promises yet", systemImage: "checkmark.seal",
                                           description: Text("They'll appear after the next data update."))
                }
            }
            .navigationTitle("Promise tracker")
            .navigationBarTitleDisplayMode(.inline)
            // Check for newer figures each time the tracker opens (cheap when nothing changed).
            .task { await store.refreshEconomy() }
        }
    }

    /// Parliament chips, then (where there's more than one) the government: current first, then past ones.
    @ViewBuilder private func picker(places: [String], here: [PromiseData], chosen: PromiseData) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if places.count > 1 {
                // The list (and this row with it) is rebuilt for each government, which would scroll the row back to
                // the start; keep the chosen parliament in view instead.
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(places, id: \.self) { p in
                                let on = p == place
                                Button { place = p; governmentID = nil } label: {
                                    Text(p == "federal" ? "Federal" : (Jurisdiction(rawValue: p)?.shortLabel ?? p.uppercased()))
                                        .font(.subheadline.weight(.medium))
                                        .padding(.horizontal, 14).padding(.vertical, 7)
                                        .background(on ? Color.accentColor : Color(.tertiarySystemFill), in: .capsule)
                                        .foregroundStyle(on ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                                .id(p)
                            }
                        }
                    }
                    .scrollClipDisabled()
                    .onAppear { proxy.scrollTo(place, anchor: .center) }
                }
            }
            if here.count > 1 {
                Menu {
                    ForEach(here) { g in
                        Button { governmentID = g.id } label: {
                            Text("\(g.government) (\(g.partyValue.shortName), \(g.years))")
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Circle().fill(chosen.partyValue.color).frame(width: 8, height: 8)
                        Text("\(chosen.government) government · \(chosen.years)").font(.subheadline.weight(.semibold))
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                    }
                }
            }
        }
    }
}

private struct PromiseList: View {
    let data: PromiseData
    var header: AnyView? = nil
    @Environment(DataStore.self) private var store
    @State private var filter: PromiseCheck.Status?

    var body: some View {
        let own = data.series ?? [:]
        let checked = data.promises.compactMap { p in PromiseChecker.check(p, store: store, own: own, ended: data.to).map { (p, $0) } }
        let counts = Dictionary(grouping: checked, by: \.1.status).mapValues(\.count)
        let shown = checked.filter { filter == nil || $0.1.status == filter }
        let groups = Dictionary(grouping: shown, by: \.0.category).sorted { $0.key < $1.key }
        Group {
            if wide {
                grid(checked: checked, counts: counts, groups: groups, own: own)
            } else {
                list(checked: checked, counts: counts, groups: groups, own: own)
            }
        }
        // Wide screens (iPad, an unfolded iPhone Duo) show the promises in two columns; narrow ones keep the list.
        .onGeometryChange(for: Bool.self) { $0.size.width >= 700 } action: { wide = $0 }
        .refreshable { await store.refreshEconomy() }
    }

    @State private var wide = false
    private typealias Groups = [(key: String, value: [(Promise, PromiseCheck)])]
    private static let footer = "“On track” means progress so far is at least in line with a straight line from when the promise was made to the target by its deadline (or the target is already met). Each promise says which official figure it's checked against and how that differs from the government's own measure."
    private static let noneText = "None of this government's promises can be checked against official figures yet."

    private func summary(checked: [(Promise, PromiseCheck)], counts: [PromiseCheck.Status: Int]) -> some View {
        PromiseSummary(data: data, total: checked.count, counts: counts, filter: $filter,
                       updateText: data.isCurrent ? updateText(data) : nil)
    }

    /// Two columns of cards, grouped by category like the list.
    private func grid(checked: [(Promise, PromiseCheck)], counts: [PromiseCheck.Status: Int], groups: Groups,
                      own: [String: PromiseSeries]) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let header { header.padding(16).modifier(PromiseCard()) }
                summary(checked: checked, counts: counts).padding(16).modifier(PromiseCard())
                if checked.isEmpty {
                    Text(Self.noneText).font(.subheadline).foregroundStyle(.secondary).padding(.horizontal, 16)
                }
                ForEach(groups, id: \.key) { category, rows in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(category).font(.headline).foregroundStyle(.secondary).padding(.horizontal, 16)
                        Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                            ForEach(Array(stride(from: 0, to: rows.count, by: 2)), id: \.self) { i in
                                GridRow {
                                    ForEach(rows[i..<min(i + 2, rows.count)], id: \.0.id) { p, c in
                                        NavigationLink { PromiseDetailView(promise: p, check: c, own: own) } label: {
                                            HStack(spacing: 10) {
                                                PromiseRow(promise: p, check: c)
                                                Image(systemName: "chevron.right")
                                                    .font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                            }
                                            .padding(14)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                            .modifier(PromiseCard())
                                            .contentShape(.rect)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                    if i + 1 == rows.count { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                                }
                            }
                        }
                    }
                }
                Text(Self.footer).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
            }
            .padding(20)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func list(checked: [(Promise, PromiseCheck)], counts: [PromiseCheck.Status: Int], groups: Groups,
                      own: [String: PromiseSeries]) -> some View {
        List {
            if let header { Section { header } }
            Section {
                summary(checked: checked, counts: counts).padding(.vertical, 4)
            }
            if checked.isEmpty {
                Text(Self.noneText).font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(groups, id: \.key) { category, rows in
                Section(category) {
                    ForEach(rows, id: \.0.id) { p, c in
                        NavigationLink { PromiseDetailView(promise: p, check: c, own: own) } label: { PromiseRow(promise: p, check: c) }
                    }
                }
            }
            Section {
            } footer: {
                Text(Self.footer)
            }
        }
        .listStyle(.insetGrouped)
    }

    /// "Official figures last checked 1 Dec 2026 · next check 1 Jan 2027 (checked on the 1st of each month)".
    private func updateText(_ data: PromiseData) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Australia/Sydney") ?? .current
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: .now)) ?? .now
        let next = cal.date(byAdding: .month, value: 1, to: monthStart) ?? .now
        let nextText = PromiseChecker.dateLabel(next)
        if let last = PromiseChecker.date(data.checked) {
            return "Figures checked \(PromiseChecker.dateLabel(last)) · next check \(nextText)"
        }
        return "Next check \(nextText) · official figures are checked on the 1st of each month"
    }
}

/// The grouped-list card look, for the wide two-column layout.
private struct PromiseCard: ViewModifier {
    func body(content: Content) -> some View {
        content.background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
    }
}

private struct StatusPill: View {
    let status: PromiseCheck.Status
    var body: some View {
        Label(status.rawValue, systemImage: status.symbol)
            .labelStyle(PillLabelStyle())
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(status.color.opacity(0.18), in: .capsule)
            .foregroundStyle(status.color)
            .lineLimit(1)
            .fixedSize()   // never truncated: the title beside it wraps instead
    }
}

private struct PillLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon; configuration.title }
    }
}

/// A bar towards the target, with a tick where a straight-line pace would be by now.
private struct PromiseProgressBar: View {
    let check: PromiseCheck
    var height: CGFloat = 6
    var body: some View {
        // Every bar is the same height; the pace tick sits on top of it (it used to stretch the bar to its own height).
        GeometryReader { geo in
            let w = geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18)).frame(height: height)
                if let p = check.progress {
                    Capsule().fill(check.status.color).frame(width: w * min(1, max(0, p)), height: height)
                }
            }
            .frame(height: height)
            .overlay(alignment: .leading) {
                if let e = check.expected {
                    Rectangle().fill(Color.primary.opacity(0.7)).frame(width: 2, height: height + 6)
                        .offset(x: w * e - 1)
                }
            }
        }
        .frame(height: height)
        .padding(.vertical, 3)
        .accessibilityElement()
        .accessibilityLabel(check.expected.map { String(format: "%.0f%% done; steady progress would be %.0f%% by now", (check.progress ?? 0) * 100, $0 * 100) }
                            ?? String(format: "%.0f%% done", (check.progress ?? 0) * 100))
    }
}

/// A 270° gauge towards the target, the percentage in the middle, and a tick where a steady pace would be by now.
private struct PromiseGauge: View {
    let check: PromiseCheck
    private let size: CGFloat = 190
    private let line: CGFloat = 14

    var body: some View {
        let p = min(1, max(0, check.progress ?? 0))
        let style = StrokeStyle(lineWidth: line, lineCap: .round)
        ZStack {
            Circle().trim(from: 0, to: 0.75)
                .stroke(Color.secondary.opacity(0.16), style: style)
                .rotationEffect(.degrees(135))
            Circle().trim(from: 0, to: 0.75 * p)
                .stroke(check.status.color.gradient, style: style)
                .rotationEffect(.degrees(135))
            if let e = check.expected {
                Capsule().fill(Color.primary.opacity(0.75))
                    .frame(width: 3, height: line + 8)
                    .offset(y: -(size - line) / 2)
                    .rotationEffect(.degrees((min(1, max(0, e)) - 0.5) * 270))
            }
            VStack(spacing: 2) {
                Text("\(Int((p * 100).rounded()))%")
                    .font(.system(size: 40, weight: .bold, design: .rounded))
                    .contentTransition(.numericText())
                Text(check.latest).font(.caption.weight(.semibold))
                Text("of \(check.target)").font(.caption2).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.7)
            .frame(width: size - line * 2 - 24)
        }
        .padding(line / 2)
        .frame(width: size, height: size)
        .padding(.bottom, -size * 0.12)   // the gauge is open at the bottom; don't leave a gap under it
        .accessibilityElement()
        .accessibilityLabel(check.expected.map { String(format: "%.0f%% done; steady progress would be %.0f%% by now", p * 100, $0 * 100) }
                            ?? String(format: "%.0f%% done", p * 100))
    }
}

private struct PromiseRow: View {
    let promise: Promise
    let check: PromiseCheck
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(promise.title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)   // wraps onto more lines, never "…"
                    .frame(maxWidth: .infinity, alignment: .leading)
                StatusPill(status: check.status)
            }
            if check.progress != nil { PromiseProgressBar(check: check) }
            Text("\(check.latest) · target \(check.target)\(promise.deadline.map { " by " + PromiseChecker.dateLabel(PromiseChecker.date($0)) } ?? "")")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

struct PromiseDetailView: View {
    let promise: Promise
    let check: PromiseCheck
    /// The government's own figures (its file's "series" block).
    var own: [String: PromiseSeries]? = nil
    @Environment(DataStore.self) private var store

    var body: some View {
        let m = promise.measure
        List {
            // Hero: the verdict, the promise, and how far along it is, as a gauge you can read at a glance.
            Section {
                VStack(spacing: 12) {
                    StatusPill(status: check.status)
                    Text(promise.title).font(.title3.bold())
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if check.progress != nil {
                        PromiseGauge(check: check).padding(.top, 4)
                        if let e = check.expected {
                            HStack(spacing: 6) {
                                Capsule().fill(Color.primary.opacity(0.75)).frame(width: 3, height: 12)
                                Text(String(format: "Steady progress would be %.0f%% by now", e * 100))
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Image(systemName: check.status.symbol)
                            .font(.system(size: 44))
                            .foregroundStyle(check.status.color)
                            .frame(width: 96, height: 96)
                            .background(check.status.color.opacity(0.14), in: .circle)
                            .padding(.vertical, 6)
                    }
                    Text(check.explanation).font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }
            // The key numbers, two by two.
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12, alignment: .topLeading),
                                    GridItem(.flexible(), spacing: 12, alignment: .topLeading)],
                          alignment: .leading, spacing: 16) {
                    stat("chart.line.uptrend.xyaxis", check.latest, check.asOf.map { "Latest · \(PromiseChecker.dateLabel($0))" } ?? "Latest")
                    stat("scope", check.target, "Target")
                    stat("flag.checkered", PromiseChecker.date(promise.deadline).map(PromiseChecker.dateLabel) ?? "None",
                         deadlineText)
                    stat("calendar", PromiseChecker.date(promise.made).map(PromiseChecker.dateLabel) ?? "—",
                         promise.election.map { "Promised\n\($0) election" } ?? "Promised")
                }
                .padding(.vertical, 6)
            }
            if !timeline.isEmpty {
                Section("Timeline") {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(timeline.enumerated()), id: \.offset) { i, ev in
                            timelineRow(ev, last: i == timeline.count - 1)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            if let w = promise.wording, !w.isEmpty {
                Section("In their words") {
                    Text("“\(w)”").font(.subheadline).italic()
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 2)
                }
            }
            if !check.points.isEmpty {
                Section("Progress") {
                    Chart {
                        ForEach(Array(check.points.enumerated()), id: \.offset) { _, pt in
                            if m.kind == "every" {
                                BarMark(x: .value("Date", pt.date), y: .value("Value", pt.value))
                                    .foregroundStyle(check.status.color.gradient)
                            } else {
                                LineMark(x: .value("Date", pt.date), y: .value("Value", pt.value))
                                    .foregroundStyle(check.status.color)
                            }
                        }
                        if let t = check.targetValue {
                            RuleMark(y: .value("Target", t))
                                .foregroundStyle(.secondary)
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                                .annotation(position: .top, alignment: .leading) {
                                    Text("Target").font(.caption2).foregroundStyle(.secondary)
                                }
                        }
                        if let d = PromiseChecker.date(promise.deadline), d < .now.addingTimeInterval(400 * 86400) {
                            RuleMark(x: .value("Deadline", d))
                                .foregroundStyle(.secondary.opacity(0.6))
                                .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
                        }
                    }
                    .frame(height: 200)
                    .padding(.vertical, 6)
                }
            }
            // Every link someone needs to check the verdict for themselves: the promise, the data, the rule.
            Section {
                step(1, "What was promised") {
                    Text(promise.made.map { "Promised \(PromiseChecker.dateLabel(PromiseChecker.date($0)))" + (promise.election.map { ", \($0) election" } ?? "") } ?? "")
                        .foregroundStyle(.secondary)
                    if let s = promise.sourceUrl, let url = URL(string: s) {
                        Link(destination: url) { Label(promise.source, systemImage: "quote.bubble") }
                    }
                }
                step(2, "The official figure") {
                    Text(PromiseChecker.title(of: m.series, store: store, own: own))
                    if let line = releaseText { Label(line, systemImage: "calendar").foregroundStyle(.secondary) }
                    if let d = dataSource {
                        Text(d.name).foregroundStyle(.secondary)
                        if let url = d.url {
                            Link(destination: url) { Label("Open the official data", systemImage: "building.columns") }
                        }
                    }
                    if let note = m.note, !note.isEmpty { Text(note).foregroundStyle(.secondary) }
                    if let ownSeries = (own ?? store.economyData?.promises?.series)?[m.series ?? ""], let n = ownSeries.notes, !n.isEmpty {
                        Text(n).foregroundStyle(.secondary)
                    }
                }
                step(3, "How the verdict is reached") {
                    Text(check.explanation)
                    Text(ruleText).foregroundStyle(.secondary)
                }
            } header: {
                Text("How we know")
            } footer: {
                ShareLink(item: shareText) {
                    Label("Share the sources", systemImage: "square.and.arrow.up")
                }
                .font(.subheadline)
                .padding(.top, 6)
            }
            // Freedom of Information requests about this promise: the documents behind it that people asked for.
            if let foi = store.economyData?.promiseFOI?[promise.id], !foi.isEmpty {
                Section {
                    ForEach(foi) { r in foiRow(r) }
                } header: {
                    Text("Documents people asked for")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Anyone can ask a government agency for its documents under Freedom of Information (FOI) law. These requests, and the agencies' replies, are published on Right to Know.")
                        if let url = URL(string: "https://www.righttoknow.org.au/select_authority") {
                            Link("Ask for documents yourself", destination: url).font(.footnote.weight(.semibold))
                        }
                    }
                    .padding(.top, 4)
                }
            }
            Section {
                AskAIRow(prompt: askPrompt, subtitle: "What's driving progress on this promise")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Promise")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One FOI request: what was asked, of whom and when, how it turned out, and why it matters to this promise.
    @ViewBuilder private func foiRow(_ r: FOIRequest) -> some View {
        let o = r.outcome
        let row = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: o.symbol)
                Text(o.label)
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(o.color)
            Text(r.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let why = r.why, !why.isEmpty {
                Text(why).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("Asked of \(r.body) · \(PromiseChecker.dateLabel(PromiseChecker.date(r.date)))")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        if let url = r.link {
            Link(destination: url) {
                HStack(alignment: .center) {
                    row
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the request on Right to Know")
        } else {
            row
        }
    }

    private func stat(_ icon: String, _ value: String, _ label: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(check.status.color)
                .frame(width: 32, height: 32)
                .background(check.status.color.opacity(0.14), in: .rect(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(label).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "Deadline" with how long is left on a second line ("7 months left", "passed"), or "No deadline".
    private var deadlineText: String {
        guard let d = PromiseChecker.date(promise.deadline) else { return "No deadline" }
        if d < .now { return "Deadline\npassed" }
        let c = Calendar.current.dateComponents([.year, .month], from: .now, to: d)
        let months = (c.year ?? 0) * 12 + (c.month ?? 0)
        if months >= 24 { return "Deadline\n\(months / 12) years left" }
        if months >= 2 { return "Deadline\n\(months) months left" }
        let days = Calendar.current.dateComponents([.day], from: .now, to: d).day ?? 0
        return "Deadline\n\(days) day\(days == 1 ? "" : "s") left"
    }

    private struct TimelineEvent {
        let date: Date
        let title: String
        let detail: String?
        let done: Bool
        let tint: Color
    }

    /// The promise's life so far, oldest first: made, latest official figure, deadline.
    private var timeline: [TimelineEvent] {
        var evs: [TimelineEvent] = []
        if let d = PromiseChecker.date(promise.made) {
            evs.append(.init(date: d, title: "Promise made", detail: promise.election.map { "\($0) election" }, done: true, tint: .secondary))
        }
        if let d = check.asOf {
            evs.append(.init(date: d, title: "Latest official figure", detail: check.latest, done: true, tint: check.status.color))
        }
        if let d = PromiseChecker.date(promise.deadline) {
            let past = d < .now
            evs.append(.init(date: d, title: past ? "Deadline" : "Deadline ahead", detail: "Target: \(check.target)", done: past,
                             tint: past ? check.status.color : .secondary))
        }
        return evs.count > 1 ? evs.sorted { $0.date < $1.date } : []
    }

    private func timelineRow(_ ev: TimelineEvent, last: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ev.title).font(.subheadline.weight(.semibold))
                .foregroundStyle(ev.done ? .primary : .secondary)
            Text(PromiseChecker.dateLabel(ev.date) + (ev.detail.map { " · \($0)" } ?? ""))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 26)
        .padding(.bottom, last ? 0 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .topLeading) {
            VStack(spacing: 0) {
                Group {
                    if ev.done { Circle().fill(ev.tint) } else { Circle().strokeBorder(ev.tint, lineWidth: 2) }
                }
                .frame(width: 12, height: 12)
                .padding(.top, 4)
                if !last {
                    Rectangle().fill(Color.secondary.opacity(0.3)).frame(width: 2)
                }
            }
            .frame(width: 12)
        }
        .accessibilityElement(children: .combine)
    }

    /// Where the figure comes from: the tracker's own series, or the Economy figure's official publisher.
    /// "Latest figure: 30 Jun 2026 · published yearly".
    private var releaseText: String? {
        let series = (own ?? store.economyData?.promises?.series)?[promise.measure.series ?? ""]
        let cadence: String? = switch series?.freq {
        case "M": "published monthly"
        case "Q": "published quarterly"
        case "FY", "Y": "published yearly"
        case "irregular": "updated when it changes"
        default: nil
        }
        let latest = check.asOf.map { "Latest figure: \(PromiseChecker.dateLabel($0))" }
        let parts = [latest, cadence].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var dataSource: (name: String, url: URL?)? {
        let id = promise.measure.series ?? ""
        if let s = (own ?? store.economyData?.promises?.series)?[id] { return (s.source, s.url.flatMap(URL.init(string:))) }
        let name = store.economyData?.indicator(id)?.source ?? store.economyData?.sources[id] ?? EconomySources.publisher(for: id)
        return (name, EconomySources.url(for: id))
    }

    private var ruleText: String {
        switch check.status {
        case .unfinished:
            return "The government left office before the deadline, so the promise is judged on the official figures up to its last day, and can't be marked delivered or not."
        case .delivered, .notDelivered, .late:
            return promise.deadline == nil ? "With no deadline, a promise counts as delivered once the figure meets the target."
                : "After the deadline, the verdict uses the latest official figure for that date. \"Delivered late\" means it was missed at the deadline but has been met since."
        case .onTrack, .offTrack:
            return "Before the deadline, \"on track\" means progress is at least in line with a steady pace from when the promise was made to the target by the deadline (the tick on the gauge)."
        case .notYet:
            return "This promise has no deadline, so there's no pace to be on or off track against. It counts as delivered once the official figure meets the target."
        case .awaiting:
            if let date = PromiseChecker.date(promise.deadline), date < .now {
                return "The deadline has passed, but official figures for that date aren't out yet."
            }
            return "No official figure has been published since the promise was made, so it can't be judged yet. It will be once the next figure is out."
        }
    }

    /// Plain text with the verdict and every source, for sharing.
    private var shareText: String {
        var lines = ["\(promise.title): \(check.status.rawValue) (AusVotes Promise tracker)", ""]
        lines.append("Promised: \(promise.wording.map { "“\($0)” " } ?? "")\(promise.source)\(promise.sourceUrl.map { " \($0)" } ?? "")")
        if let d = dataSource {
            lines.append("Official figure: \(PromiseChecker.title(of: promise.measure.series, store: store, own: own)), \(d.name)\(d.url.map { " \($0.absoluteString)" } ?? "")")
        }
        lines.append("Latest: \(check.latest). Target: \(check.target)\(promise.deadline.map { " by \($0)" } ?? "").")
        lines.append(check.explanation)
        if let note = promise.measure.note, !note.isEmpty { lines.append("Note: \(note)") }
        return lines.joined(separator: "\n")
    }

    private func step<C: View>(_ n: Int, _ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.caption.weight(.bold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(Color.accentColor, in: .circle)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.subheadline.weight(.semibold))
                content().font(.caption).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 3)
    }

    private var askPrompt: AskAIPrompt {
        var facts = ["Promise: \(promise.title)"]
        if let w = promise.wording { facts.append("Wording: \(w)") }
        if let made = promise.made { facts.append("Made: \(made)\(promise.election.map { ", at the \($0) election" } ?? "")") }
        if let d = promise.deadline { facts.append("Deadline: \(d)") }
        facts += ["Target: \(check.target)", "Latest: \(check.latest)", "Status in the app: \(check.status.rawValue)", check.explanation]
        if let note = promise.measure.note { facts.append("Measurement note: \(note)") }
        return AskAIPrompt(question: "How is the federal government going on this election promise, what's driving progress, and what do supporters and critics say?",
                           context: facts, source: "official figures in the AusVotes app", title: promise.title)
    }
}

/// The top of a government's promise list: how many are delivered, a bar split by verdict, a legend that filters
/// the list, the bar key, and when the figures were last and will next be checked.
private struct PromiseSummary: View {
    let data: PromiseData
    let total: Int
    let counts: [PromiseCheck.Status: Int]
    @Binding var filter: PromiseCheck.Status?
    let updateText: String?

    private static let order: [PromiseCheck.Status] = [.delivered, .late, .onTrack, .notYet, .offTrack, .notDelivered, .unfinished, .awaiting]
    private var present: [(PromiseCheck.Status, Int)] { Self.order.compactMap { s in counts[s].flatMap { $0 > 0 ? (s, $0) : nil } } }
    private var delivered: Int { (counts[.delivered] ?? 0) + (counts[.late] ?? 0) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 6) {
                Circle().fill(data.partyValue.color).frame(width: 9, height: 9)
                Text("\(data.government) government's promises").font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // The headline number.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(delivered)").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                Text("of \(total) delivered").font(.title3.weight(.medium)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if total > 0 { breakdownBar }
            legend
            Divider()
            Text(data.isCurrent
                 ? "Promises with a number, checked against official figures. The same rules judge every promise."
                 : "This government has left office (\(data.years)). Its promises are judged only on the official figures up to its last day, by the same rules as every other government. \"Unfinished\" means it left before the deadline.")
                .font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // What each row's bar and tick mean.
            HStack(spacing: 6) {
                Capsule().fill(Color.accentColor).frame(width: 18, height: 6)
                Text("progress so far").font(.caption).foregroundStyle(.secondary)
                Rectangle().fill(Color.primary.opacity(0.7)).frame(width: 2, height: 12).padding(.leading, 8)
                Text("where it should be by now").font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if let updateText {
                Label(updateText, systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 6)
    }

    /// One bar split by verdict, in each verdict's colour.
    private var breakdownBar: some View {
        GeometryReader { geo in
            let gap = 2.0
            let usable = geo.size.width - gap * Double(max(0, present.count - 1))
            HStack(spacing: gap) {
                ForEach(present, id: \.0) { s, n in
                    Rectangle().fill(s.color)
                        .opacity(filter == nil || filter == s ? 1 : 0.3)
                        .frame(width: max(4, usable * Double(n) / Double(total)))
                }
            }
        }
        .frame(height: 12)
        .clipShape(.capsule)
        .accessibilityElement()
        .accessibilityLabel(present.map { "\($0.1) \($0.0.rawValue.lowercased())" }.joined(separator: ", "))
    }

    /// Each verdict with its count, two to a row; tap one to show only those promises, tap again for all.
    private var legend: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(present, id: \.0) { s, n in
                let on = filter == s
                Button { filter = on ? nil : s } label: {
                    HStack(spacing: 6) {
                        Circle().fill(s.color).frame(width: 8, height: 8)
                        Text(s.rawValue).font(.subheadline).lineLimit(1).minimumScaleFactor(0.85)
                        Spacer(minLength: 4)
                        Text("\(n)").font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(on ? s.color.opacity(0.22) : Color(.tertiarySystemFill), in: .rect(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? s.color : .clear, lineWidth: 1.5))
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
