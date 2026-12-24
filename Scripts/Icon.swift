import AppKit

// Draw the same mark at each native icon resolution.
let directory = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    for scale in 1...2 {
        let dim = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: dim, pixelsHigh: dim,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let gc = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gc
        gc.cgContext.scaleBy(x: CGFloat(dim) / 1024, y: CGFloat(dim) / 1024)
        let inset = NSRect(x: 99, y: 99, width: 826, height: 826)
        let base = NSBezierPath(roundedRect: inset, xRadius: 201, yRadius: 201)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowOffset = NSSize(width: 0, height: -12)
        shadow.shadowColor = .black.withAlphaComponent(0.24)
        shadow.shadowBlurRadius = 18 * CGFloat(dim) / 1024
        shadow.set()
        NSColor.black.setFill()
        base.fill()
        NSGraphicsContext.restoreGraphicsState()
        let top = NSColor(srgbRed: 0.02, green: 0.53, blue: 0.42, alpha: 1)
        let bottom = NSColor(srgbRed: 0.04, green: 0.16, blue: 0.15, alpha: 1)
        NSGradient(starting: top, ending: bottom)!.draw(in: base, angle: -55)
        NSColor.white.withAlphaComponent(0.2).setStroke()
        base.lineWidth = 4
        base.stroke()
        for (i, h) in [205, 445, 305, 534, 205].enumerated() {
            let x = 512 + (i - 2) * 126
            let y = 512 + [0, -25, 0, 24, 0][i]
            let rect = NSRect(x: x - 38, y: y - h / 2, width: 76, height: h)
            let bar = NSBezierPath(roundedRect: rect, xRadius: 38, yRadius: 38)
            (i == 3 ? NSColor(srgbRed: 0.45, green: 0.96, blue: 0.78, alpha: 1) : NSColor.white).setFill()
            bar.fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        let filename = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: directory.appendingPathComponent(filename))
    }
}
