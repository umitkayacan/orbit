import AppKit
import Carbon.HIToolbox
import Combine
import OrbitCore
import ServiceManagement

enum TriggerKey: String, Codable, CaseIterable, Identifiable {
    case option, control, command
    var id: String { rawValue }
    var flag: NSEvent.ModifierFlags {
        switch self { case .control: .control; case .option: .option; case .command: .command }
    }
    var label: String {
        switch self { case .control: "⌃ Control"; case .option: "⌥ Option"; case .command: "⌘ Command" }
    }
    var short: String {
        switch self { case .control: "⌃"; case .option: "⌥"; case .command: "⌘" }
    }
}

/// Global shortcut recorded by the user (Carbon key code + modifiers).
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var key: String

    static let `default` = Shortcut(keyCode: UInt32(kVK_ANSI_N), modifiers: UInt32(controlKey | optionKey), key: "N")

    var label: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + key
    }

    static func carbon(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m = 0
        if f.contains(.control) { m |= controlKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.shift) { m |= shiftKey }
        if f.contains(.command) { m |= cmdKey }
        return UInt32(m)
    }

    static let functionKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
    ]

    static func keyName(_ e: NSEvent) -> String {
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        ]
        let code = Int(e.keyCode)
        if let n = functionKeys[code] ?? special[code] { return n }
        return (e.charactersIgnoringModifiers ?? "?").uppercased()
    }

    /// Recordable if it has at least one ⌘/⌃/⌥, or is an F key.
    static func isValid(_ e: NSEvent) -> Bool {
        let f = e.modifierFlags.intersection([.command, .control, .option])
        return !f.isEmpty || functionKeys[Int(e.keyCode)] != nil
    }
}

enum AfterCreate: String, Codable, CaseIterable, Identifiable {
    case reveal, open, nothing
    var id: String { rawValue }
    var label: String {
        switch self {
        case .reveal: "Select in Finder"
        case .open: "Open with default app"
        case .nothing: "Do nothing"
        }
    }
}

