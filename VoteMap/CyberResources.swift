import SwiftUI

struct CyberChecklist: View {
    static let key = "cyber.businessChecklist"
    @AppStorage(Self.key) private var completed = 0
    @State private var confirmingReset = false

    private struct Step: Identifiable {
        let id: Int
        let title, detail: String
        var mask: Int { 1 << id }
    }

    // IDs are persisted bit positions. Keep them stable when reordering the checklist.
    private static let groups: [(String, [Step])] = [
        ("Passwords and sign-in", [
            Step(id: 0, title: "Use a unique login for every service",
                 detail: "Use passkeys where available. Store long, unique passphrases in a password manager."),
            Step(id: 1, title: "Turn on multi-factor authentication",
                 detail: "Start with email, banking, payroll and administrator accounts.")
        ]),
        ("Backups and recovery", [
            Step(id: 2, title: "Schedule regular backups",
                 detail: "Include customer records, accounts and cloud files. Keep a separate copy offline."),
            Step(id: 3, title: "Test a restore",
                 detail: "Recover a sample file from backup and check that it opens correctly.")
        ]),
        ("Phishing and invoice fraud", [
            Step(id: 4, title: "Practise spotting suspicious messages",
                 detail: "Show staff how to report unexpected links, attachments and requests for login codes."),
            Step(id: 5, title: "Check changes to payment details",
                 detail: "Call the supplier on a number you already trust before changing bank details.")
        ]),
        ("Ransomware readiness", [
            Step(id: 6, title: "Keep devices up to date",
                 detail: "Enable automatic updates for operating systems, browsers and business apps."),
            Step(id: 7, title: "Rehearse an incident response",
                 detail: "Decide who will contact IT, the bank and the ACSC. Keep the plan and contact numbers offline.")
        ])
    ]

    private static let steps = groups.flatMap { $0.1 }
    private static func count(_ bits: Int) -> Int { steps.count { bits & $0.mask != 0 } }
    static func progress(_ bits: Int) -> String { "\(count(bits))/\(steps.count)" }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(Self.count(completed)) of \(Self.steps.count) steps complete").font(.headline)
                    ProgressView(value: Double(Self.count(completed)), total: Double(Self.steps.count))
                        .tint(.teal)
                }
                .padding(.vertical, 6)
            } footer: {
                Text("Tick each step as you complete it. Progress is saved on this device.")
            }
            ForEach(Self.groups, id: \.0) { name, steps in
                Section(name) {
                    ForEach(steps) { step in
                        let done = completed & step.mask != 0
                        Button {
                            completed ^= step.mask
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                                    .font(.title2).foregroundStyle(done ? Color.teal : .secondary)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(step.title).font(.body.weight(.medium))
                                    Text(step.detail).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(done ? "Complete" : "Incomplete")
                    }
                }
            }
            Section("ACSC guidance") {
                Link("Small business cyber security handbook",
                     destination: URL(string: "https://www.cyber.gov.au/publication/small-business-cyber-security-handbook")!)
                Link("Incident response planning",
                     destination: URL(string: "https://www.cyber.gov.au/publication/cyber-security-incident-response-planning-executive-guidance")!)
            }
            if completed != 0 {
                Button("Reset checklist", role: .destructive) { confirmingReset = true }
                    .confirmationDialog("Clear all completed steps?", isPresented: $confirmingReset, titleVisibility: .visible) {
                        Button("Reset checklist", role: .destructive) { completed = 0 }
                    }
            }
        }
        .navigationTitle("Business checklist")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CyberGovernment: View {
    @Environment(DataStore.self) private var store
    @State private var expanded = false

    // Commitments in millions of Australian dollars, as announced on 22 November 2023.
    private let funding: [(String, Double)] = [
        ("Businesses and individuals", 290.8),
        ("Critical infrastructure and government", 143.6),
        ("International cooperation", 129.7),
        ("Health threat sharing", 9.4),
        ("Workforce and industry", 8.6),
        ("Smart device and software standards", 4.8)
    ]

    var body: some View {
        List {
            Section("Federal legislation") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Cyber Security Act 2024").font(.headline)
                    Text("The Act covers security standards for smart devices and reporting of certain ransomware payments. It also established the Cyber Incident Review Board.")
                        .font(.subheadline)
                    Link("Read the Act as made ↗", destination: URL(string: "https://www.legislation.gov.au/C2024A00098/asmade/text")!)
                        .font(.subheadline.weight(.medium))
                }
                .padding(.vertical, 4)
            }
            Section("Australian Cyber Security Strategy") {
                DisclosureGroup(isExpanded: $expanded) {
                    ForEach(funding, id: \.0) { category, millions in
                        LabeledContent(category, value: "$\(millions.formatted())m")
                            .font(.subheadline).monospacedDigit()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("$586.9 million").font(.title2.bold())
                        Text("Federal funding committed to 2030").font(.subheadline)
                        Text("Announced 22 Nov 2023 · Actual spending may differ.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                Link("Home Affairs funding announcement",
                     destination: URL(string: "https://minister.homeaffairs.gov.au/ClareONeil/Pages/cyber-strategy-signals-generational-shift-response-growing-threat.aspx")!)
                    .font(.subheadline)
            }
            Section {
                if let data = store.policyData {
                    let votes = relatedVotes(data)
                    if votes.isEmpty {
                        Text("No matching votes in the current records.").foregroundStyle(.secondary)
                    }
                    ForEach(votes) { vote in
                        if let lists = data.divisionVotes?[vote.id] {
                            NavigationLink {
                                VoteDetailView(vote: vote, lists: lists, data: data)
                            } label: {
                                voteRow(vote, lists: lists)
                            }
                        } else if let url = vote.url {
                            Link(destination: url) {
                                voteRow(vote, lists: nil)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if store.policiesLoaded {
                    Text("Voting records are unavailable.")
                } else {
                    ProgressView("Loading voting records")
                }
            } header: {
                Text("Related federal votes")
            } footer: {
                Text("Selected divisions on cyber security, cybercrime, online safety and data breaches from AusVotes’ parliamentary records. Results refer to the individual motions. Sources include Parliament of Australia and They Vote For You.")
            }
        }
        .navigationTitle("Laws, funding and votes")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func voteRow(_ vote: PolicyVote, lists: DivisionVotes?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(vote.displayDate) · Division \(vote.number)").font(.caption).foregroundStyle(.secondary)
            LatestVoteRow(vote: vote, lists: lists)
            if lists == nil {
                Label("View source", systemImage: "arrow.up.right").font(.caption).foregroundStyle(.blue)
            }
        }
    }

    private func relatedVotes(_ data: PolicyData) -> [PolicyVote] {
        let terms = ["cyber", "ransomware", "data breach", "scams prevention", "digital safety"]
        let pool = (data.latestVotes ?? []) + data.policies.flatMap { $0.voteList ?? [] }
        var seen = Set<String>()
        return pool.filter { vote in
            let title = vote.title.lowercased()
            return terms.contains(where: { title.contains($0) }) && seen.insert(vote.id).inserted
        }.sorted { ($0.date, $0.number) > ($1.date, $1.number) }
    }
}
