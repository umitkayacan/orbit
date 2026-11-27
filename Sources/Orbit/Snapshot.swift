import AppKit
import OrbitCore

/// Exports UI pieces as PNG (for visual checks during development).
enum Snapshot {
    static func run(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let suffix = appearance == .aqua ? "light" : "dark"
            NSApp.appearance = NSAppearance(named: appearance)

            var images = Profile.defaults[0]
            images.presetIDs.insert("jpg", at: 3)
            let presets = Converter.availablePresets(images, for: [URL(fileURLWithPath: "/x/trip.jpg")])
            let donut = DonutView(frame: CGRect(x: 0, y: 0, width: 380, height: 380))
            donut.appearance = NSAppearance(named: appearance)
            donut.items = presets.map { DonutItem(title: $0.title, subtitle: $0.subtitle) }
            donut.centerTitle = "1 JPG"
            donut.centerSubtitle = "Esc to cancel"
            donut.hovered = 2
            save(donut, dir.appendingPathComponent("donut-\(suffix).png"))

            let create = DonutView(frame: CGRect(x: 0, y: 0, width: 380, height: 380))
            create.appearance = NSAppearance(named: appearance)
            create.items = [DonutItem(title: "Type a name…", subtitle: "Any extension")] + FileTemplate.builtIns.filter { FileTemplate.defaultEnabled.contains($0.id) }
                .map { DonutItem(title: $0.title, subtitle: $0.subtitle) }
            create.centerTitle = "New file"
            create.centerSubtitle = "Desktop"
            create.badge = nil
            create.hovered = 0
            save(create, dir.appendingPathComponent("create-\(suffix).png"))

            let prompt = NamePrompt.previewView(folder: URL(fileURLWithPath: "/Users/x/Projeler/site"), text: "asd.php", error: nil)
            prompt.appearance = NSAppearance(named: appearance)
            save(prompt, dir.appendingPathComponent("prompt-\(suffix).png"))
            let promptErr = NamePrompt.previewView(folder: URL(fileURLWithPath: "/Users/x/Desktop"), text: "asd.php", error: "asd.php already exists")
            promptErr.appearance = NSAppearance(named: appearance)
            save(promptErr, dir.appendingPathComponent("prompterr-\(suffix).png"))

            let ring = ProgressRingView(frame: CGRect(x: 0, y: 0, width: 260, height: 150))
            ring.appearance = NSAppearance(named: appearance)
            ring.value = 0.64
            save(ring, dir.appendingPathComponent("progress-\(suffix).png"))
            ring.message = "Click to cancel"
            save(ring, dir.appendingPathComponent("cancelhint-\(suffix).png"))
            ring.state = .cancelled
            ring.value = 0.4
            ring.message = "Cancelled"
            save(ring, dir.appendingPathComponent("cancelled-\(suffix).png"))
            ring.state = .error
            ring.value = 1
            ring.message = "clip.mov has no audio"
            save(ring, dir.appendingPathComponent("error-\(suffix).png"))

            let host = SettingsHostingController()
            let w = NSWindow(contentViewController: host)
            w.appearance = NSAppearance(named: appearance)
            w.setContentSize(CGSize(width: 980, height: 640))
            w.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.5))
            save(host.view, dir.appendingPathComponent("settings-\(suffix).png"))
        }
    }

    private static func save(_ view: NSView, _ url: URL) {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
