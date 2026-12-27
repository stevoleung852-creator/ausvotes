import SwiftUI
import Charts

private struct DisclosureData: Decodable {
    struct Gift: Decodable, Identifiable {
        let party, year, donor, sector: String
        let amount: Int
        let seen: String?
        var id: String { "\(year)|\(party)|\(donor)" }
    }
    struct Expense: Decodable {
        let party, year: String
        let amount: Int
    }
    let gifts: [Gift]
    let expenses: [Expense]
    let giftsChecked, expensesChecked: String
}

private func money(_ dollars: Int) -> String {
    dollars.formatted(.currency(code: "AUD").precision(.fractionLength(0)).locale(Locale(identifier: "en_AU")))
}

private struct FundingRow: Identifiable {
    let id: String
    let total: Int
    static func sum<T>(_ rows: [T], by key: KeyPath<T, String>, value: KeyPath<T, Int>) -> [FundingRow] {
        var totals = [String: Int]()
        for row in rows { totals[row[keyPath: key], default: 0] += row[keyPath: value] }
        let result = totals.map { FundingRow(id: $0.key, total: $0.value) }
        return result.sorted { a, b in
            if a.total == b.total { return a.id < b.id }
            return a.total > b.total
        }
    }
}

private struct FundingBar: View {
    let row: FundingRow
    let largest: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            LabeledContent(row.id, value: money(row.total))
                .font(.subheadline.weight(.medium)).monospacedDigit()
            ProgressView(value: Double(row.total), total: Double(max(largest, 1)))
                .tint(.teal).accessibilityHidden(true)
        }
        .padding(.vertical, 4)
    }
}

struct DonationsScreen: View {
    let embedded: Bool
    @State private var data: DisclosureData?
    @State private var mode = Mode.party
    @State private var year: String?
    @State private var sector = "All"
    @State private var selectedParty: String?
    @State private var query = ""
    @State private var offline = false

    private enum Mode: String, CaseIterable {
        case party = "Parties", donor = "Donors", spending = "Spending", latest = "Updates"
    }

