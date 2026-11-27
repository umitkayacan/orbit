import AppKit
import OrbitCore

/// Transparent panel that never steals focus and shows on every Space.
final class OverlayPanel: NSPanel {
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override var canBecomeMain: Bool { false }

    init(size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }

    /// Centers the panel on the cursor, kept inside the screen.
    func center(at p: CGPoint) {
        let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main
        var f = frame
        f.origin = CGPoint(x: p.x - f.width / 2, y: p.y - f.height / 2)
        if let vis = screen?.visibleFrame {
            f.origin.x = min(max(f.origin.x, vis.minX - 10), vis.maxX - f.width + 10)
            f.origin.y = min(max(f.origin.y, vis.minY - 10), vis.maxY - f.height + 10)
        }
        setFrame(f, display: false)
    }

    func fadeOut(after delay: TimeInterval = 0, then: (() -> Void)? = nil) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            NSAnimationContext.runAnimationGroup({ ctx in
                ctx.duration = 0.22
                self.animator().alphaValue = 0
            }, completionHandler: {
                self.orderOut(nil)
                self.alphaValue = 1
                then?()
            })
        }
    }
}

// MARK: - Ring controller

final class DonutController {
    enum Mode { case convert(profile: Profile, presets: [Preset]), create(folder: URL, templates: [FileTemplate]) }

    private let panel = OverlayPanel(size: CGSize(width: 380, height: 380))
    private let view: DonutView
    private var mode: Mode?
    private var clickMonitor: Any?
    private(set) var isVisible = false
    private(set) var dropped = false

    var isConvertMode: Bool {
        if case .convert = mode { return true }
        return false
    }

    init() {
        view = DonutView(frame: CGRect(origin: .zero, size: panel.frame.size))
        panel.contentView = view
        view.onPick = { [weak self] i, urls in self?.pick(i, urls) }
        view.onCancel = { [weak self] in self?.hide() }
    }

    // Conversion ring for dragged files.
    func showConvert(files: [URL], at point: CGPoint) {
        let profile = ProfileResolver.profile(for: files, in: AppSettings.shared.profiles)
        let presets = Converter.availablePresets(profile, for: files)
        mode = .convert(profile: profile, presets: presets)
        dropped = false
        view.items = presets.map { DonutItem(title: $0.title, subtitle: $0.subtitle) }
        if files.count == 1 {
            let ext = files[0].pathExtension.uppercased()
            view.centerTitle = ext.isEmpty ? "1 item" : "1 \(ext)"
        } else {
            view.centerTitle = "\(files.count) files"
        }
        view.centerSubtitle = presets.isEmpty ? "No matching formats" : "Esc to cancel"
        view.badge = files.count
        present(at: point, key: false)
    }

    // New-file ring opened by the shortcut.
    func showCreate(in folder: URL, at point: CGPoint) {
        let templates = AppSettings.shared.activeTemplates
        mode = .create(folder: folder, templates: templates)
        view.items = [DonutItem(title: "Type a name…", subtitle: "Any extension")]
            + templates.map { DonutItem(title: $0.title, subtitle: $0.subtitle) }
        view.centerTitle = "New file"
        view.centerSubtitle = folder.lastPathComponent
        view.badge = nil
        present(at: point, key: true)

        // Close when clicking outside.
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.hide()
        }
    }

    private func present(at point: CGPoint, key: Bool) {
        panel.alphaValue = 1
        panel.allowsKey = key
        panel.center(at: point)
        if key {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            panel.makeFirstResponder(view)
        } else {
            panel.orderFrontRegardless()
        }
        view.animateIn()
        isVisible = true
    }

    func hide() {
        guard isVisible else { return }
        isVisible = false
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        panel.fadeOut()
    }

    private func pick(_ i: Int, _ urls: [URL]) {
        guard let mode else { return }
        let point = NSEvent.mouseLocation
        switch mode {
        case .convert(_, let presets):
            guard presets.indices.contains(i) else { return }
            dropped = true
            hide()
            if presets[i].id == Preset.newFileID {
                // Create in the dropped file's folder.
                let folder = urls.first?.deletingLastPathComponent()
                    ?? FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
                NamePrompt.ask(in: folder, at: point)
            } else {
                Jobs.convert(urls, preset: presets[i], at: point)
            }
        case .create(let folder, let templates):
            hide()
            if i == 0 {
                NamePrompt.ask(in: folder, at: point)
            } else if templates.indices.contains(i - 1) {
                Jobs.create(templates[i - 1], in: folder)
            }
        }
    }
}

// MARK: - Job runner

enum Jobs {
    static func convert(_ files: [URL], preset: Preset, at point: CGPoint) {
        let job = ConversionJob()
        let hud = ProgressHUD()
        hud.realProgress = !preset.isBatch && Converter.hasRealProgress(files)
        hud.onCancel = { job.cancel() }
        hud.show(at: point, steps: preset.isBatch ? 1 : files.count)
        Task { @MainActor in
            let result = await Converter.run(files, preset: preset, job: job) { p in
                DispatchQueue.main.async { hud.progress = p }
            }
            if result.cancelled {
                hud.finish(success: false, message: "Cancelled", isError: false, cancelled: true)
                return
            }
            if result.failures.isEmpty {
                hud.finish(success: true, message: result.outputs.count > 1 ? "\(result.outputs.count) files ready" : nil)
                if AppSettings.shared.revealAfterConvert, !result.outputs.isEmpty {
                    NSWorkspace.shared.activateFileViewerSelecting(result.outputs)
                }
            } else {
                let first = result.failures[0].message
                let more = result.failures.count > 1 ? " (+\(result.failures.count - 1))" : ""
                hud.finish(success: !result.outputs.isEmpty, message: first + more, isError: true)
                for f in result.failures { NSLog("Orbit: \(f.file.path): \(f.message)") }
            }
        }
    }

