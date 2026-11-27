import AppKit
import OrbitCore
import SwiftUI

final class SettingsHostingController: NSHostingController<SettingsRoot> {
    init() { super.init(rootView: SettingsRoot()) }
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }
}

/// Instead of `@State`: the Command Line Tools toolchain ships without the SwiftUI macro plugin.
final class Box<T>: ObservableObject {
    @Published var value: T
    init(_ value: T) { self.value = value }
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "General", donut = "Format ring", create = "New file", tools = "Tools"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .general: "gearshape"
        case .donut: "circle.circle"
        case .create: "doc.badge.plus"
        case .tools: "wrench.and.screwdriver"
        }
    }
}

struct SettingsRoot: View {
    @ObservedObject var settings = AppSettings.shared
    @StateObject private var page = Box(SettingsPage.general)

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: $page.value) { p in
                Label(p.rawValue, systemImage: p.icon).tag(p)
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            switch page.value {
            case .general: GeneralPage(settings: settings)
            case .donut: DonutPage(settings: settings)
            case .create: CreatePage(settings: settings)
            case .tools: ToolsPage()
            }
        }
    }
}

// MARK: - General

struct GeneralPage: View {
    @ObservedObject var settings: AppSettings

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Text("How to use").font(.headline)
                    Step(n: 1, text: "Start dragging one or more files in Finder.")
                    Step(n: 2, text: "While dragging, press **\(settings.trigger.label)** — the format ring opens under the cursor.")
                    Step(n: 3, text: "Drop the file on a format. The result is saved next to the original.")
                    Step(n: 4, text: "For a new file, use **\(settings.hotkey.label)** or the menu bar icon.")
                }
                .padding(.vertical, 4)
            }
            Section("Trigger") {
                Picker("Key to press while dragging", selection: $settings.trigger) {
                    ForEach(TriggerKey.allCases) { Text($0.label).tag($0) }
                }
                if settings.trigger == .option {
                    Text("Hold ⌥ before or during the drag. Finder shows a green + while ⌥ is held; that only matters if you drop into a folder instead of on the ring (it copies rather than moves).")
                        .font(.caption).foregroundStyle(.secondary)
                } else if settings.trigger == .control {
                    Text("On a Mac, Control-click opens the context menu, so start dragging first and then press ⌃. If you'd rather hold the key before you click, choose ⌥ Option.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Behavior") {
                Toggle("Show the result in Finder after converting", isOn: $settings.revealAfterConvert)
                Toggle("Launch at login", isOn: $settings.launchAtLogin)
            }
            Section {
                Text("Nothing is uploaded; every conversion runs on this Mac.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("General")
    }
}

private struct Step: View {
    let n: Int
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(.caption.bold()).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(Circle().fill(Color(nsColor: Palette.accent)))
            Text(text)
        }
    }
}

// MARK: - Format ring (profiles)

struct DonutPage: View {
    @ObservedObject var settings: AppSettings
    @StateObject private var selected = Box<String?>(Profile.defaults.first?.id)

    private var index: Int? { settings.profiles.firstIndex { $0.id == selected.value } }

    var body: some View {
        HStack(spacing: 0) {
            profileList.frame(width: 210)
            Divider()
            if let i = index {
                // Each profile gets its own editor so text-field state never leaks between profiles.
                ProfileEditor(profile: $settings.profiles[i], others: settings.profiles.filter { $0.id != selected.value })
                    .id(settings.profiles[i].id)
            } else {
                Text("Select a profile").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Format ring")
    }

    private var profileList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("1. Choose a profile").font(.caption).foregroundStyle(.secondary).padding([.top, .horizontal], 12)
            List(selection: $selected.value) {
                ForEach(settings.profiles) { p in
                    HStack {
                        Text(p.name)
                        Spacer()
                        if p.isMixed { Image(systemName: "square.stack.3d.up").foregroundStyle(.secondary) }
                        Text("\(p.presetIDs.count)").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .tag(p.id)
                    .contextMenu {
                        if !p.isMixed && !p.isFallback {
                            Button("Delete", role: .destructive) { settings.profiles.removeAll { $0.id == p.id } }
                        }
                    }
                }
                .onMove { settings.profiles.move(fromOffsets: $0, toOffset: $1) }
            }
            HStack {
                Button {
                    let p = Profile(id: UUID().uuidString, name: "New profile", extensions: [], presetIDs: ["zip", Preset.newFileID])
                    let insertAt = settings.profiles.firstIndex(where: { $0.isMixed || $0.isFallback }) ?? settings.profiles.count
                    settings.profiles.insert(p, at: insertAt)
                    selected.value = p.id
                } label: { Label("New profile", systemImage: "plus") }
                Spacer()
                Button("Reset") { settings.resetProfiles(); selected.value = settings.profiles.first?.id }
                    .help("Restore all profiles to defaults")
            }
            .buttonStyle(.borderless)
            .padding(10)
        }
    }
}

struct ProfileEditor: View {
    @Binding var profile: Profile
    let others: [Profile]
    @StateObject private var ext: Box<String>

