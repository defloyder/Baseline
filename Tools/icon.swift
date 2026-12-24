import AppKit
// Рисует иконку приложения в набор .iconset
let out = CommandLine.arguments[1]
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                   ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let t = NSAffineTransform(); t.scale(by: CGFloat(px) / 1024); t.concat()
    let body = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 190, yRadius: 190)
    NSGradient(starting: NSColor(srgbRed: 0.30, green: 0.62, blue: 1, alpha: 1), ending: NSColor(srgbRed: 0.06, green: 0.25, blue: 0.62, alpha: 1))!.draw(in: body, angle: -90)
    for (i, h) in [170, 300, 230, 440, 340].enumerated() {
        let r = NSRect(x: 232 + i * 118, y: 292, width: 88, height: h)
        NSColor.white.withAlphaComponent(i == 3 ? 1 : 0.72).setFill()
        NSBezierPath(roundedRect: r, xRadius: 44, yRadius: 44).fill()
    }
    NSGraphicsContext.current?.flushGraphics()
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
