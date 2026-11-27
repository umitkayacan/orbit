import AppKit

enum Icon {
    /// Template (monochrome) ring icon for the menu bar.
    static func statusImage() -> NSImage {
        let img = NSImage(size: CGSize(width: 18, height: 18), flipped: false) { rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let n = 6
            for i in 0..<n {
                let mid = 90 - CGFloat(i) * 60
                let p = NSBezierPath()
                p.appendArc(withCenter: c, radius: 8, startAngle: mid + 24, endAngle: mid - 24, clockwise: true)
                p.appendArc(withCenter: c, radius: 4, startAngle: mid - 24, endAngle: mid + 24, clockwise: false)
                p.close()
                NSColor.black.withAlphaComponent(i == 1 ? 1 : 0.75).setFill()
                p.fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    /// 1024 px app icon: purple slices, one green accent, a document in the middle.
    static func writeAppIcon(to url: URL) {
        let size = 1024
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let s = CGFloat(size)
        let bg = NSBezierPath(roundedRect: CGRect(x: 100, y: 100, width: s - 200, height: s - 200), xRadius: 185, yRadius: 185)
        NSGradient(colors: [NSColor(srgbRed: 0.98, green: 0.97, blue: 1, alpha: 1),
                            NSColor(srgbRed: 0.90, green: 0.88, blue: 0.98, alpha: 1)])?.draw(in: bg, angle: -90)

        let c = CGPoint(x: s / 2, y: s / 2)
        let n = 6
        for i in 0..<n {
            let mid = 90 - CGFloat(i) * 60
            let p = NSBezierPath()
            p.appendArc(withCenter: c, radius: 300, startAngle: mid + 27, endAngle: mid - 27, clockwise: true)
            p.appendArc(withCenter: c, radius: 150, startAngle: mid - 27, endAngle: mid + 27, clockwise: false)
            p.close()
            let color = i == 1 ? Palette.green : (i % 2 == 0 ? Palette.accent : Palette.accentDeep)
            color.setFill()
            p.fill()
        }
        // Ortadaki belge
        let doc = NSBezierPath(roundedRect: CGRect(x: c.x - 55, y: c.y - 72, width: 110, height: 144), xRadius: 14, yRadius: 14)
        Palette.accentDeep.setFill()
        doc.fill()
        NSColor.white.withAlphaComponent(0.9).setFill()
        for k in 0..<3 {
            NSBezierPath(roundedRect: CGRect(x: c.x - 32, y: c.y + 20 - CGFloat(k) * 30, width: k == 2 ? 40 : 64, height: 12),
                         xRadius: 6, yRadius: 6).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
