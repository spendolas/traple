// Renders tools/icons/*.svg (Lucide, ISC) to template PNGs in Resources/.
// Usage: swift tools/make_icons.swift
// statusicon.png = keyboard-music, statusicon_off.png = same with a slash, @ 18pt x3; menu_download.png = download @ 14pt x3.
import Cocoa

func render(_ svgPath: String, points: CGFloat, to out: String) {
    var svg = try! String(contentsOfFile: svgPath, encoding: .utf8)
    svg = svg.replacingOccurrences(of: "currentColor", with: "#000000")
    let px = Int(points * 3)
    svg = svg.replacingOccurrences(of: "width=\"24\"", with: "width=\"\(px)\"")
             .replacingOccurrences(of: "height=\"24\"", with: "height=\"\(px)\"")
    guard let img = NSImage(data: svg.data(using: .utf8)!) else { fatalError("can't load \(svgPath)") }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
    print("wrote \(out) (\(px)px)")
}

render("tools/icons/keyboard-music.svg", points: 18, to: "Resources/statusicon.png")
render("tools/icons/keyboard-music-off.svg", points: 18, to: "Resources/statusicon_off.png")
render("tools/icons/download.svg", points: 14, to: "Resources/menu_download.png")
