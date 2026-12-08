// Builds Resources/AppIcon.icns: Lucide keyboard-music (ISC) in black on a white
// rounded-square background (Notion style), following the macOS app icon grid
// (824pt shape on a 1024pt canvas). Usage: swift tools/make_appicon.swift
// Needs iconutil (ships with macOS).
import Cocoa

let shapeRatio: CGFloat = 824.0 / 1024.0   // Apple's icon grid
let cornerRatio: CGFloat = 0.2237           // close to the macOS squircle corner

// Each size is drawn natively from vector (no downscaling of a big bitmap), and
// small sizes get a heavier stroke so the glyph stays crisp.
func glyph(px: Int, stroke: String) -> NSImage {
    var svg = try! String(contentsOfFile: "tools/icons/keyboard-music.svg", encoding: .utf8)
    svg = svg.replacingOccurrences(of: "currentColor", with: "#111111")
        .replacingOccurrences(of: "stroke-width=\"2\"", with: "stroke-width=\"\(stroke)\"")
        .replacingOccurrences(of: "width=\"24\"", with: "width=\"\(px)\"")
        .replacingOccurrences(of: "height=\"24\"", with: "height=\"\(px)\"")
    return NSImage(data: svg.data(using: .utf8)!)!
}

func render(size: Int) -> Data {
    let c = CGFloat(size)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high

    let shape = (c * shapeRatio).rounded()
    let origin = ((c - shape) / 2).rounded()
    let rect = NSRect(x: origin, y: origin, width: shape, height: shape)
    let path = NSBezierPath(roundedRect: rect, xRadius: shape * cornerRatio, yRadius: shape * cornerRatio)

    if size >= 64 {   // soft drop shadow; skipped on tiny sizes where it only blurs
        ctx.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor.black.withAlphaComponent(0.30)
        sh.shadowBlurRadius = c * 0.022
        sh.shadowOffset = NSSize(width: 0, height: -c * 0.010)
        sh.set()
        NSColor.white.setFill()
        path.fill()
        ctx.restoreGraphicsState()
    }
    NSColor.white.setFill()
    path.fill()
    NSColor.black.withAlphaComponent(size >= 64 ? 0.10 : 0.25).setStroke()
    path.lineWidth = max(1, c / 512)
    path.stroke()

    let g = (shape * 0.62).rounded()
    let stroke = size <= 32 ? "3" : (size <= 128 ? "2.5" : "2")
    glyph(px: Int(g), stroke: stroke)
        .draw(in: NSRect(x: ((c - g) / 2).rounded(), y: ((c - g) / 2).rounded(), width: g, height: g))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = "build/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(size: base).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base).png"))
    try! render(size: base * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base)@2x.png"))
}
try! render(size: 1024).write(to: URL(fileURLWithPath: "build/AppIcon-preview.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print("wrote Resources/AppIcon.icns (status \(p.terminationStatus)) and build/AppIcon-preview.png")
