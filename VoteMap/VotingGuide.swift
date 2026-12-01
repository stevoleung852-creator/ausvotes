import SwiftUI

/// How each parliament is elected: the lower house (where government is formed) and the upper house (which reviews
/// laws), or a single house. Shown from the Results screen and each seat page.
struct VotingGuide {
    struct House {
        let name: String
        let role: String
        let members: String
        let howYouVote: String
        let howSeatsAreWon: String
    }
    let lower: House
    let upper: House?
    /// Why there's no upper house, where there isn't one.
    let noUpper: String?

    private static let preferential = "Each seat elects one member. If nobody gets more than half the first preferences, the candidate with the fewest votes is knocked out and their votes go to each voter's next choice, until someone has a majority. This is the \"two-candidate preferred\" count shown in results."
    private static let proportional = "Members are elected in proportion to the vote. A candidate needs a \"quota\" (a set share of the votes) to win; surplus votes and votes for knocked-out candidates pass on to voters' next choices until every seat is filled. Results take weeks to finalise."
    private static let hareClark = "Each electorate elects several members by proportional representation (the Hare-Clark system). A candidate needs a quota of the votes; surplus votes and votes for knocked-out candidates pass on to voters' next choices until every seat is filled."
    private static let upperRole = "Reviews and votes on laws passed by the lower house. Governments often don't have a majority here, so they need other parties' or independents' votes to pass laws."
    private static let upperVote = "Above the line you number parties; below the line you number individual candidates. The ballot paper says how many boxes you must number."
    private static let lowerRole = "The party or coalition with a majority of seats forms government, and its leader becomes"

    static func `for`(_ j: Jurisdiction) -> VotingGuide {
        switch j {
        case .federal:
            return .init(lower: .init(name: "House of Representatives", role: "\(lowerRole) prime minister.", members: "150 members, one for each electorate (division). 76 seats are needed for a majority.",
                                      howYouVote: "Number every box in order of preference.", howSeatsAreWon: preferential),
                         upper: .init(name: "Senate", role: upperRole, members: "76 senators: 12 for each state and 2 for each territory. At a normal election half of each state's senators (6) and both territory senators are elected.",
                                      howYouVote: "Above the line, number at least 6 parties; below the line, number at least 12 candidates.", howSeatsAreWon: proportional),
                         noUpper: nil)
        case .nsw:
            return .init(lower: .init(name: "Legislative Assembly", role: "\(lowerRole) premier.", members: "93 members, one for each electorate (district).",
                                      howYouVote: "Number at least one box: you can just vote 1, or number more boxes to give preferences (optional preferential voting).", howSeatsAreWon: preferential),
                         upper: .init(name: "Legislative Council", role: upperRole, members: "42 members elected across the whole state for eight years. Half (21) are elected at each election.",
                                      howYouVote: upperVote, howSeatsAreWon: proportional),
                         noUpper: nil)
        case .vic:
            return .init(lower: .init(name: "Legislative Assembly", role: "\(lowerRole) premier.", members: "88 members, one for each electorate (district). 45 seats are needed for a majority.",
                                      howYouVote: "Number every box in order of preference.", howSeatsAreWon: preferential),
                         upper: .init(name: "Legislative Council", role: upperRole, members: "40 members: 5 for each of 8 regions, all elected at each election.",
                                      howYouVote: upperVote, howSeatsAreWon: proportional),
                         noUpper: nil)
        case .qld:
            return .init(lower: .init(name: "Legislative Assembly", role: "\(lowerRole) premier.", members: "93 members, one for each electorate.",
                                      howYouVote: "Number every box in order of preference.", howSeatsAreWon: preferential),
                         upper: nil, noUpper: "Queensland has only one house. Its Legislative Council was abolished in 1922, so laws pass with a vote of the Legislative Assembly alone.")
        case .wa:
            return .init(lower: .init(name: "Legislative Assembly", role: "\(lowerRole) premier.", members: "59 members, one for each electorate (district).",
                                      howYouVote: "Number every box in order of preference.", howSeatsAreWon: preferential),
                         upper: .init(name: "Legislative Council", role: upperRole, members: "37 members elected across the whole state, all at each election (from 2025; before that, by region).",
                                      howYouVote: upperVote, howSeatsAreWon: proportional),
                         noUpper: nil)
        case .sa:
            return .init(lower: .init(name: "House of Assembly", role: "\(lowerRole) premier.", members: "47 members, one for each electorate (district).",
                                      howYouVote: "Number the boxes in order of preference.", howSeatsAreWon: preferential),
                         upper: .init(name: "Legislative Council", role: upperRole, members: "22 members elected across the whole state for eight years. Half (11) are elected at each election.",
                                      howYouVote: upperVote, howSeatsAreWon: proportional),
                         noUpper: nil)
        case .tas:
            return .init(lower: .init(name: "House of Assembly", role: "\(lowerRole) premier.", members: "35 members: 7 for each of 5 electorates (divisions).",
                                      howYouVote: "Number at least 7 boxes in order of preference.", howSeatsAreWon: hareClark),
                         upper: .init(name: "Legislative Council", role: upperRole, members: "15 members, one for each division, elected for six years. Two or three divisions vote each May, separately from the House of Assembly election.",
                                      howYouVote: "Number at least 3 boxes in order of preference.", howSeatsAreWon: preferential),
                         noUpper: nil)
        case .act:
            return .init(lower: .init(name: "Legislative Assembly", role: "\(lowerRole) chief minister.", members: "25 members: 5 for each of 5 electorates.",
                                      howYouVote: "Number at least 5 boxes in order of preference.", howSeatsAreWon: hareClark),
                         upper: nil, noUpper: "The ACT has only one house, the Legislative Assembly, which makes laws on its own.")
        case .nt:
            return .init(lower: .init(name: "Legislative Assembly", role: "\(lowerRole) chief minister.", members: "25 members, one for each electorate.",
                                      howYouVote: "Number the boxes in order of preference.", howSeatsAreWon: preferential),
                         upper: nil, noUpper: "The Northern Territory has only one house, the Legislative Assembly, which makes laws on its own.")
        }
    }
}

