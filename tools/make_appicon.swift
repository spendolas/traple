// Builds Resources/AppIcon.icns: Lucide keyboard-music (ISC) in black on a white
// rounded-square background (Notion style), following the macOS app icon grid (824pt shape on
// a 1024pt canvas). Usage: swift tools/make_appicon.swift   (needs iconutil)
import Cocoa

let canvas: CGFloat = 1024
let shape: CGFloat = 824            // Apple's icon grid
let radius: CGFloat = shape * 0.2237 // close to the macOS squircle corner

func glyph(px: Int) -> NSImage {
    var svg = try! String(contentsOfFile: "tools/icons/keyboard-music.svg", encoding: .utf8)
    svg = svg.replacingOccurrences(of: "currentColor", with: "#111111")
        .replacingOccurrences(of: "width=\"24\"", with: "width=\"\(px)\"")
        .replacingOccurrences(of: "height=\"24\"", with: "height=\"\(px)\"")
    return NSImage(data: svg.data(using: .utf8)!)!
}

func master() -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    let origin = (canvas - shape) / 2
    let rect = NSRect(x: origin, y: origin, width: shape, height: shape)
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // soft drop shadow under the shape
    ctx.saveGraphicsState()
    let sh = NSShadow()
    sh.shadowColor = NSColor.black.withAlphaComponent(0.35)
    sh.shadowBlurRadius = 24
    sh.shadowOffset = NSSize(width: 0, height: -10)
    sh.set()
    NSColor.white.setFill()
    path.fill()
    ctx.restoreGraphicsState()

    // plain white face with a faint edge
    NSColor.white.setFill()
    path.fill()
    NSColor.black.withAlphaComponent(0.10).setStroke()
    path.lineWidth = 2
    path.stroke()

    // glyph, centered; Lucide's keyboard is 20x16 in a 24 grid, so it sits centered already
    let g: CGFloat = shape * 0.62
    let img = glyph(px: Int(g))
    img.draw(in: NSRect(x: (canvas - g) / 2, y: (canvas - g) / 2, width: g, height: g))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func png(_ rep: NSBitmapImageRep, size: Int) -> Data {
    let out = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: out)!
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    NSImage(size: NSSize(width: 1024, height: 1024), flipped: false) { _ in rep.draw(); return true }
        .draw(in: NSRect(x: 0, y: 0, width: size, height: size))
    NSGraphicsContext.restoreGraphicsState()
    return out.representation(using: .png, properties: [:])!
}

let m = master()
let set = "build/AppIcon.iconset"
try? FileManager.default.removeItem(atPath: set)
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! png(m, size: base).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base).png"))
    try! png(m, size: base * 2).write(to: URL(fileURLWithPath: "\(set)/icon_\(base)x\(base)@2x.png"))
}
try! png(m, size: 1024).write(to: URL(fileURLWithPath: "build/AppIcon-preview.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
print("wrote Resources/AppIcon.icns (status \(p.terminationStatus)) and build/AppIcon-preview.png")
