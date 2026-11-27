import AppKit
import Carbon.HIToolbox

/// Detects the trigger key being pressed while files are dragged from Finder (or any app).
///
/// Needs no Accessibility permission and uses no CPU when idle: there is only a global mouse-down
/// monitor. While the mouse is held, a short-lived timer checks the trigger key and the system
/// drag pasteboard's `changeCount`; the timer stops when the mouse is released.
final class DragWatcher {
    var onTrigger: (([URL], CGPoint) -> Void)?
    var onDragEnded: (() -> Void)?

    private var monitor: Any?
    private var timer: Timer?
    private let dragPasteboard = NSPasteboard(name: .drag)
    private var baseChangeCount = 0
    private var firedThisDrag = false

    func start() {
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
            self?.mouseWentDown()
        }
    }

    private func mouseWentDown() {
        baseChangeCount = dragPasteboard.changeCount
        firedThisDrag = false
        guard timer == nil else { return }
        let t = Timer(timeInterval: 1 / 30, repeats: true) { [weak self] _ in self?.poll() }
        t.tolerance = 0.01
        RunLoop.main.add(t, forMode: .common) // keep running during drags and menus
        timer = t
    }

    private func poll() {
        guard NSEvent.pressedMouseButtons & 1 != 0 else {
            timer?.invalidate()
            timer = nil
            if firedThisDrag { onDragEnded?() }
            return
        }
        // Cheap check first: don't query the pasteboard unless the trigger key is held.
        guard !firedThisDrag,
              NSEvent.modifierFlags.contains(AppSettings.shared.trigger.flag),
              dragPasteboard.changeCount != baseChangeCount else { return }

        let urls = dragPasteboard.readObjects(forClasses: [NSURL.self],
                                              options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return }
        firedThisDrag = true
        onTrigger?(urls, NSEvent.mouseLocation)
    }
}

/// Carbon global hotkey (needs no permission).
final class HotKey {
    private var ref: EventHotKeyRef?
    private static var handlerInstalled = false
    fileprivate static var action: (() -> Void)?

    /// Registers the shortcut; returns false if another app already uses it.
    @discardableResult
    func register(_ shortcut: Shortcut, action: @escaping () -> Void) -> Bool {
        unregister()
        HotKey.action = action
        if !HotKey.handlerInstalled {
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                DispatchQueue.main.async { HotKey.action?() }
                return noErr
            }, 1, &spec, nil, nil)
            HotKey.handlerInstalled = true
        }
        let id = EventHotKeyID(signature: OSType(0x484C_4B41), id: 1) // 'HLKA'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &ref)
        if status != noErr { ref = nil }
        return status == noErr
    }

    func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }
}

enum FinderBridge {
    private static var explained = false

    private static func explainAutomationDenied() {
        guard !explained else { return }
        explained = true
        let alert = NSAlert()
        alert.messageText = "Orbit can't see Finder's current folder"
        alert.informativeText = "Access to Finder was denied, so new files are created on the Desktop. "
            + "To create them in the open Finder window, allow Orbit under System Settings → Privacy & Security → Automation."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Use Desktop")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Folder of the front Finder window (if Finder is frontmost), otherwise the Desktop.
    static func targetFolder() -> URL {
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder" else { return desktop }
        let script = NSAppleScript(source: """
        tell application "Finder" to return POSIX path of (insertion location as alias)
        """)
        var error: NSDictionary?
        guard let path = script?.executeAndReturnError(&error).stringValue else {
            if let error { NSLog("Orbit: couldn't get Finder location: \(error)") }
            // -1743: the user denied Automation access. Explain once instead of silently using the Desktop.
            if (error?[NSAppleScript.errorNumber] as? Int) == -1743 { explainAutomationDenied() }
            return desktop
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}
