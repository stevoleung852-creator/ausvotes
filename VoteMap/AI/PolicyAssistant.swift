import SwiftUI
import UIKit

// MARK: - What the AI is told

enum PolicyBrief {
    /// Ground rules: even-handed, each party's strongest case, facts kept apart from interpretation.
    static let rules = """
    You help Australians understand how federal parties voted on a policy, so they can hear different points of view.

    RULES
    - Be strictly even-handed. Give each party's position in its strongest, most charitable form, the way its own supporters would put it. Never say which side is right, and don't use loaded words.
    - Keep facts and interpretation apart. Facts come from the VOTING RECORD and SPEECHES below. When you explain *why* a party voted a way beyond what the speeches say, say so ("Their usual reasoning is…", "Likely because…").
    - Never invent quotes, votes, numbers or dates. If the record doesn't show something, say you don't know.
    - Only give a party's reason if a speech below states it, or it is the party's well-known public position. Otherwise write "The record here doesn't say why." Don't guess.
    - "Moved by" shows who brought a vote to Parliament. A party voting against a motion doesn't always mean it opposes the idea: it may object to the wording, the timing or the method. Mention this where it matters.
    - The percentage is how often a party's current members voted in favour of the policy (100% always for, 0% always against).
    - Plain Australian English. Use **bold** for party names and key phrases. Use "## " headings and "- " bullet points where asked. No tables.

    HOW TO TALK
    - Write for a busy adult with no background in politics: short sentences and plain everyday words, like a clear news explainer.
    - Talk about the real thing (prices, jobs, banks, schools), not comparisons. No analogies, metaphors or childish examples, and don't talk down to the reader.
    - No jargon. If you must use a word like "motion", "bill" or "Senate", explain it in a few simple words the first time.
    - Being simple never means taking sides or leaving out what matters. Still be accurate and fair to every party.
    - If the person asks for more detail, give it.
    """

    /// The opening request when the panel opens.
    static let opener = """
    Explain this simply, using exactly this structure:

    1. Two or three short paragraphs (no heading) on what the policy is about: start with the background in plain words, then one bold sentence that sums up the question, e.g. **This policy is about whether…** If the votes or speeches give a real figure or proposal, add a short concrete example using it ("One proposal was a 25% tax on gas exports, so a company selling $100 of gas would pay $25"). Never make up figures.
    2. ## The two main arguments
    Then exactly two bullets: "- **For:** …" and "- **Against:** …", one or two sentences each.
    3. ## How each party voted
    One bullet per party with members who voted on it (largest first, at most 6): "- **Party** (N% in favour): …" in 1–2 sentences saying what it wanted and why. Each party appears exactly once: never repeat a party.
    4. ## Where they agree and differ
    Two or three sentences.

    Keep it under 450 words.
    """

    /// Policy facts for the model. `compact` keeps it short enough for Apple Intelligence or a link.
    static func facts(_ policy: Policy, compact: Bool = false) -> String {
        var s = "POLICY: \(policy.name)\nSupporters believe \(policy.description)\n"
        s += "Parliament voted \(policy.divisions) times on it"
        if let a = policy.firstVote, let b = policy.lastVote, !a.isEmpty { s += " (\(a.prefix(4))–\(b.prefix(4)))" }
        s += ".\n\nVOTING RECORD (current federal MPs and senators)\n"
        for p in policy.parties.prefix(compact ? 6 : 12) {
            s += "- \(p.displayName): \(p.members) members, \(Int(p.agreement.rounded()))% in favour (\(p.stance))\n"
        }
        if let movers = policy.movers, !movers.isEmpty {
            s += "\nWHO MOVED THE VOTES: " + movers.prefix(6).map { "\($0.label) \($0.count)" }.joined(separator: ", ") + "\n"
        }
        if let list = policy.voteList, !list.isEmpty {
            s += "\nRECENT VOTES (newest first)\n"
            for v in list.prefix(compact ? 5 : 15) {
                var line = "- \(v.date) \(v.house == "senate" ? "Senate" : "House"): \(v.title) — \(v.passed ? "passed" : "failed")"
                if !v.mover.isEmpty { line += "; moved by \(v.mover)\(v.moverPartyLabel.isEmpty ? "" : " (\(v.moverPartyLabel))")" }
                s += line + "\n"
            }
        }
        if !compact, let speeches = policy.speeches, !speeches.isEmpty {
            s += "\nSPEECHES IN PARLIAMENT (Hansard excerpts)\n"
            for sp in speeches.prefix(8) {
                let party = sp.partyName.isEmpty ? sp.party.name : sp.partyName
                s += "- \(sp.name) (\(party)), \(sp.date): \"\(sp.excerpt.prefix(350))\"\n"
            }
        }
        s += "\nSource: They Vote For You (theyvoteforyou.org.au/policies/\(policy.id)), OpenAustralia."
        return s
    }