/// The guide for one parliament: both houses side by side in plain words.
struct VotingGuideView: View {
    let jurisdiction: Jurisdiction
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let g = VotingGuide.for(jurisdiction)
        NavigationStack {
            List {
                Section {
                    Text(g.upper == nil
                         ? "\(jurisdiction.label) has one house of parliament. Every member is elected at the same election."
                         : "\(jurisdiction.label) has two houses of parliament, and you vote for both at the same election, on two ballot papers.")
                    Text(g.upper == nil ? "Results in this app show this house." : "Results in this app show the lower house (\(g.lower.name)), where government is formed. Where the upper house count is available, switch to it at the top of Results.")
                        .foregroundStyle(.secondary)
                }
                house(g.lower, title: g.upper == nil ? g.lower.name : "Lower house: \(g.lower.name)", symbol: "building.columns")
                if let u = g.upper {
                    house(u, title: "Upper house: \(u.name)", symbol: "building.columns.fill")
                } else if let why = g.noUpper {
                    Section("No upper house") { Text(why) }
                }
            }
            .navigationTitle("How voting works")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func house(_ h: VotingGuide.House, title: String, symbol: String) -> some View {
        Section {
            row("What it does", h.role)
            row("Members", h.members)
            row("How you vote", h.howYouVote)
            row("How seats are won", h.howSeatsAreWon)
        } header: {
            Label(title, systemImage: symbol)
        }
    }

    private func row(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text(text).font(.subheadline)
        }
        .padding(.vertical, 2)
    }
}

/// A row that opens the guide: "How voting works · Lower and upper house".
struct VotingGuideButton: View {
    let jurisdiction: Jurisdiction
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            HStack {
                Image(systemName: "questionmark.circle").foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("How voting works").font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    Text(VotingGuide.for(jurisdiction).upper == nil ? "One house of parliament" : "Lower house and upper house")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showing) { VotingGuideView(jurisdiction: jurisdiction) }
    }
}
