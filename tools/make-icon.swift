// Draws Jot's app icon at every size macOS needs into an .iconset folder.
// Usage: make-icon <output.iconset>   (build.sh then runs iconutil to make AppIcon.icns)
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func hex(_ s: String, _ a: CGFloat = 1) -> NSColor {
    let v = UInt32(s.dropFirst(), radix: 16)!
    return NSColor(srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a)
}

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSGraphicsContext.current?.imageInterpolation = .high
    let s = CGFloat(px)

    // Body: Apple's icon grid (824/1024 square, ~185/1024 corner radius) with a soft drop shadow.
    let inset = s * 100 / 1024
    let body = NSRect(x: inset, y: inset * 1.15, width: s - 2 * inset, height: s - 2 * inset)
    let radius = s * 185 / 1024
    let shape = NSBezierPath(roundedRect: body, xRadius: radius, yRadius: radius)
    NSGraphicsContext.saveGraphicsState()
    let sh = NSShadow()
    sh.shadowBlurRadius = s * 0.025
    sh.shadowOffset = NSSize(width: 0, height: -s * 0.012)
    sh.shadowColor = NSColor.black.withAlphaComponent(0.35)
    sh.set()
    hex("#262B45").setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [hex("#3A4170"), hex("#1A1E33")])!.draw(in: shape, angle: -90)
    // subtle top highlight
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.white.withAlphaComponent(0)])!
        .draw(in: NSBezierPath(roundedRect: body.insetBy(dx: s * 0.004, dy: s * 0.004), xRadius: radius, yRadius: radius), angle: -90)

    // The sticky note, slightly tilted, with a folded corner.
    NSGraphicsContext.saveGraphicsState()
    let t = NSAffineTransform()
    t.translateX(by: body.midX, yBy: body.midY - s * 0.01)
    t.rotate(byDegrees: -6)
    t.concat()
    let w = s * 0.50
    let r = NSRect(x: -w / 2, y: -w / 2, width: w, height: w)
    let fold = w * 0.22
    let note = NSBezierPath()
    note.move(to: NSPoint(x: r.minX, y: r.minY))
    note.line(to: NSPoint(x: r.maxX - fold, y: r.minY))
    note.line(to: NSPoint(x: r.maxX, y: r.minY + fold))
    note.line(to: NSPoint(x: r.maxX, y: r.maxY))
    note.line(to: NSPoint(x: r.minX, y: r.maxY))
    note.close()
    NSGraphicsContext.saveGraphicsState()
    let ns = NSShadow()
    ns.shadowBlurRadius = s * 0.035
    ns.shadowOffset = NSSize(width: s * 0.006, height: -s * 0.02)
    ns.shadowColor = NSColor.black.withAlphaComponent(0.45)
    ns.set()
    hex("#FFD84D").setFill()
    note.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(colors: [hex("#FFF0A0"), hex("#FFD23F")])!.draw(in: note, angle: -90)

    let flap = NSBezierPath()
    flap.move(to: NSPoint(x: r.maxX - fold, y: r.minY))
    flap.line(to: NSPoint(x: r.maxX, y: r.minY + fold))
    flap.line(to: NSPoint(x: r.maxX - fold * 0.92, y: r.minY + fold * 0.92))
    flap.close()
    hex("#E0A800").setFill()
    flap.fill()

    // Content: a ticked box + line, then two lines.
    let ink = hex("#5B4500", 0.85)
    let lineH = w * 0.075
    let left = r.minX + w * 0.15
    let rows: [(CGFloat, CGFloat)] = [(0.70, 0.52), (0.47, 0.70), (0.26, 0.48)]
    for (i, row) in rows.enumerated() {
        let y = r.minY + w * row.0
        var x = left
        if i == 0 {
            let box = NSRect(x: x, y: y - lineH * 0.55, width: lineH * 2.1, height: lineH * 2.1)
            let bp = NSBezierPath(roundedRect: box, xRadius: lineH * 0.45, yRadius: lineH * 0.45)
            bp.lineWidth = max(1, lineH * 0.42)
            ink.setStroke(); bp.stroke()
            let tick = NSBezierPath()
            tick.move(to: NSPoint(x: box.minX + box.width * 0.22, y: box.midY))
            tick.line(to: NSPoint(x: box.minX + box.width * 0.44, y: box.minY + box.height * 0.26))
            tick.line(to: NSPoint(x: box.maxX + box.width * 0.10, y: box.maxY + box.height * 0.12))
            tick.lineWidth = max(1, lineH * 0.55)
            tick.lineCapStyle = .round; tick.lineJoinStyle = .round
            hex("#2E8B57").setStroke(); tick.stroke()
            x = box.maxX + lineH * 1.1
        }
        let bar = NSRect(x: x, y: y, width: left + w * row.1 - x + (i == 0 ? w * 0.18 : 0), height: lineH)
        ink.withAlphaComponent(i == 0 ? 0.45 : 0.8).setFill()
        NSBezierPath(roundedRect: bar, xRadius: lineH / 2, yRadius: lineH / 2).fill()
    }
    NSGraphicsContext.restoreGraphicsState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"
        try! draw(size * scale).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
    }
}
print("icons written to \(out)")
