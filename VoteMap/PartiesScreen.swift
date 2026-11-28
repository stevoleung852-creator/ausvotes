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
                    Text("Links open the party's official website. Seats are from the 2025 federal election; members are current federal MPs and senators.")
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

private struct PartyRow: View {
    let party: Party
    let house: Int
    let members: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 3).fill(party.color).frame(width: 6, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(party.name).font(.headline)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                if let url = party.website {
                    Link(destination: url) {
                        Label("Website", systemImage: "globe")
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let url = party.policiesPage {
                    Link(destination: url) {
                        Label("Policies", systemImage: "doc.text")
                    }
                    .buttonStyle(.borderedProminent)
                }
                if party.website == nil {
                    Text("No official website found").font(.caption).foregroundStyle(Color.secondary)
                }
            }
            .font(.subheadline.weight(.semibold))
            .tint(party.color)
            .foregroundStyle(.white)
        }
        .padding(.vertical, 4)
    }

    private var detail: String {
        var parts: [String] = []
        if house > 0 { parts.append("\(house) House \(house == 1 ? "seat" : "seats") in 2025") }
        if members > 0 { parts.append("\(members) in Parliament now") }
        return parts.isEmpty ? "No federal MPs" : parts.joined(separator: " · ")
    }
}
