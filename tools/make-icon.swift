// Draws the DeskRings app icon: a glass lens with three load bars, ringed by
// a blue-to-red load gauge, on a deep navy squircle.
// swift tools/make-icon.swift <out.png> [size]
import AppKit

let out = CommandLine.arguments[1]
let S = CGFloat(Double(CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "1024")!)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(S), pixelsHigh: Int(S), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext
let u = S / 1024
let cs = CGColorSpaceCreateDeviceRGB()
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r, green: g, blue: b, alpha: a) }
func grad(_ cols: [CGColor], _ locs: [CGFloat]) -> CGGradient { CGGradient(colorsSpace: cs, colors: cols as CFArray, locations: locs)! }

let body = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
let shape = CGPath(roundedRect: body, cornerWidth: 186 * u, cornerHeight: 186 * u, transform: nil)
let c = CGPoint(x: body.midX, y: body.midY + 4 * u)

// shadow under the tile
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14 * u), blur: 34 * u, color: rgb(0, 0, 0, 0.5))
ctx.addPath(shape); ctx.setFillColor(rgb(0, 0, 0)); ctx.fillPath()
ctx.restoreGState()

// tile: deep navy to near black, cool light from below
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
ctx.drawLinearGradient(grad([rgb(0.09, 0.13, 0.24), rgb(0.03, 0.04, 0.08)], [0, 1]),
                       start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.drawRadialGradient(grad([rgb(0.20, 0.55, 1.0, 0.45), rgb(0.20, 0.55, 1.0, 0)], [0, 1]),
                       startCenter: CGPoint(x: body.midX, y: body.minY + 140 * u), startRadius: 0,
                       endCenter: CGPoint(x: body.midX, y: body.minY + 140 * u), endRadius: 560 * u, options: [])
ctx.drawRadialGradient(grad([rgb(1, 1, 1, 0.10), rgb(1, 1, 1, 0)], [0, 1]),
                       startCenter: CGPoint(x: body.minX + 200 * u, y: body.maxY - 120 * u), startRadius: 0,
                       endCenter: CGPoint(x: body.minX + 200 * u, y: body.maxY - 120 * u), endRadius: 520 * u, options: [])
ctx.restoreGState()
// rim
ctx.addPath(shape); ctx.setStrokeColor(rgb(1, 1, 1, 0.16)); ctx.setLineWidth(3 * u); ctx.strokePath()

// progress ring: track + coral-to-amber arc with a glow
let R: CGFloat = 268 * u, lw: CGFloat = 64 * u
ctx.setLineCap(.round)
ctx.setLineWidth(lw)
ctx.setStrokeColor(rgb(1, 1, 1, 0.09))
ctx.addArc(center: c, radius: R, startAngle: gaugeFrom, endAngle: gaugeTo, clockwise: true)
ctx.strokePath()
let gaugeFrom: CGFloat = .pi * 1.25, gaugeTo: CGFloat = -.pi * 0.25     // 270 degrees, opening at the bottom
let start = gaugeFrom, end = gaugeFrom + (gaugeTo - gaugeFrom) * 0.8
// gradient along the arc: short segments, colour interpolated by position
func lerp(_ a: [CGFloat], _ b: [CGFloat], _ t: CGFloat) -> CGColor {
    rgb(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)
}
func gradientArc(center: CGPoint, radius: CGFloat, width: CGFloat, from a0: CGFloat, to a1: CGFloat,
                 stops: [[CGFloat]], glow: CGColor) {
    let n = 160
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 40 * u, color: glow)
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setLineWidth(width)
    for i in 0..<n {
        let t0 = CGFloat(i) / CGFloat(n), t1 = CGFloat(i + 1) / CGFloat(n)
        let seg = t0 * CGFloat(stops.count - 1)
        let k = min(Int(seg), stops.count - 2)
        ctx.setStrokeColor(lerp(stops[k], stops[k + 1], seg - CGFloat(k)))
        ctx.setLineCap(i == 0 || i == n - 1 ? .round : .butt)
        ctx.addArc(center: center, radius: radius, startAngle: a0 + (a1 - a0) * t0,
                   endAngle: a0 + (a1 - a0) * t1 + (i == n - 1 ? 0 : (a1 - a0) * 0.004), clockwise: a1 < a0)
        ctx.strokePath()
    }
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}
gradientArc(center: c, radius: R, width: lw, from: start, to: end,
            stops: [[0.04, 0.52, 1.0], [0.25, 0.80, 1.0], [1.0, 0.84, 0.10], [1.0, 0.30, 0.25]], glow: rgb(0.3, 0.6, 1.0, 0.7))
// bright head of the arc
let head = CGPoint(x: c.x + R * cos(end), y: c.y + R * sin(end))
ctx.drawRadialGradient(grad([rgb(1, 0.95, 0.85, 0.95), rgb(1, 0.8, 0.6, 0)], [0, 1]),
                       startCenter: head, startRadius: 0, endCenter: head, endRadius: 46 * u, options: [])

// glass lens
let lensR: CGFloat = 196 * u
let lens = CGPath(ellipseIn: CGRect(x: c.x - lensR, y: c.y - lensR, width: 2 * lensR, height: 2 * lensR), transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10 * u), blur: 30 * u, color: rgb(0, 0, 0, 0.45))
ctx.addPath(lens); ctx.setFillColor(rgb(0.08, 0.11, 0.20, 0.92)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(lens); ctx.clip()
ctx.drawLinearGradient(grad([rgb(1, 1, 1, 0.26), rgb(1, 1, 1, 0.06), rgb(0.5, 0.75, 1.0, 0.16)], [0, 0.55, 1]),
                       start: CGPoint(x: c.x, y: c.y + lensR), end: CGPoint(x: c.x, y: c.y - lensR), options: [])
// specular highlight
ctx.drawRadialGradient(grad([rgb(1, 1, 1, 0.55), rgb(1, 1, 1, 0)], [0, 1]),
                       startCenter: CGPoint(x: c.x - 70 * u, y: c.y + 120 * u), startRadius: 0,
                       endCenter: CGPoint(x: c.x - 70 * u, y: c.y + 120 * u), endRadius: 150 * u, options: [])
ctx.restoreGState()
ctx.addPath(lens); ctx.setStrokeColor(rgb(1, 1, 1, 0.42)); ctx.setLineWidth(4 * u); ctx.strokePath()

// three load bars inside the lens: CPU, RAM, GPU
let heights: [CGFloat] = [120, 196, 156]
let colors: [CGColor] = [rgb(0.30, 0.68, 1.0), rgb(1.0, 0.84, 0.20), rgb(1.0, 0.40, 0.33)]
for i in 0..<3 {
    let w: CGFloat = 52 * u, h = heights[i] * u
    let x = c.x + CGFloat(i - 1) * 78 * u - w / 2
    let r = CGRect(x: x, y: c.y - 104 * u, width: w, height: h)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4 * u), blur: 16 * u, color: colors[i].copy(alpha: 0.7)!)
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 18 * u, cornerHeight: 18 * u, transform: nil))
    ctx.setFillColor(colors[i]); ctx.fillPath()
    ctx.restoreGState()
    // glossy top on each bar
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: r, cornerWidth: 18 * u, cornerHeight: 18 * u, transform: nil)); ctx.clip()
    ctx.drawLinearGradient(grad([rgb(1, 1, 1, 0.45), rgb(1, 1, 1, 0)], [0, 1]),
                           start: CGPoint(x: 0, y: r.maxY), end: CGPoint(x: 0, y: r.maxY - 60 * u), options: [])
    ctx.restoreGState()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
