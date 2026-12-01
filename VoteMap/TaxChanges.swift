import SwiftUI

/// Major tax changes by government (new taxes, rises, cuts, repeals), from tools/data/tax_changes.json via economy.json.
struct TaxChanges: Codable {
    struct Change: Codable, Identifiable {
        let id: String
        /// "federal" or a state's Jurisdiction raw value ("vic").
        let place: String
        /// When it took effect, "yyyy-mm-dd".
        let date: String
        /// "ALP", "COAL" or "NONE" (before today's parties).
        let party: String
        let government: String
        /// "new", "increase", "cut" or "repeal".
        let kind: String
        let title: String
        let detail: String
        let source: String
        let url: String?

        var year: String { String(date.prefix(4)) }
        /// The non-Labor side goes by different names: Coalition federally and in NSW, VIC and WA, LNP in Queensland,
        /// CLP in the NT, and Liberal in SA, Tasmania and the ACT.
        var partyName: String {
            switch party {
            case "ALP": return "Labor"
            case "COAL":
                switch place {
                case "qld": return "LNP"
                case "nt": return "CLP"
                case "sa", "tas", "act": return "Liberal"
                default: return "Coalition"
                }
            default: return "Before today's parties"
            }
        }
        var partyColor: Color { party == "ALP" ? Party.ALP.color : party == "COAL" ? Party.coalition.color : .gray }
        var kindLabel: String {
            switch kind {
            case "new": "New tax"
            case "increase": "Increase"
            case "cut": "Tax cut"
            case "repeal": "Abolished"
            default: kind.capitalized
            }
        }
        var kindSymbol: String {
            switch kind {
            case "new": "plus.circle.fill"
            case "increase": "arrow.up.circle.fill"
            case "cut": "arrow.down.circle.fill"
            case "repeal": "xmark.circle.fill"
            default: "circle.fill"
            }
        }
        var placeName: String { place == "federal" ? "Federal" : (Jurisdiction(rawValue: place)?.shortLabel ?? place.uppercased()) }
    }
    let note: String
    let changes: [Change]

    /// Federal and, when given, one state's changes, newest first.
    func list(state: String?) -> [Change] {
        changes.filter { $0.place == "federal" || $0.place == state }.sorted { $0.date > $1.date }
    }
    /// Federal, then the states and territories in the app's usual order, where there are entries.
    var places: [String] {
        let have = Set(changes.map(\.place))
        return Jurisdiction.allCases.map(\.rawValue).filter { have.contains($0) }
    }
}

/// Home: the newest tax changes. Home draws the section header (like Who governs); tapping opens the timeline.
struct TaxChangesCard: View {
    let taxes: TaxChanges
    /// The state picked on Home's economy glance (shared with the Economy page), or nil for Australia.
    let state: String?
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(taxes.list(state: state).prefix(3))) { c in TaxChangeRow(change: c, compact: true) }
            }
            .padding()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 22, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

private struct TaxChangeRow: View {
    let change: TaxChanges.Change
    var compact = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: change.kindSymbol).foregroundStyle(change.partyColor).font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                Text(change.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text("\(change.year) · \(change.placeName) · \(change.government) (\(change.partyName)) · \(change.kindLabel)")
                    .font(.caption).foregroundStyle(.secondary)
                if !compact {
                    Text(change.detail).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        if let s = change.url, let url = URL(string: s) {
                            Link(destination: url) {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Image(systemName: "building.columns")
                                    Text(change.source).multilineTextAlignment(.leading)
                                }
                                .font(.caption)
                            }
                        }
                        AskAIButton(prompt: askPrompt, showsTitle: true)
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
    }

    /// The question for Ask AI about this tax change.
    private var askPrompt: AskAIPrompt {
        let place = change.place == "federal" ? "Australia (federal)" : (Jurisdiction(rawValue: change.place)?.label ?? change.place.uppercased())
        return AskAIPrompt(
            question: "Explain this tax change in \(place): what it does, who pays or benefits, why the \(change.government) \(change.partyName) government made it, and what supporters and critics said.",
            context: ["\(change.kindLabel): \(change.title)", "When: \(change.date)", "Government: \(change.government) (\(change.partyName))",
                      "Details: \(change.detail)", "Source: \(change.source)"])
    }
}

/// The full timeline: federal or a state, optionally one party, newest first.
struct TaxChangesView: View {
    let taxes: TaxChanges
    @State var place: String
    @State private var party = "all"

    init(taxes: TaxChanges, initialPlace: String) {
        self.taxes = taxes
        _place = State(initialValue: taxes.places.contains(initialPlace) ? initialPlace : "federal")
    }

    var body: some View {
        let rows = taxes.changes.filter { $0.place == place && (party == "all" || $0.party == party) }.sorted { $0.date > $1.date }
        List {
            Section {
                // Federal, then each state and territory with entries, as chips that scroll sideways.
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(taxes.places, id: \.self) { p in
                            let selected = p == place
                            Button { place = p } label: {
                                Text(p == "federal" ? "Federal" : (Jurisdiction(rawValue: p)?.shortLabel ?? p.uppercased()))
                                    .font(.subheadline.weight(.medium))
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(selected ? Color.accentColor : Color(.tertiarySystemFill), in: .capsule)
                                    .foregroundStyle(selected ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
                .scrollClipDisabled()
                Picker("Party", selection: $party) {
                    Text("Both parties").tag("all")
                    Text("Labor").tag("ALP")
                    Text("Liberal/National").tag("COAL")
                }
                .pickerStyle(.segmented)
                // Each icon right beside its word (a List gives Labels a wide icon column).
                HStack(spacing: 14) {
                    ForEach(["new", "increase", "cut", "repeal"], id: \.self) { k in
                        let sample = TaxChanges.Change(id: k, place: "", date: "", party: "NONE", government: "", kind: k,
                                                       title: "", detail: "", source: "", url: nil)
                        HStack(spacing: 4) {
                            Image(systemName: sample.kindSymbol)
                            Text(sample.kindLabel)
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).fixedSize()
                    }
                }
            } footer: {
                Text("Icons are coloured by the party in government: red for Labor, blue for the Liberals, Nationals, LNP or CLP, grey for before today's parties.")
            }
            Section {
                if rows.isEmpty {
                    Text("No changes listed for this choice.").foregroundStyle(.secondary)
                }
                ForEach(rows) { c in TaxChangeRow(change: c).padding(.vertical, 4) }
            } footer: {
                Text(taxes.note)
            }
        }
        .navigationTitle("Tax changes")
        .navigationBarTitleDisplayMode(.inline)
    }
}


/// The Tax changes section (Home tile or tab): the full timeline, starting with the state picked on Home.
struct TaxesScreen: View {
    var embedded = false
    @Environment(DataStore.self) private var store
    @AppStorage("economy.region") private var region = ""

    var body: some View {
        StackRoot(embedded: embedded) {
            if let taxes = store.economyData?.taxChanges, !taxes.changes.isEmpty {
                TaxChangesView(taxes: taxes, initialPlace: region.isEmpty ? "federal" : region)
            } else {
                ContentUnavailableView("No tax changes yet", systemImage: "building.columns",
                                       description: Text("They'll appear after the next data update."))
            }
        }
    }
}
