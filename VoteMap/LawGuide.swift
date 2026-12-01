import SwiftUI

// Plain-English help for people new to politics: what each kind of vote means, whether a bill became law,
// and a short guide to how a law is made.

/// What kind of vote this was (worked out by tools/build_data.py from the question that was put).
enum VoteKind: String, CaseIterable, Identifiable {
    case secondReading, readingAmendment, amendment, thirdReading, bill, disallowance
    case procedure, documents, opinion, committee, motion
    var id: String { rawValue }

    /// Short label shown on every vote.
    var label: String {
        switch self {
        case .secondReading: "Vote to support a bill in principle"
        case .readingAmendment: "Statement about a bill"
        case .amendment: "Vote to change a bill"
        case .thirdReading: "Final vote on a bill"
        case .bill: "Vote on a bill"
        case .disallowance: "Vote to cancel a regulation"
        case .procedure: "Vote about the debate"
        case .documents: "Demand for government documents"
        case .opinion: "Statement of opinion"
        case .committee: "Sending an issue to a committee"
        case .motion: "Motion"
        }
    }

    var symbol: String {
        switch self {
        case .secondReading, .thirdReading, .bill: "doc.text"
        case .readingAmendment: "text.bubble"
        case .amendment: "pencil.line"
        case .disallowance: "xmark.seal"
        case .procedure: "arrow.triangle.branch"
        case .documents: "folder"
        case .opinion: "megaphone"
        case .committee: "person.3"
        case .motion: "hand.raised"
        }
    }

    /// Whether the vote is about a law (bills and regulations), for the "laws only" filter.
    var isAboutLaw: Bool {
        [.secondReading, .readingAmendment, .amendment, .thirdReading, .bill, .disallowance].contains(self)
    }

    /// What a Yes vote meant.
    var yesMeans: String {
        switch self {
        case .secondReading:
            "Yes means agreeing with the bill's main idea, so Parliament can move on to its details. It's an early step, not the final vote."
        case .readingAmendment:
            "Yes means adding a statement, often a criticism, to the motion that supports the bill. It doesn't change the bill itself."
        case .amendment:
            "Yes means making this change to the bill's wording. The bill itself still has to pass."
        case .thirdReading:
            "Yes means passing the bill in this chamber. It still has to pass the other chamber and get Royal Assent to become law."
        case .bill:
            "Yes means agreeing to the question about the bill shown below. It's one step in the bill's journey, not necessarily the final vote."
        case .disallowance:
            "Yes means cancelling a rule the government made under an existing law."
        case .procedure:
            "Yes means agreeing to a step in how Parliament runs, such as ending a debate now or changing the day's order of business. It isn't about a law."
        case .documents:
            "Yes means ordering the government to hand over documents. It doesn't change any law."
        case .opinion:
            "Yes means agreeing the issue is urgent. It's a statement only and doesn't change any law."
        case .committee:
            "Yes means asking a committee of members or senators to investigate and report back."
        case .motion:
            "Yes means agreeing with the motion. Motions express a view or make a decision for the chamber; they don't change the law."
        }
    }
}

/// A bill a vote was about, and the Act it became (if it has).
struct VoteBill: Codable, Hashable {
    let id: String
    let title: String
    /// Set once the bill received Royal Assent (Federal Register of Legislation).
    let act: String?
    let actId: String?
    let assent: String?
    /// State bills (no id): the Act's page on the state's legislation register, and the register's name.
    var url: String? = nil
    var register: String? = nil
    /// The date is when assent was reported, not the day itself (NSW), so it became law on or before it.
    var approx: Bool? = nil
    var isLaw: Bool { act != nil }
    var isState: Bool { id.isEmpty }
    var actURL: URL? {
        if let url { return URL(string: url) }
        return actId.flatMap { URL(string: "https://www.legislation.gov.au/\($0)/asmade") }
    }
    var assentDisplay: String {
        guard let assent else { return "" }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_AU")
        return f.date(from: assent)?.formatted(.dateTime.day().month(.wide).year()) ?? assent
    }
}

extension PolicyVote {
    var voteKind: VoteKind? { kind.flatMap(VoteKind.init(rawValue:)) }
    /// True when any bill this vote was about has become law.
    var becameLaw: Bool { (bills ?? []).contains(where: \.isLaw) }
}

/// Vote page: what kind of vote it was and what Yes meant.
struct VoteKindSection: View {
    let kind: VoteKind
    /// Queensland and the ACT have one house, so a passed bill goes straight to Royal Assent (in the ACT,
    /// notification).
    var oneHouse = false
    var place = "Queensland"
    private var yesMeans: String {
        oneHouse && kind == .thirdReading
            ? (place == "The ACT"
               ? "Yes means passing the bill. The ACT has only one house of parliament, so once passed it becomes law when it's notified."
               : place == "The Northern Territory"
               ? "Yes means passing the bill. The NT has only one house of parliament, so it then needs only the Administrator's assent to become law."
               : "Yes means passing the bill. \(place) has only one house of parliament, so it then needs only Royal Assent to become law.")
            : kind.yesMeans
    }
    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Label(kind.label, systemImage: kind.symbol).font(.subheadline.weight(.semibold))
                Text(yesMeans).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
            LawGuideButton(title: "How a law is made")
        } header: {
            Text("What this vote was")
        }
    }
}