    /// What "Ask in Claude / ChatGPT" and "Copy for any AI" hand over: only the information, with no
    /// instructions about tone or structure, so the person decides what to ask.
    static func handoff(_ policy: Policy, compact: Bool) -> String {
        "Voting record for this Australian federal policy, from They Vote For You:\n\n\(facts(policy, compact: compact))"
    }
}

/// The same for one recorded vote, for any parliament (state parliaments have votes but no policy report cards).
enum VoteBrief {
    static let rules = PolicyBrief.rules
        .replacingOccurrences(of: "You help Australians understand how federal parties voted on a policy", with: "You help Australians understand how parties voted on one question in an Australian parliament")
        .replacingOccurrences(of: "- The percentage is how often a party's current members voted in favour of the policy (100% always for, 0% always against).\n", with: "- The counts are how many of each party's members voted Yes and No on this one question. Members not listed didn't vote (absent, paired or presiding).\n")
        + """

    THIS IS A SINGLE VOTE
    - It is one question on one day, not a party's whole record on the topic. A Yes or No may be about wording, timing or procedure.
    - Only describe what this question decided. If it's a step in passing a bill (second reading, an amendment, the third reading), say which step and what Yes meant.
    - State parliaments: name the parliament and house. Don't bring in federal politics unless the record does.
    """

    static let opener = """
    Explain this vote simply, using exactly this structure:

    1. One or two short paragraphs (no heading): what the bill or motion is about in plain words, then one bold sentence on what this particular vote decided, e.g. **This vote decided whether…** Say whether it passed. Don't say the same thing twice.
    2. ## The two main arguments
    Exactly two bullets: "- **For:** …" and "- **Against:** …", one or two sentences each.
    3. ## How each party voted
    One bullet per named party that voted (largest first, at most 6; never "Party not known"): "- **Party** (Yes N, No N): …" in 1–2 sentences on what it wanted and why. Each party appears exactly once. If the record doesn't show why, say so.
    4. ## What happens next
    One or two sentences (for example, the bill still has to pass the other house), only if the record supports it.

    Keep it under 400 words.
    """