/// All user settings; changes are written to UserDefaults immediately.
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    @Published var profiles: [Profile] { didSet { save(profiles, "profiles") } }
    @Published var trigger: TriggerKey { didSet { d.set(trigger.rawValue, forKey: "trigger") } }
    @Published var hotkeyEnabled: Bool { didSet { d.set(hotkeyEnabled, forKey: "hotkeyEnabled") } }
    @Published var hotkey: Shortcut { didSet { save(hotkey, "shortcut") } }
    /// The global shortcut is paused while a new one is being recorded.
    @Published var isRecordingShortcut = false
    /// Warning shown when the shortcut is taken by another app.
    @Published var hotkeyConflict = false
    @Published var enabledTemplates: [String] { didSet { d.set(enabledTemplates, forKey: "templates") } }
    @Published var afterCreate: AfterCreate { didSet { d.set(afterCreate.rawValue, forKey: "afterCreate") } }
    @Published var revealAfterConvert: Bool { didSet { d.set(revealAfterConvert, forKey: "revealAfterConvert") } }
    @Published var launchAtLogin: Bool {
        didSet {
            d.set(launchAtLogin, forKey: "launchAtLogin")
            applyLoginItem()
        }
    }

    /// Syncs the login item with the setting (default: on).
    func applyLoginItem() {
        let service = SMAppService.mainApp
        let isOn = service.status == .enabled || service.status == .requiresApproval
        guard launchAtLogin != isOn else { return }
        do {
            if launchAtLogin { try service.register() } else { try service.unregister() }
        } catch {
            NSLog("Orbit: couldn't update login item: \(error)")
        }
    }

    private init() {
        var loaded = Self.load([Profile].self, "profiles") ?? Profile.defaults
        // Repair: an old settings-screen bug could overwrite a built-in profile's extensions with another
        // profile's. Restore any built-in profile that contains none of its default extensions.
        if !d.bool(forKey: "repairedExtensions") {
            for i in loaded.indices {
                guard let def = Profile.defaults.first(where: { $0.id == loaded[i].id }), !def.extensions.isEmpty
                else { continue }
                if Set(loaded[i].extensions).isDisjoint(with: def.extensions) { loaded[i].extensions = def.extensions }
            }
            d.set(true, forKey: "repairedExtensions")
        }
        // Add the "New file…" slice to older saved profiles, once.
        if !d.bool(forKey: "migratedNewFile2") {
            for i in loaded.indices where !loaded[i].presetIDs.contains(Preset.newFileID) {
                if loaded[i].presetIDs.count >= Profile.maxSlices {
                    // To make room, first drop a slice that doesn't work for this profile's files anyway.
                    let kinds = Set(loaded[i].extensions.map { FileKind.of(ext: $0) })
                    let unused = loaded[i].presetIDs.lastIndex { id in !kinds.contains { Converter.supports($0, id) } }
                    loaded[i].presetIDs.remove(at: unused ?? loaded[i].presetIDs.count - 1)
                }
                loaded[i].presetIDs.append(Preset.newFileID)
            }
            d.set(true, forKey: "migratedNewFile2")
        }
        // Add JPG 100% to the Images profile once (right after JPG 70%).
        if !d.bool(forKey: "addedJpg100"), let i = loaded.firstIndex(where: { $0.id == "images" }),
           !loaded[i].presetIDs.contains("jpg100"), loaded[i].presetIDs.count < Profile.maxSlices {
            let after = loaded[i].presetIDs.firstIndex(of: "jpg70").map { $0 + 1 } ?? 1
            loaded[i].presetIDs.insert("jpg100", at: min(after, loaded[i].presetIDs.count))
            d.set(true, forKey: "addedJpg100")
        }
        // Older versions used Turkish names: rename profiles still carrying the old default name.
        if !d.bool(forKey: "englishNames") {
            let old: [String: String] = [
                "images": "G\u{00F6}rseller", "documents": "Belgeler", "spreadsheets": "Tablolar",
                "presentations": "Sunumlar", "audio": "Ses", "mixed": "Kar\u{0131}\u{015F}\u{0131}k dosyalar",
                "other": "Di\u{011F}er",
            ]
            for i in loaded.indices {
                if old[loaded[i].id] == loaded[i].name,
                   let def = Profile.defaults.first(where: { $0.id == loaded[i].id }) {
                    loaded[i].name = def.name
                } else if loaded[i].name == "Yeni profil" {
                    loaded[i].name = "New profile"
                }
            }
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let oldTemplates = support.appendingPathComponent("Orbit/\u{015E}ablonlar")
            if FileManager.default.fileExists(atPath: oldTemplates.path),
               !FileManager.default.fileExists(atPath: FileTemplate.userTemplatesDir.path) {
                try? FileManager.default.moveItem(at: oldTemplates, to: FileTemplate.userTemplatesDir)
            }
            d.set(true, forKey: "englishNames")
        }
        profiles = loaded
        if let data = try? JSONEncoder().encode(loaded) { d.set(data, forKey: "profiles") }
        trigger = TriggerKey(rawValue: d.string(forKey: "trigger") ?? "") ?? .option
        hotkeyEnabled = d.object(forKey: "hotkeyEnabled") as? Bool ?? true
        hotkey = Self.load(Shortcut.self, "shortcut") ?? .default
        enabledTemplates = d.stringArray(forKey: "templates") ?? FileTemplate.defaultEnabled
        afterCreate = AfterCreate(rawValue: d.string(forKey: "afterCreate") ?? "") ?? .reveal
        revealAfterConvert = d.bool(forKey: "revealAfterConvert")
        launchAtLogin = d.object(forKey: "launchAtLogin") as? Bool ?? true
    }

    /// Templates shown in the new-file ring: enabled built-ins + user templates.
    var activeTemplates: [FileTemplate] {
        let builtIns = enabledTemplates.compactMap { id in FileTemplate.builtIns.first { $0.id == id } }
        return Array((builtIns + FileTemplate.userTemplates()).prefix(Profile.maxSlices + 2))
    }

    func resetProfiles() { profiles = Profile.defaults }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        if let data = try? JSONEncoder().encode(value) { d.set(data, forKey: key) }
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
