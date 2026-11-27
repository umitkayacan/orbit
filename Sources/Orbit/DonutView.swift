import AppKit

struct DonutItem: Equatable {
    var title: String
    var subtitle: String?
}

enum Palette {
    static let accent = NSColor(srgbRed: 0.49, green: 0.42, blue: 0.87, alpha: 1)      // #7D6BDE
    static let accentDeep = NSColor(srgbRed: 0.36, green: 0.29, blue: 0.75, alpha: 1)
    static let green = NSColor(srgbRed: 0.18, green: 0.72, blue: 0.48, alpha: 1)
    static let danger = NSColor(srgbRed: 0.88, green: 0.30, blue: 0.32, alpha: 1)

    static func dark(_ v: NSView) -> Bool {
        v.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
    static func base(_ v: NSView) -> NSColor {
        dark(v) ? NSColor(white: 0.17, alpha: 0.98) : NSColor(white: 1, alpha: 0.98)
    }
    static func slice(_ v: NSView) -> NSColor {
        dark(v) ? NSColor(white: 0.24, alpha: 1) : NSColor(srgbRed: 0.95, green: 0.945, blue: 0.93, alpha: 1)
    }
    static func text(_ v: NSView) -> NSColor { dark(v) ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 0.12, alpha: 1) }
    static func secondary(_ v: NSView) -> NSColor { dark(v) ? NSColor(white: 0.65, alpha: 1) : NSColor(white: 0.45, alpha: 1) }
}

/// The ring (donut) menu. Works as a drop target for dragged files or as a clickable menu.
final class DonutView: NSView {
    var items: [DonutItem] = [] { didSet { hovered = nil; needsDisplay = true } }
    var centerTitle = "" { didSet { needsDisplay = true } }
    var centerSubtitle = "" { didSet { needsDisplay = true } }
    var badge: Int? { didSet { needsDisplay = true } }
    var interactive = true

    /// The picked slice and (in drag-and-drop mode) the dropped files.
    var onPick: ((Int, [URL]) -> Void)?
    var onCancel: (() -> Void)?

    var hovered: Int? { didSet { if hovered != oldValue { needsDisplay = true; if hovered != nil { haptic() } } } }
    private var appear: CGFloat = 1
    private var appearTimer: Timer?

    var outerRadius: CGFloat { min(bounds.width, bounds.height) / 2 - 18 }
    var innerRadius: CGFloat { outerRadius * 0.45 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func animateIn() {
        appear = 0
        appearTimer?.invalidate()
        let start = CACurrentMediaTime()
        appearTimer = Timer.scheduledTimer(withTimeInterval: 1 / 120, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            let p = min(1, (CACurrentMediaTime() - start) / 0.18)
            self.appear = CGFloat(1 - pow(1 - p, 3)) // ease-out
            self.needsDisplay = true
            if p >= 1 { t.invalidate() }
        }
    }

    // MARK: Geometri

    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }
    private var step: CGFloat { 360 / CGFloat(max(items.count, 1)) }

    /// Slice under the point (nil for the center and outside).
    func index(at p: CGPoint) -> Int? {
        guard !items.isEmpty else { return nil }
        let dx = p.x - center.x, dy = p.y - center.y
        let dist = hypot(dx, dy)
        guard dist > innerRadius, dist < outerRadius + 24 else { return nil }
        var a = 90 - atan2(dy, dx) * 180 / .pi // clockwise from the top
        a = a.truncatingRemainder(dividingBy: 360)
        if a < 0 { a += 360 }
        return Int((a + step / 2) / step) % items.count
    }

    private func sector(_ i: Int, outer R: CGFloat, inner r: CGFloat) -> NSBezierPath {
        let mid = 90 - CGFloat(i) * step
        let start = mid + step / 2, end = mid - step / 2
        let path = NSBezierPath()
        path.appendArc(withCenter: center, radius: R, startAngle: start, endAngle: end, clockwise: true)
        path.appendArc(withCenter: center, radius: r, startAngle: end, endAngle: start, clockwise: false)
        path.close()
        return path
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        // Opening animation: grows out from the center.
        let s = 0.82 + 0.18 * appear
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: s, y: s)
        ctx.translateBy(x: -center.x, y: -center.y)
        ctx.setAlpha(appear)

        let R = outerRadius, r = innerRadius
        let base = Palette.base(self)

