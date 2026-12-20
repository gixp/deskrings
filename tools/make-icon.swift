// Draws the DeskRings icon: three load rings on a dark squircle.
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

// macOS icon grid: 824 pt body centred in 1024
let body = CGRect(x: 100 * u, y: 100 * u, width: 824 * u, height: 824 * u)
let shape = CGPath(roundedRect: body, cornerWidth: 185 * u, cornerHeight: 185 * u, transform: nil)

// drop shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12 * u), blur: 28 * u, color: NSColor.black.withAlphaComponent(0.45).cgColor)
ctx.addPath(shape); ctx.setFillColor(NSColor.black.cgColor); ctx.fillPath()
ctx.restoreGState()

// background gradient
ctx.saveGState()
ctx.addPath(shape); ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [NSColor(red: 0.13, green: 0.14, blue: 0.22, alpha: 1).cgColor,
                             NSColor(red: 0.04, green: 0.04, blue: 0.07, alpha: 1).cgColor] as CFArray,
                    locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
// soft glow behind the rings
let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                      colors: [NSColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 0.30).cgColor,
                               NSColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 0).cgColor] as CFArray,
                      locations: [0, 1])!
let c = CGPoint(x: body.midX, y: body.midY)
ctx.drawRadialGradient(glow, startCenter: c, startRadius: 0, endCenter: c, endRadius: 420 * u, options: [])
// glass sheen on the top half
let sheen = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                       colors: [NSColor.white.withAlphaComponent(0.10).cgColor, NSColor.white.withAlphaComponent(0).cgColor] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(sheen, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.midY), options: [])
ctx.restoreGState()

// rim light
ctx.addPath(shape)
ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
ctx.setLineWidth(3 * u)
ctx.strokePath()

// Three load rings in a row, the way the app sits on the desktop.
let blue = NSColor(red: 0.04, green: 0.52, blue: 1.0, alpha: 1)
let yellow = NSColor(red: 1.0, green: 0.84, blue: 0.04, alpha: 1)
let red = NSColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1)
let r: CGFloat = 78 * u
let lw: CGFloat = 28 * u
let rings: [(CGFloat, CGFloat, NSColor)] = [(272, 0.42, blue), (512, 0.86, yellow), (752, 0.97, red)]
ctx.setLineCap(.round)
for (x, f, col) in rings {
    let c = CGPoint(x: x * u, y: 540 * u)
    ctx.setLineWidth(lw)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: 2 * .pi, clockwise: false)
    ctx.strokePath()
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 22 * u, color: col.withAlphaComponent(0.6).cgColor)
    ctx.setStrokeColor(col.cgColor)
    ctx.addArc(center: c, radius: r, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * f, clockwise: true)
    ctx.strokePath()
    ctx.restoreGState()
    // label bar under each ring
    let bw: CGFloat = 92 * u, bh: CGFloat = 22 * u
    ctx.addPath(CGPath(roundedRect: CGRect(x: c.x - bw / 2, y: 370 * u, width: bw, height: bh),
                       cornerWidth: bh / 2, cornerHeight: bh / 2, transform: nil))
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.55).cgColor)
    ctx.fillPath()
}

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