    init(profile: Binding<Profile>, others: [Profile]) {
        _profile = profile
        self.others = others
        _ext = StateObject(wrappedValue: Box(profile.wrappedValue.extensions.joined(separator: ", ")))
    }

    /// Extensions that also appear in another profile (the one listed first wins).
    private var conflicts: [(String, String)] {
        profile.extensions.compactMap { e in
            others.first { !$0.isMixed && !$0.isFallback && $0.extensions.contains(e) }.map { (e, $0.name) }
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("2. Arrange the ring").font(.caption).foregroundStyle(.secondary)
                    DonutPreview(items: profile.presets.map { DonutItem(title: $0.title, subtitle: $0.subtitle) },
                                 title: profile.name, subtitle: "\(profile.presetIDs.count) / \(Profile.maxSlices)")
                        .frame(width: 300, height: 300)
                        .frame(maxWidth: .infinity)

                    GroupBox {
                        VStack(alignment: .leading, spacing: 10) {
                            TextField("Name", text: $profile.name)
                            if profile.isMixed {
                                Text("Used when files of different types are dragged together.")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else if profile.isFallback {
                                Text("Used for files (and folders) that match no other profile.")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Used for these extensions").font(.caption).foregroundStyle(.secondary)
                                TextField("png, jpg, …", text: $ext.value, axis: .vertical)
                                    .lineLimit(1...4)
                                    .onSubmit(commitExtensions)
                                    .onChange(of: ext.value) { _ in commitExtensions() }
                                ForEach(conflicts, id: \.0) { e, name in
                                    Label(".\(e) is also in \(name) — the profile higher in the list wins",
                                          systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption).foregroundStyle(.orange)
                                }
                            }
                        }
                        .padding(6)
                    }

                    GroupBox("Slices (drag to reorder)") {
                        List {
                            ForEach(profile.presetIDs, id: \.self) { id in
                                HStack {
                                    Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                                    Text(label(id))
                                    Spacer()
                                    if id == Preset.newFileID {
                                        Image(systemName: "lock.fill").foregroundStyle(.tertiary)
                                            .help("Always present in every profile")
                                    } else {
                                        Button { profile.presetIDs.removeAll { $0 == id } } label: {
                                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                                        }.buttonStyle(.borderless)
                                    }
                                }
                            }
                            .onMove { profile.presetIDs.move(fromOffsets: $0, toOffset: $1) }
                        }
                        .frame(height: CGFloat(max(profile.presetIDs.count, 1)) * 28 + 12)
                        .scrollDisabled(true)
                    }
                }
                .padding(16)
            }
            .frame(minWidth: 360)

            Divider()
            AvailablePresets(profile: $profile).frame(width: 250)
        }
    }

    private func label(_ id: String) -> String {
        guard let p = PresetCatalog.preset(id) else { return id }
        return p.subtitle.map { "\(p.title) · \($0)" } ?? p.title
    }

    private func commitExtensions() {
        let exts = ext.value.split(whereSeparator: { ", \n".contains($0) })
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". ")).lowercased() }
            .filter { !$0.isEmpty }
        if exts != profile.extensions { profile.extensions = exts }
    }
}

struct AvailablePresets: View {
    @Binding var profile: Profile