    var body: some View {
        StackRoot(embedded: embedded) {
            List {
                if let data {
                    Picker("View", selection: $mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .onChange(of: mode) { old, new in
                        if old == .spending || new == .spending { year = nil; selectedParty = nil }
                        query = ""
                    }
                    if mode == .latest {
                        recent(data)
                    } else {
                        analysis(data)
                    }
                    sources(data)
                } else if offline {
                    ContentUnavailableView("Disclosures unavailable", systemImage: "wifi.exclamationmark",
                                           description: Text("Pull down to try again."))
                } else {
                    ProgressView("Loading disclosures")
                }
            }
            .navigationTitle("Political Donations")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search donors or parties")
            .task {
                data = await load()
                await refresh()
            }
            .refreshable { await refresh() }
        }
    }

    private func load() async -> DisclosureData? {
        await Task.detached(priority: .userInitiated) {
            DataStore.loadNewest("donations.json", as: DisclosureData.self)
        }.value
    }

    private func refresh() async {
        do {
            try await RemoteData.sync(["donations.json"])
            if let updated = await load() { data = updated }
            offline = data == nil
        } catch { if !Task.isCancelled { offline = true } }
    }

    @ViewBuilder private func analysis(_ data: DisclosureData) -> some View {
        let spending = mode == .spending
        let pool = data.gifts.filter { (sector == "All" || $0.sector == sector) && (selectedParty == nil || $0.party == selectedParty) }
        let totals = (spending ? FundingRow.sum(data.expenses, by: \.year, value: \.amount)
                      : FundingRow.sum(pool, by: \.year, value: \.amount)).sorted { $0.id < $1.id }
        let chosen = totals.first(where: { $0.id == year }) ?? totals.last
        let gifts = pool.filter { $0.year == chosen?.id }
        let expenses = data.expenses.filter { $0.year == chosen?.id }
        let ranking = spending ? FundingRow.sum(expenses, by: \.party, value: \.amount)
            : FundingRow.sum(gifts, by: mode == .party ? \.party : \.donor, value: \.amount)

        Section {
            if !spending {
                Picker("Donor type", selection: $sector) {
                    Text("All donors").tag("All")
                    Text("Companies").tag("Company")
                    Text("Unions").tag("Union")
                    Text("Other or unknown").tag("Other")
                }
                Picker("Recipient", selection: $selectedParty) {
                    Text("All parties").tag(String?.none)
                    ForEach(Set(data.gifts.map(\.party)).sorted(), id: \.self) { Text($0).tag(Optional($0)) }
                }
            }
            if let chosen {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(spending ? "Election spending" : "Reported gifts").font(.subheadline.weight(.semibold))
                        Spacer()
                        Menu {
                            ForEach(totals.reversed()) { entry in
                                Button(entry.id) { year = entry.id }
                            }
                        } label: {
                            Label(chosen.id, systemImage: "calendar").font(.subheadline.weight(.semibold))
                        }
                    }
                    Text(money(chosen.total)).font(.largeTitle.bold()).monospacedDigit().minimumScaleFactor(0.7)
                    Chart(totals) { entry in
                        BarMark(x: .value("Year", entry.id), y: .value("AUD", entry.total), width: .ratio(0.7))
                            .foregroundStyle(entry.id == chosen.id ? Color.teal : Color.teal.opacity(0.36))
                            .cornerRadius(4)
                            .accessibilityValue(money(entry.total))
                    }
                    .chartXAxis {
                        AxisMarks(values: totals.enumerated().compactMap { i, v in
                            totals.count < 7 || i.isMultiple(of: 3) ? v.id : nil
                        }) { value in
                            AxisValueLabel {
                                if let year = value.as(String.self) {
                                    Text(year.count == 7 ? String(year.dropFirst(2)) : year)
                                        .font(.caption2).fixedSize()
                                }
                            }
                        }
                    }
                    .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                        AxisGridLine()
                        AxisValueLabel { if let n = value.as(Int.self) { Text(n.formatted(.number.notation(.compactName))) } }
                    } }
                    .frame(height: 168)
                    .pressAndHoldSelection($year)
                    Text("Tap a bar or choose a year above.").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            } else {
                Text("No matching disclosures for these filters.").foregroundStyle(.secondary)
            }
        } footer: {
            Text(spending
                 ? "Federal election spending reported by candidates and Senate groups, grouped by party. Central party campaign expenses are excluded."
                 : "Annual donations reported by political parties to the AEC. State branches are combined. Reporting thresholds vary by year. Donor types are estimates from names and may be incomplete.")
        }
        Section(mode == .donor ? "Largest disclosed donors" : "By party") {
            let matched = ranking.filter { query.isEmpty || $0.id.localizedStandardContains(query) }
            ForEach(matched) { row in
                if spending {
                    FundingBar(row: row, largest: ranking.first?.total ?? 0)
                } else {
                    NavigationLink {
                        DisclosureBreakdown(name: row.id, byParty: mode == .party, year: chosen?.id ?? "",
                                            items: gifts.filter { (mode == .party ? $0.party : $0.donor) == row.id })
                    } label: {
                        FundingBar(row: row, largest: ranking.first?.total ?? 0)
                    }
                    .buttonStyle(.plain)
                }
            }
            if matched.isEmpty { Text("No matching records").foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private func recent(_ data: DisclosureData) -> some View {
        let changes = data.gifts.filter { $0.seen != nil }.sorted { ($0.seen ?? "") > ($1.seen ?? "") }
        let latest = changes.isEmpty ? data.gifts.filter { $0.year == data.gifts.first?.year } : changes
        Section {
            ForEach(latest.filter { query.isEmpty || $0.donor.localizedStandardContains(query) || $0.party.localizedStandardContains(query) }) { gift in
                VStack(alignment: .leading, spacing: 4) {
                    Text(gift.donor).font(.headline)
                    LabeledContent(gift.party, value: money(gift.amount)).font(.subheadline)
                    Text([gift.year, gift.seen.map { "Change detected \($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text(changes.isEmpty ? "Latest annual returns · \(data.gifts.first?.year ?? "")" : "New and amended annual totals")
        } footer: {
            Text("Updates reflect changes AusVotes detects in AEC returns. The date shown is when the data changed in AusVotes.")
        }
    }

    private func sources(_ data: DisclosureData) -> some View {
        Section {
            Link("AEC Transparency Register", destination: URL(string: "https://transparency.aec.gov.au/Download")!)
            Link("Federal disclosure reforms", destination: URL(string: "https://www.aec.gov.au/FAQs/disclosure-legislation-changes.htm")!)
        } footer: {
            Text((offline ? "Showing saved data. " : "") + "AEC annual returns checked \(data.giftsChecked). Election returns checked \(data.expensesChecked). Names follow the filings. Different spellings can appear separately.")
        }
    }
}

private struct DisclosureBreakdown: View {
    let name: String
    let byParty: Bool
    let year: String
    let items: [DisclosureData.Gift]
    @State private var query = ""

    var body: some View {
        List {
            Section(year) {
                Text(name).font(.headline)
                Text(money(items.reduce(0) { $0 + $1.amount })).font(.title.bold())
            }
            Section(byParty ? "Donors" : "Recipients") {
                ForEach(items.filter { query.isEmpty || $0.party.localizedStandardContains(query) || $0.donor.localizedStandardContains(query) }) { gift in
                    LabeledContent(byParty ? gift.donor : gift.party, value: money(gift.amount))
                }
            }
        }
        .navigationTitle("Disclosed gifts")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query)
    }
}
