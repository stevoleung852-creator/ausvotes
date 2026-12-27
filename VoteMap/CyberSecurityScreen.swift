import Charts
import SwiftUI

/// Only relative ACSC paths come from the feed. Reporting and hotline destinations are fixed.
private let acsc = URL(string: "https://www.cyber.gov.au")!

private struct CyberSnapshot: Decodable {
    struct Year: Decodable, Identifiable {
        let start, reports, small, medium, large: Int
        let overall: Int?
        let path, qualifier: String
        var id: Int { start }
        var label: String { "\(start)–\((start + 1) % 100)" }
        var shortLabel: String { "\(start % 100)–\((start + 1) % 100)" }
    }

    struct Bulletin: Decodable, Identifiable {
        let path, title, published: String
        var id: String { path }
        var isAlert: Bool { path.hasPrefix("/alert/") }
        var date: Date? { try? Date(published, strategy: .iso8601) }
    }

    struct Feed: Decodable {
        let updated: String
        let items: [Bulletin]
    }

    let years: [Year]
    let alerts, advisories: Feed
    var bulletins: [Bulletin] {
        (alerts.items + advisories.items).sorted { $0.published > $1.published }
    }
    var updated: Date? {
        try? Date(max(alerts.updated, advisories.updated), strategy: .iso8601)
    }
}

struct CyberSecurityScreen: View {
    let embedded: Bool
    @Environment(\.scenePhase) private var scene
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var snapshot = DataStore.loadNewest("cyber.json", as: CyberSnapshot.self)
    @State private var failed = false
    @State private var refreshing = false
    @AppStorage(CyberChecklist.key) private var completed = 0

