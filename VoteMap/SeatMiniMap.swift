import SwiftUI
import MapKit

/// A small, still map of one electorate's boundary, coloured by who's ahead.
struct SeatMiniMap: View {
    let shape: SeatShape
    let color: Color

    var body: some View {
        let rect = shape.polygons.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        // Leave a margin so the boundary isn't flush with the edges.
        let padded = rect.insetBy(dx: -rect.size.width * 0.2, dy: -rect.size.height * 0.2)
        Map(initialPosition: .rect(padded), interactionModes: []) {
            ForEach(Array(shape.polygons.enumerated()), id: \.offset) { _, polygon in
                MapPolygon(polygon)
                    .foregroundStyle(color.opacity(0.35))
                    .stroke(color, lineWidth: 2.5)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .frame(height: 220)
        .accessibilityLabel("Map of \(shape.name)")
    }
}