    static func afterCreate(_ url: URL) {
        switch AppSettings.shared.afterCreate {
        case .reveal: NSWorkspace.shared.activateFileViewerSelecting([url])
        case .open: NSWorkspace.shared.open(url)
        case .nothing: break
        }
    }

    static func create(_ template: FileTemplate, in folder: URL) {
        do {
            afterCreate(try FileCreator.create(template, in: folder))
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn't create the file"
            alert.informativeText = error.localizedDescription
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}

// MARK: - Progress ring

final class ProgressHUD {
    private let panel = OverlayPanel(size: CGSize(width: 260, height: 150))
    private let view = ProgressRingView(frame: CGRect(x: 0, y: 0, width: 260, height: 150))
    private var timer: Timer?
    private var steps = 1
    private var shown: Double = 0
    private var started = CACurrentMediaTime()
    private static var retained: [ObjectIdentifier: ProgressHUD] = [:]

    var progress: Double = 0

    /// Progress comes from the encoder itself, so don't estimate ahead of it.
    var realProgress = false
    var onCancel: (() -> Void)?
    private var finished = false

    init() {
        panel.contentView = view
        view.onClick = { [weak self] in
            guard let self, !self.finished else { return }
            self.view.message = "Cancelling…"
            self.onCancel?()
        }
    }

    func show(at point: CGPoint, steps: Int) {
        Self.retained[ObjectIdentifier(self)] = self
        self.steps = max(steps, 1)
        started = CACurrentMediaTime()
        panel.center(at: CGPoint(x: point.x, y: point.y - 10))
        panel.orderFrontRegardless()
        timer = Timer.scheduledTimer(withTimeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Real progress only arrives as files finish; in between we smoothly fill the running file's share.
    private func tick() {
        let cap = realProgress ? progress : min(progress + 0.92 / Double(steps), 0.99)
        let target = max(progress, cap)
        // Long jobs: offer a way out.
        if view.message == nil, CACurrentMediaTime() - started > 1.5 { view.message = "Click to cancel" }
        shown += (target - shown) * 0.035
        shown = max(shown, progress)
        view.value = shown
    }

    func finish(success: Bool, message: String?, isError: Bool = false, cancelled: Bool = false) {
        finished = true
        timer?.invalidate()
        view.value = cancelled ? shown : 1
        view.state = isError ? .error : (cancelled ? .cancelled : .done)
        view.message = message
        // Keep the ring visible for a moment even on very fast jobs.
        let minVisible = max(0, 0.35 - (CACurrentMediaTime() - started))
        panel.fadeOut(after: minVisible + (isError ? 4 : 0.9)) { [self] in
            Self.retained[ObjectIdentifier(self)] = nil
        }
    }
}

final class ProgressRingView: NSView {
    enum State { case running, done, error, cancelled }
    var onClick: (() -> Void)?

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    var value: Double = 0 { didSet { needsDisplay = true } }
    var state: State = .running { didSet { needsDisplay = true } }
    var message: String? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r: CGFloat = 34
        let c = CGPoint(x: bounds.midX, y: bounds.maxY - r - 18)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: NSColor.black.withAlphaComponent(0.2).cgColor)
        Palette.base(self).setFill()
        NSBezierPath(ovalIn: CGRect(x: c.x - r - 8, y: c.y - r - 8, width: 2 * r + 16, height: 2 * r + 16)).fill()
        ctx.restoreGState()

        let track = NSBezierPath()
        track.appendArc(withCenter: c, radius: r, startAngle: 0, endAngle: 360)
        track.lineWidth = 5
        Palette.slice(self).setStroke()
        track.stroke()

        let color: NSColor = switch state {
        case .error: Palette.danger
        case .done: Palette.green
        case .cancelled: Palette.secondary(self)
        case .running: Palette.accent
        }
        let arc = NSBezierPath()
        arc.appendArc(withCenter: c, radius: r, startAngle: 90, endAngle: 90 - 360 * CGFloat(min(max(value, 0.001), 1)), clockwise: true)
        arc.lineWidth = 5
        arc.lineCapStyle = .round
        color.setStroke()
        arc.stroke()

        let label: String
        switch state {
        case .running: label = "\(Int((value * 100).rounded()))%"
        case .done: label = "✓"
        case .error: label = "!"
        case .cancelled: label = "×"
        }
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let s = NSAttributedString(string: label, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: state == .running ? 17 : 24, weight: .bold),
            .foregroundColor: state == .running ? Palette.text(self) : color, .paragraphStyle: para,
        ])
        let h = s.size().height
        s.draw(in: CGRect(x: c.x - r, y: c.y - h / 2, width: 2 * r, height: h))

        if let message {
            let pill = NSMutableParagraphStyle(); pill.alignment = .center; pill.lineBreakMode = .byTruncatingTail
            let m = NSAttributedString(string: message, attributes: [
                .font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: Palette.text(self), .paragraphStyle: pill,
            ])
            let w = min(m.size().width + 20, bounds.width - 8)
            let rect = CGRect(x: bounds.midX - w / 2, y: 4, width: w, height: 22)
            Palette.base(self).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 11, yRadius: 11).fill()
            m.draw(in: rect.insetBy(dx: 10, dy: 4))
        }
    }
}
