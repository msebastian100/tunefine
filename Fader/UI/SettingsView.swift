import FaderCore
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @Bindable private var model = AppModel.shared
    @State private var tab = SettingsTab.general
    @State private var recording: ShortcutAction?
    @State private var liveShortcut = ""
    @State private var cableStatus = ""
    @State private var cableBusy = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("Bereich", selection: $tab) {
                ForEach(SettingsTab.allCases) { item in
                    Label(item.title, systemImage: item.symbol).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(16)
            Group {
                switch tab {
                case .general: general
                case .audio: audio
                case .shortcuts: shortcuts
                case .updates: UpdateSettingsView()
                case .about: about
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(minWidth: 680, minHeight: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .preferredColorScheme(scheme)
    }

    private var scheme: ColorScheme? {
        switch model.settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var general: some View {
        Form {
            Section("Allgemein") {
                Toggle("Beim Anmelden starten", isOn: Binding(
                    get: { model.settings.launchAtLogin },
                    set: { value in model.updateSettings { $0.launchAtLogin = value } }
                ))
                Picker("Erscheinungsbild", selection: Binding(
                    get: { model.settings.appearance },
                    set: { value in model.updateSettings { $0.appearance = value } }
                )) {
                    ForEach(AppearanceChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                Toggle("Hinweis, wenn ein Gerät getrennt wird", isOn: Binding(
                    get: { model.settings.disconnectAlerts },
                    set: { value in model.updateSettings { $0.disconnectAlerts = value } }
                ))
            }
            Section("Menüleiste") {
                Picker("Symbol", selection: Binding(
                    get: { model.settings.iconStyle },
                    set: { value in model.updateSettings { $0.iconStyle = value } }
                )) {
                    ForEach(MenuIconStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbolName(volume: 0.8, muted: false)).tag(style)
                    }
                }
                Picker("Dichte", selection: Binding(
                    get: { model.settings.popupDensity },
                    set: { value in model.updateSettings { $0.popupDensity = value } }
                )) {
                    ForEach(PopupDensity.allCases) { density in
                        Text(density.title).tag(density)
                    }
                }
            }
            Section("Daten") {
                Button("Alles zurücksetzen") { model.resetSettings() }
            }
        }
        .formStyle(.grouped)
    }

    private var audio: some View {
        Form {
            Section("Lautstärke") {
                HStack {
                    Text("Standardlautstärke neuer Apps")
                    Slider(value: Binding(
                        get: { Double(model.settings.defaultAppVolume) },
                        set: { value in model.updateSettings { $0.defaultAppVolume = Float(value) } }
                    ), in: 0...1)
                    Text("\(Int((model.settings.defaultAppVolume * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(width: 44)
                }
                Toggle("Lautheitskorrektur", isOn: Binding(
                    get: { model.settings.loudnessCompensation },
                    set: { value in model.updateSettings { $0.loudnessCompensation = value } }
                ))
            }
            Section("Gerätewahl") {
                Picker("Wechsel", selection: Binding(
                    get: { model.settings.deviceChoiceMode },
                    set: { model.setDeviceChoiceMode($0) }
                )) {
                    Text("Nur Priorität").tag(DeviceChoiceMode.priorityOnly)
                    Text("Zuletzt gewechselt merken").tag(DeviceChoiceMode.rememberLast)
                }
                Text("Die Reihenfolge änderst du im Menü mit dem Stift. Neue Geräte landen unten.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Virtuelle Kabel") {
                Text("Alpha-Funktion. Die Kabel erscheinen als Lautsprecher und als Mikrofon. Mit Installieren werden sie eingeschaltet. Der Ton setzt dabei kurz aus.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Toggle("Kabel einschalten", isOn: Binding(
                    get: { model.settings.cablesEnabled },
                    set: { value in model.updateSettings { $0.cablesEnabled = value } }
                ))
                Stepper(value: Binding(
                    get: { model.settings.cableCount },
                    set: { value in model.updateSettings { $0.cableCount = min(CableInstaller.maximum, max(1, value)) } }
                ), in: 1...CableInstaller.maximum) {
                    Text("Anzahl \(model.settings.cableCount)")
                }
                .disabled(!model.settings.cablesEnabled)
                ForEach(0..<model.settings.cableCount, id: \.self) { index in
                    TextField("Name", text: Binding(
                        get: { model.settings.cableName(at: index) },
                        set: { value in model.updateSettings { $0.setCableName(value, at: index) } }
                    ))
                }
                .disabled(!model.settings.cablesEnabled)
                Text("Die Namen gelten nach dem Installieren. Stream und Zweiton behalten ihre bisherige Verbindung.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button(model.settings.cablesEnabled ? "Installieren" : "Ausschalten") {
                        let enabled = model.settings.cablesEnabled
                        let count = model.settings.cableCount
                        let names = (0..<count).map { model.settings.cableName(at: $0) }
                        cableBusy = true
                        cableStatus = "Warte auf die Freigabe…"
                        Task.detached {
                            let result = CableInstaller.apply(enabled: enabled, count: count, names: names)
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            await MainActor.run {
                                cableStatus = result
                                cableBusy = false
                                model.refreshDevices()
                            }
                        }
                    }
                    .disabled(cableBusy)
                    if CableInstaller.isInstalled {
                        Text("Installiert")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !cableStatus.isEmpty {
                    Text(cableStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Systemtöne") {
                Picker("Gerät", selection: Binding(
                    get: { model.settings.systemSoundsUID ?? "" },
                    set: { value in model.updateSettings { $0.systemSoundsUID = value.isEmpty ? nil : value } }
                )) {
                    Text("Wie die Ausgabe").tag("")
                    ForEach(model.visibleOutputs()) { device in
                        Text(device.name).tag(device.uid)
                    }
                }
                HStack {
                    Text("Hinweislautstärke")
                    Slider(value: Binding(
                        get: { Double(model.settings.alertVolume) },
                        set: { value in model.updateSettings { $0.alertVolume = Float(value) } }
                    ), in: 0...1)
                    Text("\(Int((model.settings.alertVolume * 100).rounded()))%")
                        .frame(width: 44)
                }
            }
            Section("Szenen") {
                ForEach(model.settings.scenes) { scene in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(scene.name)
                            Text(scene.triggerDeviceUID == nil ? "Nur von Hand" : "Beim Verbinden")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Aktivieren") { model.activateScene(scene) }
                        Button("Löschen") { model.deleteScene(scene.id) }
                    }
                }
                Button("Szene aus den aktuellen Geräten") {
                    model.addScene(Scene(
                        name: "Szene \(model.settings.scenes.count + 1)",
                        outputUID: model.activeOutputUID,
                        inputUID: model.activeInputUID,
                        triggerDeviceUID: model.activeOutputUID
                    ))
                }
            }
        }
        .formStyle(.grouped)
    }

    private var shortcuts: some View {
        Form {
            Section("Schrittweite") {
                Picker("Schritt", selection: Binding(
                    get: { model.settings.volumeStep },
                    set: { value in
                        model.updateSettings { $0.volumeStep = value }
                        ShortcutCenter.shared.register(model.settings.shortcuts)
                    }
                )) {
                    ForEach(VolumeStep.allCases) { step in
                        Text(step.title).tag(step)
                    }
                }
            }
            Section("Medientasten") {
                Toggle("Fader übernimmt die Lautstärketasten", isOn: Binding(
                    get: { model.settings.mediaKeysEnabled },
                    set: { value in
                        model.updateSettings { $0.mediaKeysEnabled = value }
                        ShortcutCenter.shared.setMediaKeys(value)
                    }
                ))
                Picker("HUD", selection: Binding(
                    get: { model.settings.hudStyle },
                    set: { value in model.updateSettings { $0.hudStyle = value } }
                )) {
                    ForEach(HUDStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                Text("Die Tasten ändern die Systemlautstärke des Standardgeräts, der Mac wird selbst leiser. Fader übernimmt diesen Wert. Mit dem Schalter zeigt Fader die eigene Anzeige; dafür braucht es die Bedienungshilfen-Erlaubnis. Die Kurzbefehle für einzelne Apps bleiben davon unabhängig.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Kurzbefehle") {
                ForEach(ShortcutAction.allCases) { action in
                    HStack {
                        Text(action.title)
                        Spacer()
                        Button(shortcutLabel(action)) {
                            liveShortcut = ""
                            recording = action
                        }
                        .buttonStyle(.bordered)
                        if model.settings.shortcuts.contains(where: { $0.action == action }) {
                            Button {
                                ShortcutEditing.clear(action)
                                if recording == action { recording = nil }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Kurzbefehl löschen")
                        }
                    }
                }
                Text("Zusatztaste gedrückt halten und dann die Taste tippen, oder die Taste halten und die Zusatztaste dazunehmen. Loslassen speichert. Rücktaste löscht, Escape bricht ab.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .background(ShortcutRecorder(recording: $recording, liveShortcut: $liveShortcut))
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Fader")
                .font(.largeTitle.bold())
            Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1")")
                .foregroundStyle(.secondary)
            Text("Menüleiste für Lautstärke, Geräte und Equalizer. Der öffentliche Name wird vor dem ersten GitHub-Release geprüft, damit er nicht schon vergeben ist.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.top, 8)
    }

    private func shortcutLabel(_ action: ShortcutAction) -> String {
        if recording == action {
            return liveShortcut.isEmpty ? "Taste drücken…" : liveShortcut
        }
        guard let binding = model.settings.shortcuts.first(where: { $0.action == action }) else {
            return "Aufnehmen"
        }
        return ShortcutFormatter.label(keyCode: binding.keyCode, modifiers: binding.modifiers)
    }
}

private enum SettingsTab: String, CaseIterable, Identifiable {
    case general, audio, shortcuts, updates, about

    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return "Allgemein"
        case .audio: return "Audio"
        case .shortcuts: return "Kurzbefehle"
        case .updates: return "Updates"
        case .about: return "Über"
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .audio: return "speaker.wave.2"
        case .shortcuts: return "command"
        case .updates: return "arrow.triangle.2.circlepath"
        case .about: return "info.circle"
        }
    }
}

private enum ShortcutEditing {
    @MainActor
    static func assign(_ action: ShortcutAction, keyCode: UInt16, modifiers: UInt) {
        var shortcuts = AppModel.shared.settings.shortcuts.filter { $0.action != action }
        shortcuts.append(ShortcutBinding(action: action, keyCode: keyCode, modifiers: modifiers))
        AppModel.shared.updateSettings { $0.shortcuts = shortcuts }
        ShortcutCenter.shared.register(shortcuts)
    }

    @MainActor
    static func clear(_ action: ShortcutAction) {
        let shortcuts = AppModel.shared.settings.shortcuts.filter { $0.action != action }
        AppModel.shared.updateSettings { $0.shortcuts = shortcuts }
        ShortcutCenter.shared.register(shortcuts)
    }
}

private struct ShortcutRecorder: NSViewRepresentable {
    @Binding var recording: ShortcutAction?
    @Binding var liveShortcut: String

    func makeNSView(context: Context) -> RecorderView {
        let view = RecorderView()
        view.recording = $recording
        view.liveShortcut = $liveShortcut
        return view
    }

    func updateNSView(_ nsView: RecorderView, context: Context) {
        nsView.recording = $recording
        nsView.liveShortcut = $liveShortcut
    }
}

private final class RecorderView: NSView {
    var recording: Binding<ShortcutAction?>?
    var liveShortcut: Binding<String>?
    private var monitor: Any?
    private var pendingKey: UInt16?
    private var pendingModifiers = NSEvent.ModifierFlags()
    private let modifierKeys: Set<UInt16> = [54, 55, 56, 58, 59, 60, 61, 62, 63]

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp, .flagsChanged]) { [weak self] event in
            guard let self, self.recording?.wrappedValue != nil else { return event }
            switch event.type {
            case .flagsChanged:
                if self.pendingKey != nil {
                    self.pendingModifiers.formUnion(event.modifierFlags.intersection([.command, .shift, .option, .control]))
                }
                self.showLive(keyCode: self.pendingKey, modifiers: self.pendingKey == nil ? event.modifierFlags : self.pendingModifiers)
                return event
            case .keyDown:
                if event.keyCode == 53 {
                    self.finish(save: false, clear: false, action: nil, keyCode: 0, modifiers: 0)
                    return nil
                }
                if event.keyCode == 51 || event.keyCode == 117 {
                    let action = self.recording?.wrappedValue
                    self.finish(save: false, clear: true, action: action, keyCode: 0, modifiers: 0)
                    return nil
                }
                if event.isARepeat || self.modifierKeys.contains(event.keyCode) {
                    self.showLive(keyCode: self.pendingKey, modifiers: event.modifierFlags)
                    return nil
                }
                self.pendingKey = event.keyCode
                self.pendingModifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
                self.showLive(keyCode: event.keyCode, modifiers: self.pendingModifiers)
                return nil
            case .keyUp:
                guard let keyCode = self.pendingKey, event.keyCode == keyCode, let action = self.recording?.wrappedValue else {
                    return nil
                }
                let modifiers = self.pendingModifiers.union(event.modifierFlags).intersection([.command, .shift, .option, .control]).rawValue
                self.finish(save: true, clear: false, action: action, keyCode: keyCode, modifiers: modifiers)
                return nil
            default:
                return event
            }
        }
    }

    private func showLive(keyCode: UInt16?, modifiers: NSEvent.ModifierFlags) {
        let text = ShortcutFormatter.preview(keyCode: keyCode, modifiers: modifiers)
        DispatchQueue.main.async { [weak self] in
            self?.liveShortcut?.wrappedValue = text
        }
    }

    private func finish(save: Bool, clear: Bool, action: ShortcutAction?, keyCode: UInt16, modifiers: UInt) {
        pendingKey = nil
        pendingModifiers = []
        DispatchQueue.main.async { [weak self] in
            if let action {
                if save {
                    ShortcutEditing.assign(action, keyCode: keyCode, modifiers: modifiers)
                } else if clear {
                    ShortcutEditing.clear(action)
                }
            }
            self?.liveShortcut?.wrappedValue = ""
            self?.recording?.wrappedValue = nil
        }
    }
}

enum ShortcutFormatter {
    static func preview(keyCode: UInt16?, modifiers: NSEvent.ModifierFlags) -> String {
        let symbols = modifierText(modifiers)
        guard let keyCode else { return symbols.isEmpty ? "" : symbols + " …" }
        return symbols + keyName(keyCode)
    }

    static func label(keyCode: UInt16, modifiers: UInt) -> String {
        modifierText(NSEvent.ModifierFlags(rawValue: modifiers)) + keyName(keyCode)
    }

    private static func modifierText(_ flags: NSEvent.ModifierFlags) -> String {
        var parts: [String] = []
        if flags.contains(.control) { parts.append("⌃") }
        if flags.contains(.option) { parts.append("⌥") }
        if flags.contains(.shift) { parts.append("⇧") }
        if flags.contains(.command) { parts.append("⌘") }
        return parts.joined()
    }

    private static func keyName(_ code: UInt16) -> String {
        keyMap[code] ?? "Taste \(code)"
    }

    private static let keyMap: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 31: "O", 32: "U",
        34: "I", 35: "P", 37: "L", 38: "J", 40: "K", 45: "N", 46: "M"
    ]
}

struct UpdateSettingsView: View {
    @Bindable private var model = AppModel.shared
    @State private var status = "Noch nicht geprüft."
    @State private var busy = false

    var body: some View {
        Form {
            Section("GitHub") {
                TextField("Besitzer", text: Binding(
                    get: { model.settings.updateOwner },
                    set: { value in model.updateSettings { $0.updateOwner = value } }
                ))
                TextField("Repository", text: Binding(
                    get: { model.settings.updateRepo },
                    set: { value in model.updateSettings { $0.updateRepo = value } }
                ))
                Text("Eintragen, sobald das Repository öffentlich ist. Ohne gültige Signatur wird nichts installiert.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Prüfung") {
                Text(status)
                Button(busy ? "Prüft…" : "Jetzt prüfen") {
                    Task { await check() }
                }
                .disabled(busy)
            }
        }
        .formStyle(.grouped)
    }

    private func check() async {
        busy = true
        defer { busy = false }
        let owner = model.settings.updateOwner.trimmingCharacters(in: .whitespaces)
        let repo = model.settings.updateRepo.trimmingCharacters(in: .whitespaces)
        guard !owner.isEmpty, !repo.isEmpty else {
            status = "Besitzer und Repository fehlen noch."
            return
        }
        do {
            let result = try await UpdateController.shared.check(owner: owner, repo: repo)
            switch result {
            case .upToDate(let version):
                status = "Aktuell (\(version))."
            case .available(let release):
                status = "Version \(release.version) ist da."
                notify(release)
                try await UpdateController.shared.install(release)
                status = "Update installiert. Die App startet neu."
            }
        } catch UpdateError.unsigned {
            status = "Das Release ist nicht signiert. Es wurde nichts installiert."
        } catch {
            status = "Prüfung fehlgeschlagen. \(error.localizedDescription)"
        }
    }

    private func notify(_ release: ReleaseInfo) {
        let content = UNMutableNotificationContent()
        content.title = "Update verfügbar"
        content.body = "Version \(release.version) wird installiert."
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "fader-update", content: content, trigger: nil))
    }
}