    var body: some View {
        StackRoot(embedded: embedded) {
            List {
                help
                Section {
                    NavigationLink {
                        CyberChecklist()
                    } label: {
                        HStack {
                            Label("Business checklist", systemImage: "checklist")
                            Spacer()
                            Text(CyberChecklist.progress(completed))
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    NavigationLink {
                        CyberGovernment()
                    } label: {
                        Label("Laws, funding and votes", systemImage: "building.columns")
                    }
                }
                Section {
                    if let snapshot, !snapshot.bulletins.isEmpty {
                        ForEach(snapshot.bulletins.prefix(2)) { bulletin in
                            BulletinRow(item: bulletin)
                        }
                        NavigationLink("All alerts and advisories") {
                            BulletinList(snapshot: snapshot)
                        }
                    } else {
                    Link("Read alerts and advisories", destination: acsc.appending(path: "alerts-and-advisories"))
                    }
                } header: {
                    Text("Australian Cyber Security Centre")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        if let date = snapshot?.updated {
                            Text("Feed updated \(date.formatted(date: .abbreviated, time: .shortened))")
                        }
                        if failed {
                            Label("Couldn’t refresh. Pull down to try again.", systemImage: "wifi.exclamationmark")
                        }
                    }
                }
                if let years = snapshot?.years, !years.isEmpty {
                    Section("Cybercrime in Australia") {
                        CyberTrends(years: years)
                    }
                }
                Section {
                    Link("Visit cyber.gov.au", destination: acsc)
                } footer: {
                    Text("The Australian Cyber Security Centre (ACSC) is part of the Australian Signals Directorate. It publishes the alerts, annual reports and business guides used here.")
                }
            }
            .navigationTitle("Cyber Security")
            .refreshable { await refresh() }
            .task(id: scene) {
                guard scene == .active else { return }
                while !Task.isCancelled {
                    await refresh()
                    try? await Task.sleep(for: .seconds(600))
                }
            }
        }
    }

    private func refresh() async {
        guard RemoteData.isConfigured, !refreshing else { return }
        refreshing = true
        defer { refreshing = false }
        do {
            try await RemoteData.sync(["cyber.json"])
            guard let data = DataStore.loadNewest("cyber.json", as: CyberSnapshot.self) else {
                failed = true
                return
            }
            snapshot = data
            failed = false
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private var help: some View {
        Section {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                Link(destination: acsc.appending(path: "submit-a-report")) {
                    action("ReportCyber", detail: "Report online", icon: "arrow.up.right.square.fill")
                }
                .environment(\.openURL, OpenURLAction { _ in .systemAction })
                Link(destination: URL(string: "tel:1300292371")!) {
                    action("1300 292 371", detail: "24/7 hotline", icon: "phone.fill")
                }
                .accessibilityLabel("Call the Australian Cyber Security Hotline, 1300 CYBER1, available 24 hours")
            }
            .buttonStyle(.plain)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        } footer: {
            Text("Reports go directly to cyber.gov.au. AusVotes never receives your incident details.")
        }
    }

    private func action(_ title: String, detail: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: icon).font(.title2).foregroundStyle(Color(hex: 0x98F1E1)).padding(.bottom, 4)
            Text(title).font(.headline).minimumScaleFactor(0.85)
            Text(detail).font(.subheadline).foregroundStyle(.white.opacity(0.9))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(16)
        .background(LinearGradient(colors: [Color(hex: 0x08636D), Color(hex: 0x103954)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: .rect(cornerRadius: 18))
    }
}

private struct BulletinRow: View {
    let item: CyberSnapshot.Bulletin

    var body: some View {
        Link(destination: acsc.appending(path: item.path)) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label(item.isAlert ? "Alert" : "Advisory",
                          systemImage: item.isAlert ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .foregroundStyle(item.isAlert ? Color.orange : .blue)
                        .fontWeight(.semibold)
                    if let date = item.date {
                        Text(date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right").foregroundStyle(.secondary)
                }
                .font(.caption)
                Text(item.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct BulletinList: View {
    let snapshot: CyberSnapshot
    @State private var filter = 0

    var body: some View {
        List {
            Picker("Type", selection: $filter) {
                Text("All").tag(0)
                Text("Alerts").tag(1)
                Text("Advisories").tag(2)
            }
            .pickerStyle(.segmented)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            Section {
                Link("Get ACSC email alerts", destination: acsc.appending(path: "sign-up-for-alerts"))
                Link("Full ACSC archive", destination: acsc.appending(path: "alerts-and-advisories"))
            }
            Section("ASD’s Australian Cyber Security Centre") {
                ForEach(snapshot.bulletins.filter { filter == 0 || $0.isAlert == (filter == 1) }) {
                    BulletinRow(item: $0)
                }
            }
        }
        .navigationTitle("Alerts and advisories")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CyberTrends: View {
    typealias Year = CyberSnapshot.Year
    enum Metric: String, CaseIterable {
        case reports = "National reports"
        case small = "Small business"
        case medium = "Medium business"
        case large = "Large business"

        func value(_ year: Year) -> Int {
            switch self {
            case .reports: year.reports
            case .small: year.small
            case .medium: year.medium
            case .large: year.large
            }
        }
    }

    let years: [Year]
    @State private var metric = Metric.small
    @State private var selection: String?

    var body: some View {
        if let year = years.first(where: { $0.shortLabel == selection }) ?? years.last {
            VStack(alignment: .leading, spacing: 12) {
                Picker("Compare", selection: $metric) {
                    ForEach(Metric.allCases, id: \.self) { Text($0.rawValue) }
                }
                .pickerStyle(.menu)
                .buttonStyle(.bordered)

                VStack(alignment: .leading, spacing: 3) {
                    Text(metric == .reports ? "Reports to ReportCyber" : "Average cost per report")
                        .foregroundStyle(.secondary).font(.subheadline)
                    Text(amount(year)).font(.largeTitle.bold()).monospacedDigit()
                    Text("FY \(year.label)\(comparison(year))").font(.subheadline.weight(.medium))
                }
                .accessibilityElement(children: .combine)
                Chart(years) { row in
                    BarMark(x: .value("Financial year", row.shortLabel),
                            y: .value(metric.rawValue, metric.value(row)), width: .ratio(0.65))
                        .foregroundStyle(row.id == year.id ? Color.teal : Color.teal.opacity(0.35))
                        .cornerRadius(5)
                        .accessibilityLabel(row.label)
                        .accessibilityValue(amount(row))
                }
                .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) }
                .pressAndHoldSelection($selection)
                .frame(height: 174)
                Text("Tap a bar to compare years. Costs are self-reported in Australian dollars. National counts include individuals and use the ACSC’s rounded figures.")
                    .foregroundStyle(.secondary).font(.caption)
                if let overall = year.overall {
                    Divider()
                    LabeledContent("All businesses", value: "$\(overall.formatted())")
                        .font(.subheadline.weight(.semibold))
                    Text("Average cost per business report\(change(overall, from: years.first { $0.start == year.start - 1 }?.overall, year: year))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Link("ASD annual report \(year.label) ↗", destination: acsc.appending(path: year.path))
                    .font(.footnote.weight(.medium))
            }
            .padding(.vertical, 6)
        }
    }

    private func amount(_ year: Year) -> String {
        let prefix = metric == .reports ? year.qualifier + " " : "$"
        return prefix + metric.value(year).formatted()
    }

    private func comparison(_ year: Year) -> String {
        let prior = years.first { $0.start == year.start - 1 }
        return change(metric.value(year), from: prior.map(metric.value), year: year)
    }

    private func change(_ value: Int, from prior: Int?, year: Year) -> String {
        guard let prior, prior > 0 else { return "" }
        let rate = Double(value) / Double(prior) - 1
        let delta = abs(rate).formatted(.percent.precision(.fractionLength(0...1)))
        let direction = rate == 0 ? "Unchanged" : "\(rate < 0 ? "Down" : "Up") \(delta)"
        return " · \(direction) from \((year.start - 1) % 100)–\(year.start % 100)"
    }
}
