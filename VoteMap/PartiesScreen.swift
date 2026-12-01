import SwiftUI

/// Every party with a federal MP or senator (plus a few minor ones), with links to its official website.
struct PartiesScreen: View {
    @Environment(DataStore.self) private var store
    var embedded = false

    private let order: [Party] = [.ALP, .LIB, .NAT, .LNP, .GRN, .ONP, .CLP, .KAP, .JLN, .UAP, .SFF, .CA]

    var body: some View {
        StackRoot(embedded: embedded) {
            List {
                Section {
                    ForEach(order) { party in
                        PartyRow(party: party, house: houseSeats[party] ?? 0, members: members[party] ?? 0)
                    }
                } header: {
                    Text("Read each party's own policies")
                } footer: {
                    Text("The globe opens the party's official website and the page icon its policies. \"In Parliament now\" counts current federal MPs and senators; House seats are from the 2025 federal election.")
                }

                Section {
                    Label("Independents don't have a party website. Search for an independent MP by name to find their own site.",
                          systemImage: "person.fill.questionmark")
                        .font(.footnote)
                }
            }
            .navigationTitle("Parties")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    /// House of Representatives seats won at the 2025 federal election.
    private var houseSeats: [Party: Int] {
        let e = store.election("fed-2025")
        return Dictionary(uniqueKeysWithValues: (e?.summary ?? []).map { ($0.party, $0.seats) })
    }

    /// Current federal MPs and senators per party (They Vote For You).
    private var members: [Party: Int] {
        Dictionary(grouping: store.policyData?.people ?? [], by: \.party).mapValues(\.count)
    }
}

/// One party: a badge in its colour, its name and seats, and round buttons for its website and policies.
private struct PartyRow: View {
    let party: Party
    let house: Int
    let members: Int

    var body: some View {
        HStack(spacing: 12) {
            Text(party.rawValue)
                .font(.system(.footnote, design: .rounded).weight(.heavy))
                .minimumScaleFactor(0.6).lineLimit(1)
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
                .frame(width: 46, height: 46)
                .background(party.color.gradient, in: .rect(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(party.name).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                if let url = party.website {
                    linkButton(url, symbol: "globe", label: "\(party.name) website")
                }
                if let url = party.policiesPage {
                    linkButton(url, symbol: "doc.text", label: "\(party.name) policies")
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
    }

    private func linkButton(_ url: URL, symbol: String, label: String) -> some View {
        Link(destination: url) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(party.color)
                .frame(width: 40, height: 40)
                .background(party.color.opacity(0.16), in: .circle)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
    }

    private var detail: String {
        var parts: [String] = []
        if members > 0 { parts.append("\(members) in Parliament now") }
        if house > 0 { parts.append("won \(house) House \(house == 1 ? "seat" : "seats") in 2025") }
        if party.website == nil { parts.append("no official website found") }
        return parts.isEmpty ? "No federal MPs" : parts.joined(separator: " · ")
    }
}
