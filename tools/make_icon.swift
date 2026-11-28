import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation
// Australia silhouette from the app's federal boundaries (all electorates filled the same colour).
let geo = try! JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1]))) as! [String: Any]
var rings: [[(Double, Double)]] = []
for f in geo["features"] as! [[String: Any]] {
    let g = f["geometry"] as! [String: Any]
    let polys: [[[[Double]]]] = (g["type"] as! String) == "MultiPolygon" ? g["coordinates"] as! [[[[Double]]]] : [g["coordinates"] as! [[[Double]]]]
    for p in polys { rings.append(p[0].map { ($0[0], $0[1]) }) }
}
func area(_ r: [(Double, Double)]) -> Double {
    var a = 0.0; for i in 0..<r.count { let p = r[i], q = r[(i + 1) % r.count]; a += p.0 * q.1 - q.0 * p.1 }; return abs(a) / 2
}
rings = rings.filter { area($0) > 0.002 }       // drop tiny islands, keep Tasmania
let lonMin = 112.9, lonMax = 153.7, latMin = -43.7, latMax = -10.6
let k = cos(27.0 * .pi / 180)                    // simple projection so Australia isn't stretched
let w = (lonMax - lonMin) * k, h = latMax - latMin
let s = 1024.0, box = 720.0
let scale = box / max(w, h)
let ox = (s - w * scale) / 2, oy = (s - h * scale) / 2 + 20
func pt(_ c: (Double, Double)) -> CGPoint { CGPoint(x: ox + (c.0 - lonMin) * k * scale, y: oy + (c.1 - latMin) * scale) }

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func c(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(colorSpace: cs, components: [r, g, b, a])! }
let grad = CGGradient(colorsSpace: cs, colors: [c(0.07, 0.20, 0.48), c(0.05, 0.55, 0.62)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 1024), end: CGPoint(x: 1024, y: 0), options: [])
let path = CGMutablePath()
for r in rings { path.addLines(between: r.map(pt)); path.closeSubpath() }
// soft shadow, then white land (a thin same-colour stroke hides seams between electorates)
// Fill each ring on its own (one combined path lets overlapping rings cancel out), inside a
// transparency layer so the shadow is cast by the whole silhouette once.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0, 0, 0, 0.30))
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
ctx.setFillColor(c(0.98, 0.98, 1.0)); ctx.setStrokeColor(c(0.98, 0.98, 1.0))
ctx.setLineWidth(2.5); ctx.setLineJoin(.round)
for r in rings {
    ctx.addLines(between: r.map(pt)); ctx.closePath(); ctx.drawPath(using: .eoFillStroke)
}
ctx.endTransparencyLayer()
ctx.restoreGState()
// tick badge over central Australia
let centre = pt((134.0, -25.0))
ctx.setFillColor(c(0.87, 0.21, 0.20))
ctx.fillEllipse(in: CGRect(x: centre.x - 120, y: centre.y - 120, width: 240, height: 240))
ctx.setStrokeColor(c(1, 1, 1)); ctx.setLineWidth(40); ctx.setLineCap(.round); ctx.setLineJoin(.round)
ctx.move(to: CGPoint(x: centre.x - 58, y: centre.y + 2)); ctx.addLine(to: CGPoint(x: centre.x - 14, y: centre.y - 42))
ctx.addLine(to: CGPoint(x: centre.x + 62, y: centre.y + 52)); ctx.strokePath()
let out = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[2]) as CFURL, UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(out, ctx.makeImage()!, nil); CGImageDestinationFinalize(out)