/// Vote page: did the bill become law?
struct BillStatusSection: View {
    let bills: [VoteBill]
    var body: some View {
        Section {
            ForEach(bills, id: \.self) { bill in
                VStack(alignment: .leading, spacing: 4) {
                    if bill.isLaw {
                        Label("Became law", systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                        Text("\(bill.act ?? "") · Royal Assent \(bill.approx == true ? "by " : "")\(bill.assentDisplay)")
                            .font(.subheadline)
                        if let url = bill.actURL {
                            Link("Read the Act", destination: url).font(.subheadline)
                        }
                    } else {
                        Label("Not law yet", systemImage: "hourglass")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                        Text(bill.title).font(.subheadline)
                        Text(bill.isState
                             ? "It becomes law only after passing parliament and receiving Royal Assent. It may still be on its way, or it may have been voted down or dropped."
                             : "It becomes law only after passing both the House and the Senate in the same words and receiving Royal Assent. It may still be on its way, or it may have been voted down or dropped.")
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 2)
            }
        } header: {
            Text(bills.count == 1 ? "Did the bill become law?" : "Did the bills become law?")
        } footer: {
            Text(bills.first?.register.map { "From the \($0), updated daily." } ?? "From the Federal Register of Legislation, updated daily.")
        }
    }
}

/// Opens the guide as its own sheet with a Done button, so it works the same wherever it's tapped from
/// (inside the iPad's side-by-side columns a pushed page can lose its way back).
struct LawGuideButton: View {
    let title: String
    @State private var showing = false
    var body: some View {
        Button { showing = true } label: {
            HStack {
                Label(title, systemImage: "questionmark.circle").font(.subheadline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .sheet(isPresented: $showing) {
            NavigationStack {
                LawGuideView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showing = false } } }
            }
        }
    }
}

/// A short guide for people new to politics.
struct LawGuideView: View {
    private let steps: [(String, String, String)] = [
        ("1", "A bill is introduced", "A bill is a proposed law. Most start in the House of Representatives, introduced by a minister."),
        ("2", "Second reading", "Members debate the bill's main idea, then vote on whether to support it in principle."),
        ("3", "Changes (amendments)", "Members can vote on changes to the bill's wording, one by one."),
        ("4", "Third reading", "A final vote to pass the bill in that chamber."),
        ("5", "The other chamber", "The Senate (or the House, if it started in the Senate) goes through the same steps. If it makes changes, the first chamber has to agree to them."),
        ("6", "Royal Assent", "Once both chambers have passed the same words, the Governor-General signs it. The bill is now an Act: a law."),
    ]
    private let glossary: [(String, String)] = [
        ("Division", "A recorded vote. Members move to either side of the chamber and are counted. Many questions are decided \"on the voices\" instead, with no record of who voted which way."),
        ("Yes and No (Aye and No)", "Each vote is on one question, read out just before. Yes agrees with that question, which might be about a change or a step, not the whole bill."),
        ("Passed", "The question was agreed to in that chamber on that day. It doesn't mean something became law."),
        ("House of Representatives", "151 members, one per electorate. The party with most members forms government."),
        ("Senate", "76 senators: 12 per state and 2 per territory. Bills must pass here too, and the government often doesn't have a majority."),
        ("Crossing the floor", "Voting against your own party. Rare in Australia, so it's often news."),
        ("Pair", "An agreement that an absent member on one side won't be outvoted because a member on the other side also doesn't vote."),
        ("Conscience vote", "A vote where a party lets its members vote however they personally choose."),
        ("Royal Assent", "The Governor-General's signature that turns a bill passed by both chambers into law."),
        ("Act", "A bill that has become law."),
    ]

    var body: some View {
        List {
            Section {
                Text("Parliament votes on many things besides laws. Here's how a bill becomes law, what each kind of vote means, and some words you'll see.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Section("How a bill becomes law") {
                ForEach(steps, id: \.0) { n, title, text in
                    HStack(alignment: .top, spacing: 12) {
                        Text(n).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                            .frame(width: 26, height: 26).background(Color.indigo, in: .circle)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.subheadline.weight(.semibold))
                            Text(text).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            Section {
                ForEach(VoteKind.allCases) { kind in
                    VStack(alignment: .leading, spacing: 3) {
                        Label(kind.label, systemImage: kind.symbol).font(.subheadline.weight(.semibold))
                        Text(kind.yesMeans).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Kinds of vote")
            } footer: {
                Text("About a third of votes aren't about laws at all: they're about how the debate runs, demands for documents, or statements of opinion.")
            }
            Section("Words you'll see") {
                ForEach(glossary, id: \.0) { term, meaning in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(term).font(.subheadline.weight(.semibold))
                        Text(meaning).font(.subheadline).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("How voting works")
        .navigationBarTitleDisplayMode(.inline)
    }
}
