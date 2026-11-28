import SafariServices
import SwiftUI
import UIKit

/// Opens web links inside the app (Apple's in-app browser) instead of leaving the app.
/// Its share button adds "Open in Browser" (the person's default browser); "Copy" copies the link.
@MainActor
enum InAppBrowser {
    static func open(_ url: URL, from scene: UIWindowScene?) {
        guard let root = scene?.keyWindow?.rootViewController else {
            UIApplication.shared.open(url)
            return
        }
        // Present on top of whatever is showing, including sheets (e.g. a seat's details).
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let safari = SFSafariViewController(url: url)
        safari.dismissButtonStyle = .done
        safari.preferredControlTintColor = .tintColor
        safari.delegate = Coordinator.shared
        top.present(safari, animated: true)
    }

    @MainActor final class Coordinator: NSObject, @preconcurrency SFSafariViewControllerDelegate {
        static let shared = Coordinator()

        func safariViewController(_ controller: SFSafariViewController, activityItemsFor URL: URL,
                                  title: String?) -> [UIActivity] {
            [OpenInBrowserActivity()]   // the share sheet already has Copy (copies the link)
        }
    }
}

/// Opens the page in the person's default web browser (Safari, Chrome, etc.).
private final class OpenInBrowserActivity: UIActivity {
    private var url: URL?
    override var activityTitle: String? { "Open in Browser" }
    override var activityImage: UIImage? { UIImage(systemName: "safari") }
    override var activityType: UIActivity.ActivityType? { .init("au.ausvotes.openInBrowser") }
    override func canPerform(withActivityItems items: [Any]) -> Bool { items.contains { $0 is URL } }
    override func prepare(withActivityItems items: [Any]) { url = items.compactMap { $0 as? URL }.first }
    override func perform() {
        if let url { UIApplication.shared.open(url) }   // http(s) links open in the default browser
        activityDidFinish(true)
    }
}

extension View {
    /// Every `Link` / openURL below this view opens web pages in the in-app browser.
    func opensLinksInApp() -> some View { modifier(OpensLinksInApp()) }
}

private struct OpensLinksInApp: ViewModifier {
    @State private var scene: UIWindowScene?
    func body(content: Content) -> some View {
        content
            .background(SceneReader(scene: $scene))
            .environment(\.openURL, OpenURLAction { url in
                guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return .systemAction }
                InAppBrowser.open(url, from: scene)
                return .handled
            })
    }
}

/// Finds the window scene this view lives in (each iPad window gets its own browser).
private struct SceneReader: UIViewRepresentable {
    @Binding var scene: UIWindowScene?
    func makeUIView(context: Context) -> UIView { Probe(onScene: { s in Task { @MainActor in scene = s } }) }
    func updateUIView(_ uiView: UIView, context: Context) {}

    final class Probe: UIView {
        let onScene: (UIWindowScene?) -> Void
        init(onScene: @escaping (UIWindowScene?) -> Void) { self.onScene = onScene; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func didMoveToWindow() { super.didMoveToWindow(); onScene(window?.windowScene) }
    }
}