    static func facts(_ vote: PolicyVote, lists: DivisionVotes, data: PolicyData, compact: Bool = false) -> String {
        let parliament = vote.isState ? "\(vote.stateAdjective) Parliament" : "Federal Parliament"
        var s = "PARLIAMENT: \(parliament), \(vote.houseName)\nDATE: \(vote.date)\nVOTE: \(vote.title)\n"
        if let q = vote.summary, !q.isEmpty { s += "QUESTION PUT: \(String(q.prefix(compact ? 400 : 1200)))\n" }
        if let k = vote.voteKind { s += "KIND OF VOTE: \(k.label). \(k.yesMeans)\n" }
        if !vote.mover.isEmpty { s += "MOVED BY: \(vote.mover)\(vote.moverPartyLabel.isEmpty ? "" : " (\(vote.moverPartyLabel))")\n" }
        let ayes = lists.p.reduce(0) { $0 + $1.a }, noes = lists.p.reduce(0) { $0 + $1.n }
        s += "RESULT: \(vote.passed ? "passed" : "did not pass"), \(ayes) Yes to \(noes) No\n\nHOW EACH PARTY VOTED\n"
        // Members we couldn't match to a party aren't a party: list them apart so the AI doesn't give them a position.
        let unknown = lists.p.filter { $0.name == "Party not known" }
        for t in lists.p.filter({ $0.name != "Party not known" }).sorted(by: { $0.a + $0.n > $1.a + $1.n }).prefix(compact ? 6 : 12) {
            s += "- \(t.displayName): \(t.a) Yes, \(t.n) No\n"
        }
        let ua = unknown.reduce(0) { $0 + $1.a }, un = unknown.reduce(0) { $0 + $1.n }
        if ua + un > 0 { s += "(Also \(ua) Yes and \(un) No from members whose party isn't in our record. They are not a party: don't describe them or give them a position.)\n" }
        let rebels = (lists.r ?? []).count
        if rebels > 0 { s += "\(rebels) members voted against most of their party.\n" }
        for b in vote.bills ?? [] {
            s += "\nBILL: \(b.title) — " + (b.isLaw ? "became law (\(b.act ?? ""), Royal Assent \(b.assent ?? ""))" : "not law yet") + "\n"
        }
        s += "\nSource: \(data.source)."
        return s
    }

    static func handoff(_ vote: PolicyVote, lists: DivisionVotes, data: PolicyData, compact: Bool) -> String {
        "Record of this vote in an Australian parliament:\n\n\(facts(vote, lists: lists, data: data, compact: compact))"
    }
}

// MARK: - Panel

/// "Hear each side": the AI explains each party's position on a policy or a single vote.
struct PolicyAssistantView: View {
    let title: String
    let rules: String
    let opener: String
    let factsFor: (Bool) -> String
    let handoffFor: (Bool) -> String
    /// The policy's party chart, shown inside the first answer (policies only).
    let policy: Policy?
    var footerNote = "Opens the app with this policy's voting record filled in, using your own account, so you can ask whatever you like. \"Copy\" includes the speeches too, for pasting into any assistant, including a work one."
    var checkNote = "Check the votes and speeches on the policy page, and the parties' own websites."
    /// Ask AI's "Ask Apple Intelligence": always answer on the device, whatever the AI setting says.
    var forcedProvider: AIProvider? = nil
    var navTitle = "Hear each side"

    init(policy: Policy) {
        title = policy.name.prefix(1).uppercased() + policy.name.dropFirst()
        rules = PolicyBrief.rules
        opener = PolicyBrief.opener
        factsFor = { PolicyBrief.facts(policy, compact: $0) }
        handoffFor = { PolicyBrief.handoff(policy, compact: $0) }
        self.policy = policy
    }

