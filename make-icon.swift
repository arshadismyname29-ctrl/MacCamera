import AppKit
let dir = CommandLine.arguments[1]
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(white: 0.93, alpha: 1), ending: NSColor(white: 0.74, alpha: 1))!.draw(in: body, angle: -90)
    func disc(_ r: CGFloat, _ c: NSColor, x: CGFloat = 512, y: CGFloat = 512) {
        c.setFill(); NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)).fill()
    }
    disc(285, NSColor(white: 0.13, alpha: 1)); disc(235, NSColor(white: 0.24, alpha: 1))
    NSGradient(starting: NSColor(red: 0.16, green: 0.42, blue: 0.85, alpha: 1), ending: NSColor(red: 0.03, green: 0.05, blue: 0.16, alpha: 1))!
        .draw(in: NSBezierPath(ovalIn: NSRect(x: 322, y: 322, width: 380, height: 380)), angle: -60)
    disc(80, NSColor(red: 0.02, green: 0.03, blue: 0.09, alpha: 1)); disc(38, NSColor(white: 1, alpha: 0.85), x: 440, y: 600)
    disc(30, NSColor(red: 1, green: 0.78, blue: 0.1, alpha: 1), x: 805, y: 805)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(dir)/icon_\(name).png"))
}
