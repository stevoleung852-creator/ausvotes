import SwiftUI

/// Picks up where the launch screen leaves off (the icon on dark navy, from Info.plist's UILaunchScreen), so there's
/// no jump: the icon's blue and orange glows bloom in from the corners, then the whole thing fades away to the app.
struct SplashView: View {
    @Binding var isShowing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = false
    @State private var leaving = false

    var body: some View {
        ZStack {
            Color("LaunchBackground")
            // The icon's lighting, at screen size: blue from the top left, orange from the bottom right.
            GeometryReader { geo in
                let d = max(geo.size.width, geo.size.height) * 1.1
                ZStack {
                    RadialGradient(colors: [Color(red: 0.0, green: 0.36, blue: 0.85).opacity(0.75), .clear],
                                   center: .topLeading, startRadius: 0, endRadius: d * 0.7)
                    RadialGradient(colors: [Color(red: 0.95, green: 0.42, blue: 0.08).opacity(0.65), .clear],
                                   center: .bottomTrailing, startRadius: 0, endRadius: d * 0.6)
                }
            }
            .opacity(glow ? 1 : 0)
            Image("LaunchLogo")
                .shadow(color: .black.opacity(glow ? 0.45 : 0), radius: 18, y: 8)
                .scaleEffect(leaving && !reduceMotion ? 1.12 : 1)
        }
        .ignoresSafeArea()
        .opacity(leaving ? 0 : 1)
        .allowsHitTesting(!leaving)
        .accessibilityHidden(true)
        .task {
            withAnimation(.easeOut(duration: 0.45)) { glow = true }
            try? await Task.sleep(for: .milliseconds(650))
            withAnimation(.easeIn(duration: 0.35)) { leaving = true }
            try? await Task.sleep(for: .milliseconds(400))
            isShowing = false
        }
    }
}
