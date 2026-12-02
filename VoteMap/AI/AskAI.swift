import SwiftUI
import UIKit

/// A question about what's on screen, with the app's figures attached, that can be asked in the app's own
/// assistant or handed to ChatGPT, Claude or any other app the person uses. Only public figures from the screen
/// go into it, nothing about the person.
struct AskAIPrompt {
    let question: String
    /// The figures on screen, one fact per line.
    let context: [String]
    /// Where the figures come from, e.g. "Victorian Electoral Commission".
    var source: String? = nil
    /// The heading on the Apple Intelligence sheet (defaults to the question).
    var title: String? = nil

    /// The full message: the question, the app's figures, and a request for a balanced answer.
    var text: String {
        var lines = ["(From the AusVotes app, about Australian elections and politics.) \(question)", ""]
        if !context.isEmpty {
            lines.append("Figures shown in the app\(source.map { " (from the \($0))" } ?? ""):")
            lines += context.prefix(30).map { "- \($0)" }
            lines.append("")
        }
        lines.append("Please explain in plain English for someone who isn't an expert. Stay politically neutral: where parties disagree, give each side's view fairly. Say if anything is uncertain or still changing, and check current sources if you can.")
        // Pre-filled chat links have a length limit; keep well under it.
        let s = lines.joined(separator: "\n")
        return s.count > 1800 ? String(s.prefix(1800)) + "…" : s
    }

    private var encoded: String { text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&=+?#"))) ?? "" }
    /// Opens a new chat with the question typed in (the apps open these links when installed).
    var chatGPTURL: URL? { URL(string: "https://chatgpt.com/?q=\(encoded)") }
    var claudeURL: URL? { URL(string: "https://claude.ai/new?q=\(encoded)") }
}

/// "Ask AI" with a menu: the app's own assistant (where there is one), ChatGPT, Claude, any other app, or copy.
struct AskAIMenu<Label: View>: View {
    let prompt: AskAIPrompt
    /// Opens the app's built-in assistant, where the screen has one.
    var inApp: (() -> Void)? = nil
    @ViewBuilder var label: Label
    @State private var showOnDevice = false

    var body: some View {
        Menu {
            // Apple Intelligence answers inside the app, on the device: free, private, no account.
            Button { showOnDevice = true } label: {
                SwiftUI.Label("Ask Apple Intelligence", systemImage: "apple.intelligence")
            }
            if let inApp {
                Button { inApp() } label: { SwiftUI.Label("Ask in AusVotes", systemImage: "sparkles") }
            }
            Section("Open in") {
                if let url = prompt.chatGPTURL {
                    Button { open(url) } label: { SwiftUI.Label("ChatGPT", systemImage: "bubble.left.and.text.bubble.right") }
                }
                if let url = prompt.claudeURL {
                    Button { open(url) } label: { SwiftUI.Label("Claude", systemImage: "asterisk") }
                }
                ShareLink(item: prompt.text) {
                    SwiftUI.Label("Another app…", systemImage: "square.and.arrow.up")
                }
            }
            Button { UIPasteboard.general.string = prompt.text } label: {
                SwiftUI.Label("Copy question", systemImage: "doc.on.doc")
            }
        } label: {
            label
        }
        .sheet(isPresented: $showOnDevice) {
            PolicyAssistantView(ask: prompt, title: prompt.title ?? prompt.question)
        }
    }

    /// Copies the question too, so it's ready to paste if the chat opens without it (signed out, or the app
    /// ignores the pre-filled text).
    /// Opens through the system rather than the app's in-app browser, so the ChatGPT or Claude app opens when
    /// it's installed (these are universal links), and Safari otherwise.
    private func open(_ url: URL) {
        UIPasteboard.general.string = prompt.text
        UIApplication.shared.open(url)
    }
}

/// The "✨ Ask AI" pill, used for every Ask AI button so they all look the same.
struct AskAIPill: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "sparkles")
            Text("Ask AI")
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(Color.accentColor.opacity(0.15), in: .capsule)
        .fixedSize()
        .contentShape(.capsule)
    }
}

/// A list row in the same purple style as "Hear each side": a sparkles tile, "Ask AI", and what it will ask.
/// The whole row opens the Ask AI menu.
struct AskAIRow: View {
    let prompt: AskAIPrompt
    var subtitle: String
    var inApp: (() -> Void)? = nil

    var body: some View {
        AskAIMenu(prompt: prompt, inApp: inApp) {
            HStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(LinearGradient(colors: [.indigo, .purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: .rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ask AI").font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Ask AI: \(subtitle)")
    }
}

/// A small Ask AI button for card headers and rows: the same pill.
struct AskAIButton: View {
    let prompt: AskAIPrompt
    /// Kept for callers that asked for the title; the pill always shows it.
    var showsTitle = true

    var body: some View {
        AskAIMenu(prompt: prompt) { AskAIPill() }
            .buttonStyle(.borderless)
            .accessibilityLabel("Ask AI about this")
    }
}

extension EconSeries {
    /// "Inflation: 3.9% (Sep quarter 2026); a year earlier 3.2%; five years earlier 1.1%; range 0.9% to 7.8% since 2006".
    var askAISummary: String {
        guard let last = points.last else { return title }
        func back(_ years: Int) -> Double? {
            guard let t = Calendar.current.date(byAdding: .year, value: -years, to: last.date) else { return nil }
            return points.last { $0.date <= t }?.value
        }
        var parts = ["\(title): \(format(last.value))\(latest.isEmpty ? "" : " (\(latest))")"]
        if let y = back(1) { parts.append("a year earlier \(format(y))") }
        if let y = back(5) { parts.append("five years earlier \(format(y))") }
        if let lo = points.map(\.value).min(), let hi = points.map(\.value).max(), let first = points.first {
            parts.append("range \(format(lo)) to \(format(hi)) since \(Calendar.current.component(.year, from: first.date))")
        }
        return parts.joined(separator: "; ")
    }
}
