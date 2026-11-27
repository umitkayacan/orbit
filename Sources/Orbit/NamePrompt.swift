import AppKit
import OrbitCore

/// Small name box next to the cursor: creates a file with the typed name (extension included).
final class NamePrompt: NSObject, NSTextFieldDelegate, NSWindowDelegate {
    private static var current: NamePrompt?

    private let panel: OverlayPanel
    private let field = NSTextField()
    private let errorLabel = NSTextField(labelWithString: "")
    private let folder: URL

    static func ask(in folder: URL, at point: CGPoint) {
        current?.close()
        let p = NamePrompt(folder: folder)
        current = p
        p.show(at: point)
    }

    /// For visual checks (Snapshot).
    static func previewView(folder: URL, text: String, error: String?) -> NSView {
        let p = NamePrompt(folder: folder)
        p.field.stringValue = text
        if let error { p.errorLabel.textColor = Palette.danger; p.errorLabel.stringValue = error }
        return p.panel.contentView!
    }

    private init(folder: URL) {
        self.folder = folder
        panel = OverlayPanel(size: CGSize(width: 340, height: 124))
        super.init()
        panel.allowsKey = true
        panel.delegate = self
        build()
    }

    private func build() {
        let box = NSVisualEffectView(frame: CGRect(origin: .zero, size: panel.frame.size))
        box.material = .popover
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 14
        box.layer?.masksToBounds = true
        box.layer?.borderWidth = 0.5
        box.layer?.borderColor = NSColor.separatorColor.cgColor

        let title = NSTextField(labelWithString: "New file")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let where_ = NSTextField(labelWithString: "→ " + folder.lastPathComponent)
        where_.font = .systemFont(ofSize: 11)
        where_.textColor = .secondaryLabelColor
        where_.lineBreakMode = .byTruncatingMiddle
        where_.toolTip = folder.path

        field.placeholderString = "e.g. notes.txt, index.php, Project/"
        field.font = .systemFont(ofSize: 14)
        field.delegate = self
        field.focusRingType = .none
        field.bezelStyle = .roundedBezel

        errorLabel.font = .systemFont(ofSize: 11)
        errorLabel.textColor = .secondaryLabelColor
        errorLabel.stringValue = "↩ create   ·   Esc cancel   ·   end with / for a folder"

        for (v, frame) in [
            (title, CGRect(x: 16, y: 92, width: 100, height: 18)),
            (where_, CGRect(x: 110, y: 93, width: 214, height: 16)),
            (field, CGRect(x: 14, y: 50, width: 312, height: 28)),
            (errorLabel, CGRect(x: 16, y: 18, width: 310, height: 18)),
        ] as [(NSView, CGRect)] {
            v.frame = frame
            box.addSubview(v)
        }
        where_.alignment = .right
        panel.contentView = box
    }

    private func show(at point: CGPoint) {
        panel.center(at: CGPoint(x: point.x, y: point.y - 40))
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    private func commit() {
        do {
            let url = try FileCreator.create(named: field.stringValue, in: folder)
            close()
            Jobs.afterCreate(url)
        } catch {
            errorLabel.textColor = Palette.danger
            errorLabel.stringValue = error.localizedDescription
            NSSound.beep()
        }
    }

    private func close() {
        panel.delegate = nil
        panel.orderOut(nil)
        if NamePrompt.current === self { NamePrompt.current = nil }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.insertNewline(_:)): commit(); return true
        case #selector(NSResponder.cancelOperation(_:)): close(); return true
        default: return false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        errorLabel.textColor = .secondaryLabelColor
        errorLabel.stringValue = "↩ create   ·   Esc cancel   ·   end with / for a folder"
    }

    // Close when clicking elsewhere.
    func windowDidResignKey(_ notification: Notification) { close() }
}
