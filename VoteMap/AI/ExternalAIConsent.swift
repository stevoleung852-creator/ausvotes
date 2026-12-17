import SwiftUI
import UIKit

/// A question about to be handed to ChatGPT or Claude outside the app. Nothing leaves the device until the
/// person reads what will be sent, and to whom, and taps the button that sends it.
struct ExternalAIHandoff: Identifiable {
    let provider: AIProvider
    /// The full text that will be sent (also copied to the clipboard).
    let text: String
    /// The chat link with the text filled in.
    let url: URL
    var id: String { url.absoluteString }

    /// Opens through the system rather than an in-app browser, so the ChatGPT or Claude app takes the link
    /// when installed (universal links), and Safari otherwise. Copies the text too, ready to paste if the chat
    /// opens without it.
    func send() {
        UIPasteboard.general.string = text
        UIApplication.shared.open(url)
    }

    static func chatURL(_ provider: AIProvider, text: String) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        guard let q = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        switch provider {
        case .anthropic: return URL(string: "https://claude.ai/new?q=\(q)")
        case .openAI: return URL(string: "https://chatgpt.com/?q=\(q)")
        case .appleIntelligence: return nil
        }
    }

    init?(_ provider: AIProvider, text: String) {
        guard let url = Self.chatURL(provider, text: text) else { return nil }
        self.provider = provider
        self.text = text
        self.url = url
    }
}

/// Asks before handing a question to ChatGPT or Claude: what is sent, who it goes to, and that nothing
/// personal is included. Asked every time, and nothing is sent on Cancel.
private struct ExternalAIConsent: ViewModifier {
    @Binding var pending: ExternalAIHandoff?

    func body(content: Content) -> some View {
        content.sheet(item: $pending) { handoff in
            ExternalAIConsentSheet(handoff: handoff) { pending = nil }
                .presentationDetents([.medium, .large])
        }
    }
}

private struct ExternalAIConsentSheet: View {
    let handoff: ExternalAIHandoff
    let dismiss: () -> Void
    private var p: AIProvider { handoff.provider }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label {
                        Text("Your question goes to **\(p.company)**, the company that runs \(p.title), when \(p.title) opens. AusVotes doesn't send it anywhere else and has no server of its own.")
                    } icon: { Image(systemName: "building.2") }
                    Label {
                        Text("It contains only the question below: public figures from this screen (such as voting records, vote counts or economic data) and anything you typed.")
                    } icon: { Image(systemName: "doc.text") }
                    Label {
                        Text("Nothing personal is included: no name, account, location, contacts or device identifiers. The question is also copied to your clipboard so you can paste it.")
                    } icon: { Image(systemName: "hand.raised") }
                    if let url = p.privacyURL {
                        Link(destination: url) { Label("\(p.company) privacy policy", systemImage: "link") }
                    }
                } header: {
                    Text("What will be shared")
                }
                Section("The question") {
                    Text(handoff.text).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            .navigationTitle("Send to \(p.title)?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: dismiss) }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        handoff.send()
                        dismiss()
                    } label: {
                        Text("Send to \(p.title)").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    Button("Don't Send", action: dismiss)
                }
                .padding()
                .background(.bar)
            }
        }
    }
}

extension View {
    /// Shows the "Send to ChatGPT / Claude?" sheet whenever `pending` is set.
    func externalAIConsent(_ pending: Binding<ExternalAIHandoff?>) -> some View {
        modifier(ExternalAIConsent(pending: pending))
    }
}