    /// Presets that work on this Mac for at least one of the profile's extensions are highlighted.
    private func works(_ p: Preset) -> Bool {
        if profile.isMixed || profile.isFallback || profile.extensions.isEmpty { return true }
        return profile.extensions.contains { Converter.supports(FileKind.of(ext: $0), p.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text("3. Available presets").font(.caption).foregroundStyle(.secondary)
                Text("Click to add").font(.caption2).foregroundStyle(.tertiary)
                FlowLayout(spacing: 6) {
                    ForEach(PresetCatalog.all) { p in
                        let added = profile.presetIDs.contains(p.id)
                        let ok = works(p)
                        Button {
                            if p.id == Preset.newFileID { return }
                            if added { profile.presetIDs.removeAll { $0 == p.id } }
                            else if profile.presetIDs.count < Profile.maxSlices { profile.presetIDs.append(p.id) }
                        } label: {
                            HStack(spacing: 4) {
                                Text(p.title).fontWeight(.semibold)
                                if let s = p.subtitle { Text(s).foregroundStyle(added ? .white.opacity(0.8) : .secondary) }
                            }
                            .font(.system(size: 11.5))
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(added ? Color(nsColor: Palette.accent) : Color.primary.opacity(0.06)))
                            .foregroundStyle(added ? .white : .primary)
                            .opacity(ok ? 1 : 0.4)
                        }
                        .buttonStyle(.plain)
                        .help(ok ? p.id : "Doesn't work for this profile's extensions on this Mac (a tool may be missing — see Tools)")
                    }
                }
                .frame(width: 218, alignment: .leading)
            }
            .padding(16)
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 240
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
        return CGSize(width: width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let size = s.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}

struct DonutPreview: NSViewRepresentable {
    var items: [DonutItem]
    var title: String
    var subtitle: String

    func makeNSView(context: Context) -> DonutView {
        let v = DonutView(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        v.interactive = false
        v.unregisterDraggedTypes()
        return v
    }

    func updateNSView(_ v: DonutView, context: Context) {
        if v.items != items { v.items = items }
        v.centerTitle = title
        v.centerSubtitle = subtitle
    }
}

// MARK: - New file

struct CreatePage: View {
    @ObservedObject var settings: AppSettings
    @StateObject private var userTemplates = Box(FileTemplate.userTemplates())

    var body: some View {
        Form {
            Section("Shortcut") {
                Toggle("Open the new-file ring with a global shortcut", isOn: $settings.hotkeyEnabled)
                LabeledContent("Shortcut") {
                    HStack(spacing: 8) {
                        ShortcutRecorder(settings: settings)
                            .frame(width: 150, height: 24)
                        Button("Default") { settings.hotkey = .default }
                            .disabled(settings.hotkey == .default)
                    }
                }
                .disabled(!settings.hotkeyEnabled)
                if settings.hotkeyConflict && settings.hotkeyEnabled {
                    Label("\(settings.hotkey.label) is used by another app. Choose a different combination.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                Text("Click the box and press the new combination (with at least ⌘, ⌃ or ⌥, or an F key on its own). Esc cancels.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("If Finder is in front, the file is created in the open window's folder; otherwise on the Desktop. On first use, macOS will ask to let Orbit control Finder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("After creating") {
                Picker("New file", selection: $settings.afterCreate) {
                    ForEach(AfterCreate.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.radioGroup)
            }
            Section("Built-in templates") {
                ForEach(FileTemplate.builtIns) { t in
                    Toggle(isOn: Binding(
                        get: { settings.enabledTemplates.contains(t.id) },
                        set: { on in
                            if on { settings.enabledTemplates.append(t.id) }
                            else { settings.enabledTemplates.removeAll { $0 == t.id } }
                        })) {
                        HStack {
                            Text(t.title)
                            if let s = t.subtitle { Text(s).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
            Section("Your templates") {
                Text("Every file you put in the templates folder (e.g. a letterhead Pages document, a Keynote deck, a project skeleton) gets its own slice in the ring and is created by copying it.")
                    .font(.caption).foregroundStyle(.secondary)
                if userTemplates.value.isEmpty {
                    Text("No templates yet").foregroundStyle(.tertiary)
                } else {
                    ForEach(userTemplates.value) { t in
                        HStack { Text(t.title); Spacer(); Text(t.subtitle ?? "").foregroundStyle(.secondary) }
                    }
                }
                HStack {
                    Button("Open templates folder") {
                        _ = FileTemplate.userTemplates()
                        NSWorkspace.shared.open(FileTemplate.userTemplatesDir)
                    }
                    Button("Refresh") { userTemplates.value = FileTemplate.userTemplates() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("New file")
    }
}

// MARK: - Tools

struct ToolsPage: View {
    var body: some View {
        Form {
            Section {
                Text("Images, PDF, text documents, CSV ↔ XLSX and ZIP need nothing extra. If the tools below are found, more formats are enabled automatically.")
                    .foregroundStyle(.secondary)
            }
            Section("Optional tools") {
                ToolRow(name: "ffmpeg", found: Tools.ffmpeg, purpose: "Video/audio: MP4, WEBM, MKV, animated GIF, MP3, OGG",
                        install: "brew install ffmpeg")
                ToolRow(name: "cwebp", found: Tools.cwebp, purpose: "Writing WEBP (falls back to ffmpeg)",
                        install: "brew install webp")
                ToolRow(name: "LibreOffice", found: Tools.soffice, purpose: "XLSX/PPTX/ODS → PDF, legacy Office formats, better DOCX → PDF",
                        install: "brew install --cask libreoffice")
            }
            Section("Command line") {
                Text("The app also includes a CLI:").foregroundStyle(.secondary)
                Text("ln -s /Applications/Orbit.app/Contents/Resources/orbit /usr/local/bin/orbit\norbit convert foto.heic --to jpg70\norbit new docx ~/Desktop")
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Tools")
    }
}

private struct ToolRow: View {
    let name: String
    let found: String?
    let purpose: String
    let install: String
    var body: some View {
        HStack(alignment: .top) {
            Image(systemName: found != nil ? "checkmark.circle.fill" : "circle.dashed")
                .foregroundStyle(found != nil ? Color(nsColor: Palette.green) : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(name).fontWeight(.semibold)
                Text(purpose).font(.caption).foregroundStyle(.secondary)
                Text(found ?? install).font(.system(.caption, design: .monospaced))
                    .foregroundStyle(found != nil ? .secondary : .primary).textSelection(.enabled)
            }
        }
    }
}

// MARK: - Shortcut recorder

struct ShortcutRecorder: NSViewRepresentable {
    @ObservedObject var settings: AppSettings

    func makeNSView(context: Context) -> ShortcutRecorderView {
        let v = ShortcutRecorderView()
        v.settings = settings
        return v
    }

    func updateNSView(_ v: ShortcutRecorderView, context: Context) { v.refresh() }
}

final class ShortcutRecorderView: NSButton {
    weak var settings: AppSettings?
    private var monitor: Any?
    private var liveModifiers = ""

    private var recording = false {
        didSet {
            settings?.isRecordingShortcut = recording
            refresh()
        }
    }

    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        setButtonType(.pushOnPushOff)
        target = self
        action = #selector(toggle)
        font = .monospacedSystemFont(ofSize: 12, weight: .medium)
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        guard let settings else { return }
        title = recording ? (liveModifiers.isEmpty ? "Press a combination…" : liveModifiers + "…") : settings.hotkey.label
        state = recording ? .on : .off
    }

    @objc private func toggle() { recording ? stop() : start() }

    private func start() {
        liveModifiers = ""
        recording = true
        if let w = window {
            NotificationCenter.default.addObserver(self, selector: #selector(windowResigned),
                                                   name: NSWindow.didResignKeyNotification, object: w)
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] e in
            guard let self else { return e }
            if e.type == .flagsChanged {
                self.liveModifiers = Shortcut(keyCode: 0, modifiers: Shortcut.carbon(e.modifierFlags), key: "").label
                self.refresh()
                return nil
            }
            if e.keyCode == 53 { self.stop(); return nil } // Esc
            if Shortcut.isValid(e) {
                self.settings?.hotkey = Shortcut(keyCode: UInt32(e.keyCode), modifiers: Shortcut.carbon(e.modifierFlags),
                                                 key: Shortcut.keyName(e))
                self.stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    @objc private func windowResigned() { stop() }

    private func stop() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = false
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, recording { stop() }
        super.viewWillMove(toWindow: newWindow)
    }
}
