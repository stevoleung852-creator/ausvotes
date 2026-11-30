import SwiftUI
import Charts
import UIKit

/// Tap a chart to show the exact figures for that point (tap the same spot again to hide them),
/// or press, hold still, and slide to sweep across it (full-screen charts: just slide). The readout stays
/// after you lift your finger. A plain swipe still scrolls the page.
struct PressAndHoldSelection<X: Plottable>: ViewModifier {
    @Binding var selection: X?
    /// Sweep on any sideways slide, no hold needed. Only for charts not inside a scrolling page
    /// (full screen), since there it would stop the page scrolling.
    var slideImmediately = false
    /// Where the current selection was made, so a second tap on the same spot can clear it.
    @State private var lastX: CGFloat?
    /// True while the readout follows a mouse or trackpad pointer (iPad), so it can hide when the pointer leaves.
    @State private var fromHover = false

    func body(content: Content) -> some View {
        content.chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    // Mouse or trackpad (iPad): the readout follows the pointer; a click pins it.
                    .onContinuousHover(coordinateSpace: .local) { phase in
                        switch phase {
                        case .active(let location):
                            if selection == nil || fromHover {
                                fromHover = true
                                select(at: location, proxy: proxy, geo: geo)
                            }
                        case .ended:
                            if fromHover { selection = nil; lastX = nil; fromHover = false }
                        }
                    }
                    .onTapGesture(coordinateSpace: .local) { location in
                        if fromHover {   // click while hovering: keep this point shown
                            fromHover = false
                            select(at: location, proxy: proxy, geo: geo)
                            return
                        }
                        if selection != nil, let last = lastX, abs(location.x - last) < 14 {
                            selection = nil
                            lastX = nil
                        } else {
                            select(at: location, proxy: proxy, geo: geo)
                        }
                    }
                    // Slide sideways to sweep across the chart straight away. Only sideways moves count,
                    // so an up-or-down swipe still scrolls the page.
                    .modifier(SlideToSelect(enabled: slideImmediately) { location in
                        fromHover = false
                        select(at: location, proxy: proxy, geo: geo)
                    })
                    // On a scrolling page: hold still, then slide. A UIKit long press that gives up as soon as the
                    // finger moves, so any swipe (even one that rests a moment first) scrolls the page instead.
                    .gesture(HoldToSlide { location in
                        fromHover = false
                        select(at: location, proxy: proxy, geo: geo)
                    })
            }
        }
        .sensoryFeedback(.selection, trigger: fromHover ? nil : selection.map { "\($0)" })
    }

    private func select(at location: CGPoint, proxy: ChartProxy, geo: GeometryProxy) {
        guard let anchor = proxy.plotFrame else { return }
        let frame = geo[anchor]
        let x = min(max(location.x - frame.origin.x, 0), frame.width - 1)
        if let v: X = proxy.value(atX: x) {
            selection = v
            lastX = location.x
        }
    }
}

extension View {
    func pressAndHoldSelection<X: Plottable>(_ selection: Binding<X?>, slideImmediately: Bool = false) -> some View {
        modifier(PressAndHoldSelection(selection: selection, slideImmediately: slideImmediately))
    }
}

/// Small card shown above a selected point.
struct ChartReadout<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 2) { content }
            .font(.caption)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(Color(.secondarySystemBackground).opacity(0.97), in: .rect(cornerRadius: 8))
            .shadow(color: .black.opacity(0.25), radius: 4, y: 2)
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(.separator, lineWidth: 0.5))
            .fixedSize()
    }
}

/// One line in a readout: coloured dot, label, value.
struct ReadoutRow: View {
    let color: Color
    let label: String
    let value: String
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).monospacedDigit().fontWeight(.semibold)
        }
    }
}

/// Hint line under charts that support press-and-hold.
struct PressHint: View {
    var body: some View {
        Label("Tap or point at the chart for exact numbers, or press and slide", systemImage: "hand.point.up.left")
            .font(.caption2).foregroundStyle(.secondary)
    }
}

/// Full-screen charts: any slide sweeps the readout, no hold needed. Not attached at all on scrolling
/// pages, where it would take the swipe away from the page.
private struct SlideToSelect: ViewModifier {
    let enabled: Bool
    let onSlide: (CGPoint) -> Void
    func body(content: Content) -> some View {
        if enabled {
            content.simultaneousGesture(
                DragGesture(minimumDistance: 6, coordinateSpace: .local).onChanged { onSlide($0.location) })
        } else {
            content
        }
    }
}


/// Press and hold still (about a third of a second), then slide: reports where the finger is. Fails as soon as the finger
/// moves before then, and never blocks the page's own scrolling, so swipes that start on a chart still scroll.
private struct HoldToSlide: UIGestureRecognizerRepresentable {
    let onChange: (CGPoint) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0.35
        g.allowableMovement = 8
        g.delegate = context.coordinator
        return g
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: onChange(context.converter.localLocation)
        default: break
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