        // Shadow + base disc
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 22, color: NSColor.black.withAlphaComponent(0.22).cgColor)
        base.setFill()
        NSBezierPath(ovalIn: CGRect(x: center.x - R - 5, y: center.y - R - 5, width: 2 * R + 10, height: 2 * R + 10)).fill()
        ctx.restoreGState()

        if items.isEmpty {
            Palette.slice(self).setFill()
            NSBezierPath(ovalIn: CGRect(x: center.x - R, y: center.y - R, width: 2 * R, height: 2 * R)).fill()
        }

        for i in items.indices {
            let isHover = i == hovered
            let path = sector(i, outer: isHover ? R + 10 : R, inner: r)
            (isHover ? Palette.accent : Palette.slice(self)).setFill()
            path.fill()
            base.setStroke()
            path.lineWidth = 3
            path.stroke()
            drawLabel(i, hover: isHover, radius: isHover ? (R + 10 + r) / 2 : (R + r) / 2)
        }

        // Merkez
        let cr = r - 8
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 6, color: NSColor.black.withAlphaComponent(0.12).cgColor)
        (Palette.dark(self) ? NSColor(white: 0.13, alpha: 1) : NSColor.white).setFill()
        NSBezierPath(ovalIn: CGRect(x: center.x - cr, y: center.y - cr, width: 2 * cr, height: 2 * cr)).fill()
        ctx.restoreGState()
        drawCenterText(maxWidth: cr * 1.7)

        if let badge, badge > 1 { drawBadge(badge) }
        ctx.restoreGState()
    }

    private func drawLabel(_ i: Int, hover: Bool, radius: CGFloat) {
        let item = items[i]
        let angle = (90 - CGFloat(i) * step) * .pi / 180
        let p = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        let titleSize: CGFloat = items.count > 10 ? 12 : 13.5
        let maxW = min(2 * .pi * radius / CGFloat(max(items.count, 1)) - 6, outerRadius - innerRadius)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingTail
        // On narrow slices, shrink to fit instead of truncating.
        var fontSize = titleSize
        var title: NSAttributedString
        repeat {
            title = NSAttributedString(string: item.title, attributes: [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: hover ? NSColor.white : Palette.text(self), .paragraphStyle: para,
            ])
            fontSize -= 0.5
        } while title.size().width > maxW && fontSize >= 9.5
        let sub = item.subtitle.map { text -> NSAttributedString in
            var size: CGFloat = 10
            var str: NSAttributedString
            repeat {
                str = NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: .regular),
                    .foregroundColor: hover ? NSColor.white.withAlphaComponent(0.85) : Palette.secondary(self), .paragraphStyle: para,
                ])
                size -= 0.5
            } while str.size().width > maxW && size >= 7.5
            return str
        }
        let th = title.size().height, sh = sub?.size().height ?? 0
        let total = th + sh
        title.draw(in: CGRect(x: p.x - maxW / 2, y: p.y + total / 2 - th, width: maxW, height: th))
        sub?.draw(in: CGRect(x: p.x - maxW / 2, y: p.y - total / 2, width: maxW, height: sh))
    }

    private func drawCenterText(maxWidth: CGFloat) {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byTruncatingMiddle
        let t = NSAttributedString(string: centerTitle, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: Palette.text(self), .paragraphStyle: para,
        ])
        let s = NSAttributedString(string: centerSubtitle, attributes: [
            .font: NSFont.systemFont(ofSize: 10), .foregroundColor: Palette.secondary(self), .paragraphStyle: para,
        ])
        let th = t.size().height, sh = centerSubtitle.isEmpty ? 0 : s.size().height
        let top = center.y + (th + sh) / 2
        t.draw(in: CGRect(x: center.x - maxWidth / 2, y: top - th, width: maxWidth, height: th))
        if sh > 0 { s.draw(in: CGRect(x: center.x - maxWidth / 2, y: top - th - sh, width: maxWidth, height: sh)) }
    }

    private func drawBadge(_ n: Int) {
        let p = CGPoint(x: center.x + innerRadius * 0.62, y: center.y + innerRadius * 0.62)
        let rect = CGRect(x: p.x - 11, y: p.y - 11, width: 22, height: 22)
        Palette.accent.setFill()
        NSBezierPath(ovalIn: rect).fill()
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let s = NSAttributedString(string: "\(n)", attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.white, .paragraphStyle: para,
        ])
        s.draw(in: CGRect(x: rect.minX, y: rect.midY - s.size().height / 2, width: rect.width, height: s.size().height))
    }

    private func haptic() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    // MARK: Drag and drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard interactive else { return [] }
        hovered = index(at: convert(sender.draggingLocation, from: nil))
        return hovered == nil ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { hovered = nil }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard interactive, let i = index(at: convert(sender.draggingLocation, from: nil)) else { return false }
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        DispatchQueue.main.async { self.onPick?(i, urls) }
        return true
    }

    // MARK: Mouse / keyboard (new file mode)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        guard interactive else { return }
        hovered = index(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) { if interactive { hovered = nil } }

    override func mouseDown(with event: NSEvent) {
        guard interactive else { return }
        if let i = index(at: convert(event.locationInWindow, from: nil)) { onPick?(i, []) } else { onCancel?() }
    }

    override func keyDown(with event: NSEvent) {
        switch Int(event.keyCode) {
        case 53: onCancel?() // Esc
        case 36, 76: if let h = hovered { onPick?(h, []) } // Return
        case 123, 125: moveHover(-1) // ← ↓
        case 124, 126: moveHover(1) // → ↑
        default:
            // Number keys: 1…9 pick directly
            if let c = event.charactersIgnoringModifiers, let n = Int(c), n >= 1, n <= items.count { onPick?(n - 1, []) }
            else { super.keyDown(with: event) }
        }
    }

    private func moveHover(_ d: Int) {
        guard !items.isEmpty else { return }
        hovered = ((hovered ?? (d > 0 ? -1 : 0)) + d + items.count) % items.count
    }
}
