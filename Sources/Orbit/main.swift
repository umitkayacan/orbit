import AppKit
import Combine
import OrbitCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, NSWindowDelegate {
    private let donut = DonutController()
    private let watcher = DragWatcher()
    private let hotKey = HotKey()
    private var statusItem: NSStatusItem!
    private var settingsWindow: NSWindow?
    private var bag: Set<AnyCancellable> = []

    func applicationDidFinishLaunching(_ note: Notification) {
        setupStatusItem()
        setupMainMenu()

        watcher.onTrigger = { [weak self] files, point in self?.donut.showConvert(files: files, at: point) }
        watcher.onDragEnded = { [weak self] in
            guard let self, self.donut.isVisible else { return }
            // The drop arrives just after the mouse goes up; wait briefly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                if !self.donut.dropped, self.donut.isConvertMode { self.donut.hide() }
            }
        }
        watcher.start()

        let s = AppSettings.shared
        s.applyLoginItem()
        s.$hotkeyEnabled.combineLatest(s.$hotkey, s.$isRecordingShortcut)
            .sink { [weak self] enabled, shortcut, recording in
                guard let self else { return }
                if enabled && !recording {
                    let ok = self.hotKey.register(shortcut) { self.showCreateDonut() }
                    if s.hotkeyConflict == ok { s.hotkeyConflict = !ok }
                } else {
                    self.hotKey.unregister()
                }
            }
            .store(in: &bag)

        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            openSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return false
    }

    // MARK: New file

    @objc func showCreateDonut() {
        let folder = FinderBridge.targetFolder()
        donut.showCreate(in: folder, at: NSEvent.mouseLocation)
    }

    @objc private func createNamed() {
        NamePrompt.ask(in: FinderBridge.targetFolder(), at: NSEvent.mouseLocation)
    }

    @objc private func createFromMenu(_ sender: NSMenuItem) {
        guard let t = sender.representedObject as? FileTemplateBox else { return }
        Jobs.create(t.template, in: FinderBridge.targetFolder())
    }

    // MARK: Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = Icon.statusImage()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let s = AppSettings.shared

        let hint = NSMenuItem(title: "Drag a file, then press \(s.trigger.short) to convert", action: nil, keyEquivalent: "")
        hint.isEnabled = false
        menu.addItem(hint)
        menu.addItem(.separator())

        let newItem = NSMenuItem(title: "New File", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let donutItem = NSMenuItem(title: "Show Ring" + (s.hotkeyEnabled ? "  (\(s.hotkey.label))" : ""),
                                   action: #selector(showCreateDonut), keyEquivalent: "")
        donutItem.target = self
        sub.addItem(donutItem)
        let named = NSMenuItem(title: "Create with Name…", action: #selector(createNamed), keyEquivalent: "")
        named.target = self
        sub.addItem(named)
        sub.addItem(.separator())
        for t in s.activeTemplates {
            let item = NSMenuItem(title: t.title + (t.subtitle.map { " — \($0)" } ?? ""),
                                  action: #selector(createFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = FileTemplateBox(t)
            sub.addItem(item)
        }
        newItem.submenu = sub
        menu.addItem(newItem)

        menu.addItem(.separator())
        let settings = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)
        menu.addItem(NSMenuItem(title: "Quit Orbit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === settingsWindow else { return }
        DispatchQueue.main.async { NSApp.setActivationPolicy(.accessory) }
    }

    /// Menu-bar apps still need a main menu: without an Edit menu, ⌘C / ⌘V / ⌘A don't work in text fields.
    private func setupMainMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Orbit", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let settings = appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settings.target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Orbit", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Orbit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 980, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Orbit"
            w.titlebarAppearsTransparent = true
            w.isReleasedWhenClosed = false
            w.contentViewController = SettingsHostingController()
            w.setContentSize(CGSize(width: 980, height: 640))
            w.minSize = CGSize(width: 860, height: 560)
            w.center()
            w.delegate = self
            settingsWindow = w
        }
        // While Settings is open, show Orbit in the Dock and ⌘-Tab so the window can't get lost.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

final class FileTemplateBox: NSObject {
    let template: FileTemplate
    init(_ t: FileTemplate) { template = t }
}

// Icon rendering mode for the build script: Orbit --render-icon <out.png>
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--render-icon" {
    Icon.writeAppIcon(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

// For visual checks: Orbit --snapshot <folder>
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--snapshot" {
    _ = NSApplication.shared
    Snapshot.run(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
