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
    - Plain Australian English. Use **bold** for party names. No # headings and no tables.

    HOW TO TALK
    - Write for a busy adult with no background in politics: short sentences and plain everyday words, like a clear news explainer.
    - Talk about the real thing (prices, jobs, banks, schools), not comparisons. No analogies, metaphors or childish examples, and don't talk down to the reader.
    - No jargon. If you must use a word like "motion", "bill" or "Senate", explain it in a few simple words the first time.
    - Being simple never means taking sides or leaving out what matters. Still be accurate and fair to every party.
    - If the person asks for more detail, give it.
    """

    /// The opening request when the panel opens.
    static let opener = """
    Explain this simply. First, in one or two sentences, say what this policy is about. Then, for each party with members who voted on it (largest first, at most 6), explain in 2–3 short, simple sentences what it wanted and why it voted the way it did. Finish with a short "Where they agree and differ" paragraph. Keep it under 400 words.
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

    /// One self-contained message to paste into, or open in, any AI chat.
    static func handoff(_ policy: Policy, compact: Bool) -> String {
        "\(rules)\n\n\(facts(policy, compact: compact))\n\n\(opener)"
    }
}

// MARK: - Panel

/// "Hear each side": the AI explains each party's position on a policy, then you can ask follow-ups.
struct PolicyAssistantView: View {
    let policy: Policy
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AISettings.providerKey) private var providerRaw = AISettings.provider.rawValue
    @State private var messages: [ChatMessage] = []
    @State private var input = ""
    @State private var busy = false
    @State private var error: String?
    @State private var client = AIClient()
    @State private var copied = false
    @FocusState private var focused: Bool

    private var provider: AIProvider { AIProvider(rawValue: providerRaw) ?? .anthropic }
    private var ready: Bool { AISettings.isReady(provider) }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    Section {
                        Text(policy.name.prefix(1).uppercased() + policy.name.dropFirst())
                            .font(.headline)
                        Label(ready ? "Answers from \(provider.title)" : "Set up an AI to get answers here",
                              systemImage: provider.symbol)
                            .font(.caption).foregroundStyle(.secondary)
                        if ready && provider == .appleIntelligence {
                            Text("Apple Intelligence is a small on-device model and sees less detail. For fuller answers, use Claude or ChatGPT.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }

                    if ready {
                        ForEach(messages.filter { !$0.hidden && !$0.text.isEmpty }) { m in
                            MessageBubble(message: m).id(m.id)
                        }
                        if busy && (messages.last?.text.isEmpty ?? true) {
                            HStack(spacing: 8) { ProgressView(); Text("Thinking…").foregroundStyle(.secondary) }
                        }
                        if let error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.footnote).foregroundStyle(.orange)
                            Button("Try again") { Task { await retry() } }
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
                            UIPasteboard.general.string = PolicyBrief.handoff(policy, compact: false)
                            copied = true
                        } label: {
                            Label(copied ? "Copied" : "Copy for any AI", systemImage: copied ? "checkmark" : "doc.on.doc")
                        }
                    } header: {
                        Text("Continue in another app")
                    } footer: {
                        Text("Opens the app with this policy's voting record and the question already filled in, using your own account. \"Copy\" includes the speeches and headlines too, for pasting into any assistant, including a work one.")
                    }

                    Section {
                        Text("AI can make mistakes and may describe a party's reasoning imperfectly. Check the votes and speeches on the policy page, and the parties' own websites.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Color.clear.frame(height: 1).id("bottom").listRowBackground(Color.clear)
                }
                // When a follow-up is sent, bring it to the top so the answer reads from its start.
                .onChange(of: messages.count) { _, _ in
                    if let q = messages.last(where: { $0.role == .user && !$0.hidden }) {
                        withAnimation { proxy.scrollTo(q.id, anchor: .top) }
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if ready {
                    HStack(spacing: 8) {
                        TextField("Ask a follow-up…", text: $input, axis: .vertical)
                            .lineLimit(1...4)
                            .focused($focused)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 18))
                        Button { Task { await sendInput() } } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.title)
                        }
                        .disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    .padding(.horizontal).padding(.vertical, 8)
                    .background(.bar)
                }
            }
            .navigationTitle("Hear each side")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    NavigationLink { AISettingsView() } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("AI settings")
                }
            }
            .task(id: providerRaw) {
                if ready && messages.isEmpty { await start() }
            }
        }
    }

    private var system: String {
        "\(PolicyBrief.rules)\n\n\(PolicyBrief.facts(policy, compact: provider == .appleIntelligence))"
    }

    private func start() async {
        guard messages.isEmpty, !busy else { return }
        messages = [ChatMessage(role: .user, text: PolicyBrief.opener, hidden: true)]
        await respond()
    }

    private func sendInput() async {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        input = ""
        messages.append(ChatMessage(role: .user, text: text))
        await respond()
    }

    private func retry() async {
        if messages.last?.role == .assistant { messages.removeLast() }
        await respond()
    }

    private func respond() async {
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
        let text = PolicyBrief.handoff(policy, compact: true)
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let q = text.addingPercentEncoding(withAllowedCharacters: allowed), let url = URL(string: base + q) else { return }
        UIApplication.shared.open(url)   // not the in-app browser: lets the Claude / ChatGPT app take the link
    }
}

private struct MessageBubble: View {
    let message: ChatMessage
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
            Text(Self.render(message.text))
                .textSelection(.enabled)
                .padding(.vertical, 4)
        }
    }

    static func render(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }
}