    init(vote: PolicyVote, lists: DivisionVotes, data: PolicyData) {
        title = vote.title
        rules = VoteBrief.rules
        opener = VoteBrief.opener
        factsFor = { VoteBrief.facts(vote, lists: lists, data: data, compact: $0) }
        handoffFor = { VoteBrief.handoff(vote, lists: lists, data: data, compact: $0) }
        policy = nil
        footerNote = "Opens the app with this vote's record filled in, using your own account, so you can ask whatever you like."
        checkNote = "Check the vote page and the parliament's own record."
    }
    /// Any Ask AI question (a seat, a chart, a tax change…), answered on the device by Apple Intelligence.
    init(ask prompt: AskAIPrompt, title: String) {
        self.title = title
        rules = """
        Answer the person's question about Australian politics or the economy using the figures below.
        - Begin your reply with the substance of the answer. Do not introduce yourself, do not mention being a model or an app, and do not restate these rules.
        - Write in plain English for someone who isn't an expert. Short paragraphs and bullet points; no jargon without explaining it.
        - Be strictly politically neutral. Where parties disagree, give each side's view fairly and in its own best terms. Don't say which side is right.
        - Use the figures you're given. Don't invent numbers, quotes, dates or events; if you're not sure, say so.
        - You can't look anything up. If the answer depends on news after the figures, say it may have changed.
        """
        // The small on-device model answers better when the request itself says how to start.
        opener = prompt.question + "\n\nAnswer in under 200 words, starting with the main point."
        let facts = (prompt.source.map { "Figures from the \($0):\n" } ?? "Figures from the app:\n")
            + prompt.context.map { "- \($0)" }.joined(separator: "\n")
        factsFor = { compact in compact ? String(facts.prefix(1500)) : facts }
        handoffFor = { _ in prompt.text }
        policy = nil
        footerNote = "Opens the app with this question and the figures filled in, using your own account."
        checkNote = "Check the figures on the screen you came from and their sources."
        forcedProvider = .appleIntelligence
        navTitle = "Apple Intelligence"
    }

    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @AppStorage(AISettings.providerKey) private var providerRaw = AISettings.provider.rawValue
    @State private var messages: [ChatMessage] = []
    @State private var busy = false
    @State private var error: String?
    @State private var client = AIClient()
    @State private var copied = false
    @AppStorage(AISettings.consentKey(for: .anthropic)) private var consentAnthropic = false
    @AppStorage(AISettings.consentKey(for: .openAI)) private var consentOpenAI = false
    @State private var declined = false
    /// Bumped whenever the list reappears (e.g. back from settings), so a key saved there is picked up.
    @State private var keyCheck = 0

    private var provider: AIProvider { forcedProvider ?? AIProvider(rawValue: providerRaw) ?? .anthropic }
    private var ready: Bool { _ = keyCheck; return AISettings.isReady(provider) }
    /// Claude and ChatGPT get nothing until the person allows it (asked once per provider).
    private var consented: Bool {
        switch provider {
        case .appleIntelligence: true
        case .anthropic: consentAnthropic
        case .openAI: consentOpenAI
        }
    }
    private var canAnswer: Bool { ready && consented }

