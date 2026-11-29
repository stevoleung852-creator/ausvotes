import SwiftUI
import MapKit
import CoreImage.CIFilterBuiltins

/// A small, still map of one electorate's boundary, coloured by who's ahead. The map underneath is grey so
/// the party colour stands out (the Nationals' green would otherwise blend into green countryside).
struct SeatMiniMap: View {
    let shape: SeatShape
    let color: Color
    @Environment(\.colorScheme) private var scheme
    @State private var image: UIImage?
    @State private var expanded = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(.secondarySystemBackground)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: "\(shape.name)-\(Int(geo.size.width))-\(scheme == .dark)") {
                image = await Self.render(shape: shape, color: UIColor(color), size: geo.size, dark: scheme == .dark)
            }
        }
        .frame(height: 220)
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.footnote.weight(.semibold))
                .padding(8).background(.ultraThinMaterial, in: .circle)
                .padding(10)
        }
        .contentShape(.rect)
        .onTapGesture { expanded = true }
        .fullScreenCover(isPresented: $expanded) {
            SeatMapFullScreen(shape: shape, color: color)
        }
        .accessibilityElement()
        .accessibilityLabel("Map of \(shape.name)")
        .accessibilityHint("Opens a larger map you can move and zoom")
        .accessibilityAddTraits(.isButton)
    }

    /// Snapshot the area, turn it grey, and draw the boundary on top.
    private static func render(shape: SeatShape, color: UIColor, size: CGSize, dark: Bool) async -> UIImage? {
        guard size.width > 10 else { return nil }
        let rect = shape.polygons.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        let options = MKMapSnapshotter.Options()
        options.mapRect = rect.insetBy(dx: -rect.size.width * 0.2, dy: -rect.size.height * 0.2)
        options.size = size
        options.pointOfInterestFilter = .excludingAll
        options.traitCollection = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        guard let snap = try? await MKMapSnapshotter(options: options).start() else { return nil }

        let grey: UIImage = {
            let filter = CIFilter.colorControls()
            filter.inputImage = CIImage(image: snap.image)
            filter.saturation = 0
            guard let out = filter.outputImage,
                  let cg = CIContext().createCGImage(out, from: out.extent) else { return snap.image }
            return UIImage(cgImage: cg, scale: snap.image.scale, orientation: .up)
        }()

        let format = UIGraphicsImageRendererFormat()
        format.scale = snap.image.scale
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            grey.draw(in: CGRect(origin: .zero, size: size))
            let path = UIBezierPath()
            for polygon in shape.polygons {
                let pts = polygon.points()
                for i in 0..<polygon.pointCount {
                    let p = snap.point(for: pts[i].coordinate)
                    i == 0 ? path.move(to: p) : path.addLine(to: p)
                }
                path.close()
            }
            color.withAlphaComponent(0.35).setFill()
            path.fill()
            color.setStroke()
            path.lineWidth = 2.5
            path.lineJoinStyle = .round
            path.stroke()
        }
    }
}

/// The electorate on a map you can move and zoom, grey underneath with the seat in its party colour.
/// Close returns to the page it was opened from.
struct SeatMapFullScreen: View {
    let shape: SeatShape
    let color: Color
    @Environment(\.dismiss) private var dismiss
    @State private var position: MapCameraPosition
    /// Bumped as the map moves, so the boundary is redrawn in the right place.
    @State private var cameraTick = 0

    init(shape: SeatShape, color: Color) {
        self.shape = shape
        self.color = color
        let rect = shape.polygons.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        _position = State(initialValue: .rect(rect.insetBy(dx: -rect.size.width * 0.25, dy: -rect.size.height * 0.25)))
    }

    /// Boundary points, thinned out for very detailed (rural) electorates so redrawing stays smooth.
    private var rings: [[CLLocationCoordinate2D]] {
        shape.polygons.map { polygon in
            let n = polygon.pointCount, pts = polygon.points()
            let step = max(1, n / 1500)
            return stride(from: 0, to: n, by: step).map { pts[$0].coordinate }
        }
    }

    var body: some View {
        let rings = rings
        NavigationStack {
            MapReader { proxy in
                Map(position: $position, interactionModes: [.pan, .zoom])
                    .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                    .saturation(0)
                    .onMapCameraChange(frequency: .continuous) { _ in cameraTick &+= 1 }
                    .overlay {
                        GeometryReader { _ in
                            let shape = outline(rings, proxy: proxy, tick: cameraTick)
                            ZStack {
                                shape.fill(color.opacity(0.35))
                                shape.stroke(color, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                            }
                        }
                        .allowsHitTesting(false)
                    }
                    .task {   // the first camera event can arrive before the map has a size
                        for _ in 0..<6 {
                            try? await Task.sleep(for: .milliseconds(250))
                            cameraTick &+= 1
                        }
                    }
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle(shape.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private func outline(_ rings: [[CLLocationCoordinate2D]], proxy: MapProxy, tick: Int) -> Path {
        Path { path in
            for ring in rings {
                let points = ring.compactMap { proxy.convert($0, to: .local) }
                guard let first = points.first else { continue }
                path.move(to: first)
                for p in points.dropFirst() { path.addLine(to: p) }
                path.closeSubpath()
            }
        }
    }
}
