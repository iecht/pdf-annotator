import AppKit
// Draws the app icon: a page with text lines and one highlighted line.
let out = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let s = CGFloat(px) / 1024
        func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> NSBezierPath {
            NSBezierPath(roundedRect: NSRect(x: x * s, y: y * s, width: w * s, height: h * s), xRadius: r * s, yRadius: r * s)
        }
        NSGradient(starting: NSColor(red: 0.27, green: 0.56, blue: 0.98, alpha: 1),
                   ending: NSColor(red: 0.36, green: 0.32, blue: 0.86, alpha: 1))!.draw(in: box(100, 100, 824, 824, 185), angle: -90)
        NSColor.white.setFill(); box(272, 212, 480, 600, 36).fill()
        NSColor.systemYellow.setFill(); box(300, 490, 424, 92, 20).fill()
        NSColor(white: 0.35, alpha: 1).setFill()
        for (y, w) in [(700, 300), (615, 370), (520, 360), (425, 370), (340, 250)] { box(332, CGFloat(y), CGFloat(w), 34, 17).fill() }
        try rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
    }
}