    var body: some View {
        NavigationStack {
            ScrollViewReader { _ in
                List {
                    Section {
                        Text(title).font(.headline)
                        Label(ready ? "Answers from \(provider.title)" : "Set up an AI to get answers here",
                              systemImage: provider.symbol)
                            .font(.caption).foregroundStyle(.secondary)
                        if ready && provider == .appleIntelligence {
                            Text("Apple Intelligence is a small on-device model and sees less detail. For fuller answers, use Claude or ChatGPT.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }

                    // The chart normally sits inside the first answer (under "How each party voted");
                    // on its own only when there's no answer to put it in.
                    let firstAnswer = messages.first { $0.role == .assistant && !$0.text.isEmpty }?.id
                    if ready && !consented { consentSection }
                    if let policy, !canAnswer || (firstAnswer == nil && error != nil) {
                        Section { PartyVoteChart(policy: policy) }
                    }

                    if ready && !consented {
                        // Asked above, before the chart.
                    } else if ready {
                        ForEach(messages.filter { !$0.hidden && !$0.text.isEmpty }) { m in
                            MessageBubble(message: m,
                                          chart: m.id == firstAnswer ? policy : nil,
                                          finished: !(busy && m.id == messages.last?.id))
                                .id(m.id)
                        }
                        if busy && (messages.last?.text.isEmpty ?? true) {
                            HStack(spacing: 8) { ProgressView(); Text("Thinking…").foregroundStyle(.secondary) }
                        }
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                            Button("Try again") { Task { await retry() } }
                        }
                        // A follow-up question once the first answer is in.
                        if !busy && messages.contains(where: { $0.role == .assistant && !$0.text.isEmpty }) {
                            HStack {
                                TextField("Ask a follow-up", text: $draft, axis: .vertical)
                                    .lineLimit(1...4)
                                    .submitLabel(.send)
                                    .onSubmit { sendDraft() }
                                Button { sendDraft() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    .buttonStyle(.borderless)
                            }
                        }
                    } else if forcedProvider == .appleIntelligence {
                        Section {
                            Label(OnDeviceAI.problem ?? "Apple Intelligence isn't available right now.", systemImage: "apple.intelligence")
                                .font(.subheadline)
                        } footer: {
                            Text("Use the buttons below to ask ChatGPT or Claude instead.")
                        }
                    } else {
                        Section {
                            NavigationLink {
                                AISettingsView()
                            } label: {
                                Label("Use Apple Intelligence or your own Claude / ChatGPT key",
                                      systemImage: "key")
                            }
                        } footer: {
                            Text(provider == .appleIntelligence ? (OnDeviceAI.problem ?? "") : "Or use the buttons below to continue in your own Claude or ChatGPT app — no API key needed.")
                        }
                    }

                    Section {
                        Button { open("https://claude.ai/new?q=") } label: {
                            Label("Ask in Claude", systemImage: "asterisk")
                        }
                        Button { open("https://chatgpt.com/?q=") } label: {
                            Label("Ask in ChatGPT", systemImage: "bubble.left.and.text.bubble.right")
                        }
                        Button {
                            UIPasteboard.general.string = handoffFor(false)
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy for any AI", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    } header: {
                        Text("Continue in another app")
                    } footer: {
                        Text(footerNote)
                    }

                    Section {
                        Text("AI can make mistakes and may describe a party's reasoning imperfectly. \(checkNote)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Color.clear.frame(height: 1).id("bottom").listRowBackground(Color.clear)
                }
                .onAppear { keyCheck += 1 }
            }
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { AISettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("AI settings")
                }
            }
            .task(id: "\(providerRaw)-\(consented)-\(ready)") {
                if canAnswer && messages.isEmpty { await start() }
            }
        }
    }

    /// Asked before the first question goes to Claude or ChatGPT: what is sent, to whom, and a way to say no.
    @ViewBuilder private var consentSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("Send this to \(provider.title)?").font(.headline)
                Text("To answer, AusVotes sends this policy's public voting record, short Hansard excerpts and the questions you ask to \(provider.company) (\(provider.title)), straight from this device using your API key. Nothing personal is sent, such as your name, location or contacts. AusVotes has no server and never sees your questions. \(provider.company) handles them under its own privacy policy.")
                    .font(.subheadline)
                if let url = provider.privacyURL {
                    Link("\(provider.company) privacy policy", destination: url).font(.subheadline)
                }
                HStack {
                    Button("Don't Allow") { declined = true }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button("Allow") {
                        declined = false
                        UserDefaults.standard.set(true, forKey: AISettings.consentKey(for: provider))
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 4)
            }
            .padding(.vertical, 4)
        } footer: {
            Text(declined
                 ? "Nothing was sent. You can switch to Apple Intelligence in settings (the gear), or use the buttons below to ask in your own Claude or ChatGPT app."
                 : "You can change this any time in AI settings (the gear).")
        }
    }

    private var system: String {
        "\(rules)\n\n\(factsFor(provider == .appleIntelligence))"
    }

    private func start() async {
        guard messages.isEmpty, !busy else { return }
        messages = [ChatMessage(role: .user, text: opener, hidden: true)]
        await respond()
    }

    private func sendDraft() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        draft = ""
        messages.append(ChatMessage(role: .user, text: text))
        Task { await respond() }
    }

    private func retry() async {
        if messages.last?.role == .assistant { messages.removeLast() }
        await respond()
    }

    private func respond() async {
        guard AISettings.hasConsent(provider) else { return }
        busy = true
        error = nil
        let history = messages
        messages.append(ChatMessage(role: .assistant, text: ""))
        let index = messages.count - 1
        do {
            for try await piece in client.send(history: history, system: system, provider: provider) {
                messages[index].text += piece
            }
            if messages[index].text.isEmpty { messages.remove(at: index) }
        } catch {
            if messages[index].text.isEmpty { messages.remove(at: index) }
            self.error = error.localizedDescription
        }
        busy = false
    }

    /// Opens Claude or ChatGPT (the app if installed, otherwise the website) with the question filled in.
    private func open(_ base: String) {
        let text = handoffFor(true)
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let q = text.addingPercentEncoding(withAllowedCharacters: allowed), let url = URL(string: base + q) else { return }
        UIApplication.shared.open(url)   // not the in-app browser: lets the Claude / ChatGPT app take the link
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
    /// The policy whose party chart goes inside this answer (the first answer only).
    var chart: Policy?
    /// False while the answer is still streaming in.
    var finished = true

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 40)
                Text(message.text)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 14))
            }
            .listRowBackground(Color.clear)
        } else {
            let blocks = Self.blocks(message.text)
            let chartAt = chartIndex(blocks)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { i, block in
                    switch block {
                    case .heading(let t):
                        Text(Self.render(t)).font(.headline).padding(.top, 6)
                    case .bullet(let t):
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("•").foregroundStyle(.secondary)
                            Text(Self.render(t))
                        }
                    case .paragraph(let t):
                        Text(Self.render(t))
                    }
                    if let chart, i == chartAt {
                        PartyVoteChart(policy: chart)
                            .padding(12)
                            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
                            .padding(.vertical, 4)
                    }
                }
            }
            .textSelection(.enabled)
            .padding(.vertical, 4)
        }
    }

    /// Where the chart goes: right after the "How each party voted" heading; at the very end if the finished
    /// answer has no such heading; nowhere yet while it's still streaming without one.
    private func chartIndex(_ blocks: [Block]) -> Int? {
        guard chart != nil, !blocks.isEmpty else { return nil }
        let heading = blocks.firstIndex { block in
            if case .heading(let t) = block {
                let l = t.lowercased()
                return l.contains("how each party voted") || l.contains("each party")
                    || (l.contains("party") && (l.contains("voted") || l.contains("stand")))
            }
            return false
        }
        if let heading { return heading }
        return finished ? blocks.count - 1 : nil
    }

    enum Block { case heading(String), bullet(String), paragraph(String) }

    /// Splits the answer into headings, bullet points and paragraphs (inline markdown is kept for each).
    static func blocks(_ s: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        func flush() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] } }
        for raw in s.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if line.hasPrefix("#") {
                flush(); out.append(.heading(line.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)))
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
                flush(); out.append(.bullet(String(line.dropFirst(2))))
            } else if line.hasPrefix("**"), line.hasSuffix("**"), line.count < 60, !line.dropFirst(2).dropLast(2).contains("**") {
                flush(); out.append(.heading(String(line.dropFirst(2).dropLast(2))))   // a bold line on its own reads as a heading
            } else {
                para.append(line)
            }
        }
        flush()
        return out
    }

    static func render(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}

/// "How each party voted" as bars in party colours — drawn from the data, so it's always there and always accurate.
struct PartyVoteChart: View {
    let policy: Policy

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Percentage of votes in favour of \(policy.name)")
                .font(.subheadline).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            // One column on a phone; two side by side when there's room (iPad, unfolded iPhone Duo).
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 28, alignment: .top)],
                      alignment: .leading, spacing: 14) {
            ForEach(policy.parties.prefix(6)) { p in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(p.displayName).font(.headline)
                        Spacer()
                        Text("\(Int(p.agreement.rounded()))%").font(.headline).monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.quaternary)
                            Capsule().fill(p.party.color)
                                .frame(width: max(p.agreement > 0 ? 10 : 0, geo.size.width * p.agreement / 100))
                        }
                    }
                    .frame(height: 12)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(p.displayName): \(Int(p.agreement.rounded())) percent in favour")
            }
            }
        }
        .padding(.vertical, 8)
    }
}
