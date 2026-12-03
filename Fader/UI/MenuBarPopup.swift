import FaderCore
import SwiftUI

struct MenuBarPopup: View {
    @Bindable private var model = AppModel.shared
    @State private var scope = DeviceScope.output
    @State private var expandedApp: String?
    @State private var autoEQDevice: AudioEndpoint?
    @State private var draggingUID: String?
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            deviceList
            Divider().opacity(0.4)
            appList
            Divider().opacity(0.4)
            footer
        }
        .frame(width: model.settings.popupDensity.width)
        .background(.ultraThinMaterial)
        .preferredColorScheme(colorScheme)
        .sheet(item: $autoEQDevice) { device in
            AutoEQSheet(device: device)
        }
    }

    private var colorScheme: ColorScheme? {
        switch model.settings.appearance {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                scopeButton(.output, symbol: "speaker.wave.2")
                scopeButton(.input, symbol: "mic")
            }
            .padding(2)
            .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            Text(activeSummary)
                .font(.caption)
                .lineLimit(1)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button {
                model.editingDevices.toggle()
            } label: {
                Image(systemName: model.editingDevices ? "checkmark" : "pencil")
            }
            .buttonStyle(.borderless)
            .help(model.editingDevices ? "Fertig" : "Reihenfolge ändern")
            Button {
                StatusBarController.shared.close()
                SettingsWindowController.shared.show()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Einstellungen")
        }
        .padding(10)
    }

    private func scopeButton(_ choice: DeviceScope, symbol: String) -> some View {
        Button {
            scope = choice
        } label: {
            Image(systemName: symbol)
                .frame(width: 32, height: 22)
                .background(scope == choice ? Color.accentColor : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(scope == choice ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .help(choice == .output ? "Lautsprecher" : "Mikrofone")
    }

    private var activeSummary: String {
        let output = model.outputs.first { $0.uid == model.activeOutputUID }?.name ?? "Keine Ausgabe"
        let input = model.inputs.first { $0.uid == model.activeInputUID }?.name ?? "Kein Mikrofon"
        return "\(output) · \(input)"
    }

    private var deviceList: some View {
        let devices = scope == .output ? model.visibleOutputs() : model.visibleInputs()
        let rows = VStack(spacing: 4) {
            if devices.isEmpty {
                Text("Keine Geräte")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ForEach(Array(devices.enumerated()), id: \.element.id) { index, device in
                    deviceRow(device, index: index, count: devices.count)
                        .offset(y: draggingUID == device.uid ? dragOffset : 0)
                        .zIndex(draggingUID == device.uid ? 1 : 0)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        return Group {
            if model.editingDevices {
                rows
            } else {
                ScrollView { rows }
            }
        }
        .frame(maxHeight: 250)
    }

    private func reorderGesture(uid: String, index: Int, count: Int) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { value in
                draggingUID = uid
                dragOffset = value.translation.height
            }
            .onEnded { value in
                let rowHeight: CGFloat = scope == .output ? 78 : 48
                let shift = Int((value.translation.height / rowHeight).rounded())
                let target = min(max(0, index + shift), count - 1)
                if target != index {
                    let destination = target > index ? target + 1 : target
                    if scope == .output {
                        model.moveOutputs(from: IndexSet(integer: index), to: destination)
                    } else {
                        model.moveInputs(from: IndexSet(integer: index), to: destination)
                    }
                }
                draggingUID = nil
                dragOffset = 0
            }
    }

    private func deviceRow(_ device: AudioEndpoint, index: Int, count: Int) -> some View {
        let active = scope == .output ? device.uid == model.activeOutputUID : device.uid == model.activeInputUID
        let stored = scope == .output ? model.settings.outputGain[device.uid] ?? 1 : model.inputVolume(device.uid)
        let identity = HStack(spacing: 8) {
            Image(systemName: device.symbolName)
                .frame(width: 28, height: 28)
                .background(active ? Color.accentColor : Color.secondary.opacity(0.25), in: Circle())
                .foregroundStyle(active ? Color.white : Color.primary)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).font(.callout).lineLimit(1)
                if let kind = device.kindLabel {
                    Text(kind).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        return HStack(spacing: 8) {
            if model.editingDevices {
                Image(systemName: "line.3.horizontal")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 36)
                    .contentShape(Rectangle())
                    .highPriorityGesture(reorderGesture(uid: device.uid, index: index, count: count))
                    .help("Gedrückt halten und ziehen")
                identity
                    .contentShape(Rectangle())
                    .highPriorityGesture(reorderGesture(uid: device.uid, index: index, count: count))
            } else {
                Button {
                    if scope == .output { model.selectOutput(device.uid) }
                    else { model.selectInput(device.uid) }
                } label: {
                    identity
                }
                .buttonStyle(.plain)
            }
            if model.editingDevices && scope == .output {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Software-Lautstärke", isOn: Binding(
                        get: { model.settings.softwareVolume[device.uid] == true },
                        set: { model.setSoftwareVolume($0, for: device.uid) }
                    ))
                    .font(.caption2)
                    .toggleStyle(.checkbox)
                    Toggle("Mikrofon mitnehmen", isOn: Binding(
                        get: { model.settings.followEnabled(for: device.uid) },
                        set: { model.setFollow($0, for: device.uid) }
                    ))
                    .font(.caption2)
                    .toggleStyle(.checkbox)
                }
            }
            if !model.editingDevices {
                Slider(value: Binding(
                    get: { Double(stored) },
                    set: { value in
                        if scope == .output {
                            model.setOutputVolume(device.uid, Float(value))
                        } else {
                            model.setInputVolume(device.uid, Float(value))
                        }
                    }
                ), in: 0...1)
                .controlSize(.small)
                Text("\(Int((stored * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .frame(width: 38, alignment: .trailing)
            }
            if scope == .input && device.uid.hasPrefix("cable.fader.") && !model.editingDevices {
                Toggle("Echtes Mikrofon", isOn: Binding(
                    get: { model.settings.cableMic[device.uid] == true },
                    set: { model.setCableMic(device.uid, $0) }
                ))
                .font(.caption2)
                .toggleStyle(.checkbox)
                .help("Das MacBook-Mikrofon in dieses Kabel mischen")
            }
            if scope == .output && !model.editingDevices {
                Button {
                    autoEQDevice = device
                } label: {
                    Image(systemName: model.settings.autoEQ[device.uid] == nil ? "wand.and.stars" : "wand.and.stars.inverse")
                }
                .buttonStyle(.borderless)
                .help("Kopfhörerprofil")
            }
            if model.editingDevices {
                Button {
                    if scope == .output { model.toggleHiddenOutput(device.uid) }
                    else { model.toggleHiddenInput(device.uid) }
                } label: {
                    Image(systemName: "eye.slash")
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(active ? Color.accentColor.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
    }

    private var faderCables: [AudioEndpoint] {
        model.visibleOutputs().filter { $0.uid.hasPrefix("cable.fader.") }
    }

    private func cableRouteTitle(_ stored: AppAudioSettings) -> String {
        guard case .multi(let uids) = stored.route,
              let cableUID = uids.first(where: { $0.hasPrefix("cable.fader.") }) else {
            return "Lautsprecher"
        }
        let name = model.outputs.first { $0.uid == cableUID }?.name ?? "Kabel"
        let alsoSpeakers = uids.contains { !$0.hasPrefix("cable.fader.") }
        return alsoSpeakers ? "\(name) + Ton" : "Nur \(name)"
    }

    private var listedApps: [ListedApp] {
        model.apps.filter { app in
            if scope == .input {
                let stored = model.settings.appSettings(for: app.bundleID)
                return app.isCapturing || stored.inputMuted
            }
            return app.isPlayingOutput
        }
    }

    private var appList: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(scope == .input ? "MIKROFON" : "LAUTSPRECHER")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
            if listedApps.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: scope == .input ? "mic.slash" : "speaker.slash")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text(scope == .input ? "Keine App nutzt das Mikrofon" : "Keine App spielt gerade")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(listedApps) { app in
                            appRow(app)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                .frame(maxHeight: 360)
            }
        }
        .padding(.vertical, 8)
    }

    private func appRow(_ app: ListedApp) -> some View {
        let stored = model.settings.appSettings(for: app.bundleID)
        let level = model.levels[app.bundleID] ?? 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if scope == .input {
                    Image(systemName: stored.inputMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.caption)
                        .foregroundStyle(stored.inputMuted ? Color.red : Color.green)
                        .frame(width: 8, height: 22)
                } else {
                    LevelMeter(level: level)
                }
                Image(nsImage: icon(for: app.bundleID))
                    .resizable()
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 0) {
                    Text(app.name).font(.callout).lineLimit(1)
                    if scope == .input {
                        Text(stored.inputMuted ? "Mikrofon gesperrt" : "Mikrofon")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if !app.isRunning {
                        Text("Nicht gestartet").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 4)
                if scope == .input {
                    Button {
                        model.setMonitor(app.bundleID, !stored.monitorEnabled)
                    } label: {
                        Image(systemName: stored.monitorEnabled ? "speaker.wave.2.fill" : "speaker")
                            .foregroundStyle(stored.monitorEnabled ? Color.accentColor : Color.secondary.opacity(0.35))
                    }
                    .buttonStyle(.borderless)
                    .help(stored.monitorEnabled ? "Mithören aus" : "Mikrofon mithören")
                    Button {
                        model.setInputMuted(app.bundleID, !stored.inputMuted)
                    } label: {
                        Image(systemName: stored.inputMuted ? "mic.slash.fill" : "mic")
                            .foregroundStyle(stored.inputMuted ? Color.red : Color.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help(stored.inputMuted ? "Mikrofon wieder freigeben" : "Mikrofon für diese App sperren")
                } else {
                    Button {
                        model.updateApp(app.bundleID) { $0.muted.toggle() }
                    } label: {
                        Image(systemName: stored.muted ? "speaker.slash.fill" : "speaker.wave.2")
                    }
                    .buttonStyle(.borderless)
                    .help(stored.muted ? "Ton wieder an" : "App stumm schalten")
                }
            }
            if scope == .input {
                HStack(spacing: 6) {
                    Slider(value: Binding(
                        get: { Double(stored.inputGain) },
                        set: { model.setInputGain(app.bundleID, Float($0)) }
                    ), in: 0...2)
                    .controlSize(.small)
                    .help("Wie laut das Mikrofon beim Mithören ist")
                    Text("\(Int((stored.inputGain * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(stored.inputGain > 1.01 ? Color.orange : Color.primary)
                        .frame(width: 44, alignment: .trailing)
                    Menu {
                        ForEach(VoiceEffect.allCases, id: \.self) { effect in
                            Button(effect.title) { model.setVoice(app.bundleID, effect) }
                        }
                    } label: {
                        Text(stored.voice.title)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("Stimme beim Mithören")
                }
            }
            if scope == .output {
                HStack(spacing: 6) {
                    Slider(value: Binding(
                        get: { Double(stored.volume) },
                        set: { value in model.updateApp(app.bundleID) { $0.volume = Float(value) } }
                    ), in: 0...1)
                    .controlSize(.small)
                    Text("\(Int((stored.playbackGain * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(stored.boostStage > 0 ? Color.orange : Color.primary)
                        .frame(width: 44, alignment: .trailing)
                    BoostButton(stage: stored.boostStage) {
                        model.updateApp(app.bundleID) { settings in
                            settings.boostStage = (settings.boostStage + 1) % 4
                        }
                    }
                    if !faderCables.isEmpty {
                        Menu {
                            Button("Lautsprecher") { model.setAppCable(app.bundleID, cable: nil, alsoSpeakers: true) }
                            ForEach(faderCables) { cable in
                                Button("Nur \(cable.name)") { model.setAppCable(app.bundleID, cable: cable.uid, alsoSpeakers: false) }
                                Button("\(cable.name) und Lautsprecher") { model.setAppCable(app.bundleID, cable: cable.uid, alsoSpeakers: true) }
                            }
                        } label: {
                            Text(cableRouteTitle(stored))
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .help("Wohin der Ton dieser App geht")
                    }
                    Button {
                        expandedApp = expandedApp == app.bundleID ? nil : app.bundleID
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .buttonStyle(.borderless)
                    .help("Equalizer")
                }
                if expandedApp == app.bundleID {
                    appDetails(app.bundleID, stored)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
        .contextMenu {
            Button(app.pinned ? "Nicht mehr anheften" : "Anheften") { model.togglePinned(app.bundleID) }
            Button("Ignorieren") { model.toggleIgnored(app.bundleID) }
        }
    }

    private func appDetails(_ bundleID: String, _ stored: AppAudioSettings) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Ausgabe", selection: Binding(
                get: { stored.route.isMulti ? "multi" : "single" },
                set: { choice in
                    model.updateApp(bundleID) { settings in
                        settings.route = choice == "multi"
                            ? .multi(uids: model.activeOutputUID.map { [$0] } ?? [])
                            : .single
                    }
                }
            )) {
                Text("Single").tag("single")
                Text("Multi").tag("multi")
            }
            .pickerStyle(.segmented)
            if case .multi(let uids) = stored.route {
                ForEach(model.visibleOutputs()) { device in
                    Toggle(device.name, isOn: Binding(
                        get: { uids.contains(device.uid) },
                        set: { on in
                            model.updateApp(bundleID) { settings in
                                var next = uids
                                if on { next.append(device.uid) } else { next.removeAll { $0 == device.uid } }
                                settings.route = .multi(uids: next)
                            }
                        }
                    ))
                    .font(.caption)
                }
            } else {
                Text("Folgt dem gewählten Lautsprecher.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                Toggle("EQ", isOn: Binding(
                    get: { stored.eqEnabled },
                    set: { on in model.updateApp(bundleID) { $0.eqEnabled = on } }
                ))
                .font(.caption.weight(.medium))
                .toggleStyle(.switch)
                .controlSize(.mini)
                Spacer(minLength: 8)
                presetMenu(bundleID, stored)
            }
            GraphicEQ(enabled: stored.eqEnabled, gains: stored.eq.gains) { index, value in
                model.updateApp(bundleID) { settings in
                    settings.eq.gains[index] = value
                    settings.presetName = nil
                    settings.eqEnabled = true
                }
            }
            HStack {
                Button(stored.route.isMulti ? "" : "") {}
                    .hidden()
                Spacer()
                Button("Ignorieren") { model.toggleIgnored(bundleID) }
                    .font(.caption)
            }
        }
    }

    private func presetMenu(_ bundleID: String, _ stored: AppAudioSettings) -> some View {
        Menu {
            ForEach(BuiltinEQPreset.allCases) { preset in
                Button(preset.title) {
                    model.updateApp(bundleID) {
                        $0.eq = EQCurve.preset(preset)
                        $0.presetName = preset.title
                        $0.eqEnabled = true
                    }
                }
            }
            if !model.settings.userPresets.isEmpty {
                Divider()
                ForEach(model.settings.userPresets) { preset in
                    Button(preset.name) {
                        model.updateApp(bundleID) {
                            $0.eq = preset.curve
                            $0.presetName = preset.name
                            $0.eqEnabled = true
                        }
                    }
                }
            }
            Divider()
            Button("Als Preset sichern") {
                model.saveUserPreset(name: "Eigenes \(model.settings.userPresets.count + 1)", curve: stored.eq)
            }
        } label: {
            HStack(spacing: 4) {
                Text(stored.presetName ?? "Eigene")
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
    }

    private var footer: some View {
        HStack {
            Menu("Szenen") {
                if model.settings.scenes.isEmpty {
                    Text("Noch keine Szene")
                }
                ForEach(model.settings.scenes) { scene in
                    Button(scene.name) { model.activateScene(scene) }
                }
                Divider()
                Button("Aktuelle Geräte als Szene") {
                    model.addScene(Scene(
                        name: "Szene \(model.settings.scenes.count + 1)",
                        outputUID: model.activeOutputUID,
                        inputUID: model.activeInputUID
                    ))
                }
            }
            .menuStyle(.borderlessButton)
            Spacer()
            Button("Beenden") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(10)
    }

    private func icon(for bundleID: String) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
    }
}

private enum DeviceScope { case output, input }

private struct LevelMeter: View {
    var level: Float

    var body: some View {
        HStack(spacing: 2) {
            bar(level)
            bar(max(0, level * 0.82))
        }
        .accessibilityLabel("Pegel")
    }

    private func bar(_ level: Float) -> some View {
        GeometryReader { geo in
            let shown = CGFloat(pow(Double(min(1, max(0, level))), 0.45))
            ZStack(alignment: .bottom) {
                Capsule().fill(Color.primary.opacity(0.14))
                Capsule()
                    .fill(shown > 0.92 ? Color.orange : Color.green)
                    .frame(height: geo.size.height * shown)
            }
        }
        .frame(width: 3, height: 22)
    }
}

private struct BoostButton: View {
    var stage: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: -2) {
                chevron(active: stage >= 3)
                chevron(active: stage >= 2)
                chevron(active: stage >= 1)
            }
            .frame(width: 16, height: 18)
        }
        .buttonStyle(.plain)
        .foregroundStyle(stage > 0 ? Color.orange : Color.secondary)
        .help(help)
    }

    private var help: String {
        switch stage {
        case 1: return "Boost 200 %. Noch einmal für 300 %."
        case 2: return "Boost 300 %. Noch einmal für 400 %."
        case 3: return "Boost 400 %. Noch einmal schaltet ihn aus."
        default: return "Boost aus. Ein Klick hebt auf 200 %, dann 300 %, dann 400 %."
        }
    }

    private func chevron(active: Bool) -> some View {
        Image(systemName: "chevron.compact.up")
            .font(.system(size: 9, weight: .bold))
            .opacity(active ? 1 : 0.28)
    }
}

private struct GraphicEQ: View {
    var enabled: Bool
    var gains: [Float]
    var onChange: (Int, Float) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(Array(EQCurve.frequencies.enumerated()), id: \.offset) { index, frequency in
                VerticalEQBand(
                    gain: gains.indices.contains(index) ? gains[index] : 0,
                    label: frequencyLabel(frequency),
                    enabled: enabled
                ) { value in
                    onChange(index, value)
                }
            }
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
    }

    private func frequencyLabel(_ frequency: Float) -> String {
        frequency >= 1000 ? "\(Int(frequency / 1000))k" : "\(Int(frequency))"
    }
}

private struct VerticalEQBand: View {
    var gain: Float
    var label: String
    var enabled: Bool
    var onChange: (Float) -> Void

    var body: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                let height = max(geo.size.height, 1)
                let knobY = yPosition(gain, height: height)
                ZStack {
                    Capsule()
                        .fill(Color.primary.opacity(0.16))
                        .frame(width: 3)
                    Capsule()
                        .fill(Color.accentColor.opacity(enabled ? 0.95 : 0.35))
                        .frame(width: 3, height: abs(knobY - height / 2))
                        .position(x: geo.size.width / 2, y: (knobY + height / 2) / 2)
                    Rectangle()
                        .fill(Color.primary.opacity(0.45))
                        .frame(width: 9, height: 1)
                        .position(x: geo.size.width / 2, y: height / 2)
                    Circle()
                        .fill(Color.white)
                        .frame(width: 11, height: 11)
                        .shadow(color: .black.opacity(0.28), radius: 0.6, y: 0.4)
                        .position(x: geo.size.width / 2, y: knobY)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0).onChanged { drag in
                        onChange(gainValue(at: drag.location.y, height: height))
                    }
                )
                .onTapGesture(count: 2) { onChange(0) }
                .opacity(enabled ? 1 : 0.55)
            }
            .frame(height: 96)
            Text(label)
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private func yPosition(_ gain: Float, height: CGFloat) -> CGFloat {
        let clamped = min(12, max(-12, gain))
        return CGFloat((12 - clamped) / 24) * height
    }

    private func gainValue(at y: CGFloat, height: CGFloat) -> Float {
        let fraction = min(1, max(0, y / height))
        let raw = 12 - Float(fraction) * 24
        return (raw * 2).rounded() / 2
    }
}

private extension AppRoute {
    var isMulti: Bool {
        if case .multi = self { return true }
        return false
    }
}

private struct ScrollWheelSlider: NSViewRepresentable {
    var onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> WheelView {
        let view = WheelView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ nsView: WheelView, context: Context) {
        nsView.onScroll = onScroll
    }
}

private final class WheelView: NSView {
    var onScroll: ((CGFloat) -> Void)?
    override func scrollWheel(with event: NSEvent) {
        onScroll?(event.deltaY)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

struct AutoEQSheet: View {
    @Environment(\.dismiss) private var dismiss
    var device: AudioEndpoint
    @State private var query = ""
    @State private var hits: [AutoEQHit] = []
    @State private var message = "Name eingeben, zum Beispiel Soundcore."
    @State private var searching = false
    private let client = AutoEQClient()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Kopfhörerprofil")
                .font(.headline)
            Text(device.name)
                .foregroundStyle(.secondary)
            HStack {
                TextField("Modell suchen", text: $query)
                    .textFieldStyle(.roundedBorder)
                Button("Suchen") { Task { await search() } }
                    .disabled(searching)
            }
            if let assignment = AppModel.shared.settings.autoEQ[device.uid] {
                Toggle("Korrektur an", isOn: Binding(
                    get: { assignment.enabled },
                    set: { AppModel.shared.setAutoEQEnabled(device.uid, $0) }
                ))
                HStack {
                    Text(assignment.name).font(.callout)
                    Spacer()
                    Button("Entfernen") {
                        AppModel.shared.clearAutoEQ(device.uid)
                    }
                }
            }
            List(hits) { hit in
                Button(hit.name) {
                    Task { await apply(hit) }
                }
            }
            .frame(minHeight: 180)
            Text(message).font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("ParametricEQ.txt importieren") { importFile() }
                Spacer()
                Button("Schließen") { dismiss() }
            }
        }
        .padding(16)
        .frame(width: 420, height: 460)
    }

    private func search() async {
        searching = true
        defer { searching = false }
        do {
            hits = try await client.search(query: query)
            message = hits.isEmpty ? "Nichts gefunden." : "\(hits.count) Profile."
        } catch {
            message = "Suche gerade nicht erreichbar. Eine Datei lässt sich trotzdem importieren."
        }
    }

    private func apply(_ hit: AutoEQHit) async {
        do {
            let parsed = try await client.profile(for: hit)
            AppModel.shared.assignAutoEQ(device.uid, name: hit.name, parsed: parsed)
            message = "\(hit.name) ist zugewiesen."
        } catch {
            message = "Profil konnte nicht geladen werden."
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let parsed = ParametricEQFile.parse(text)
        AppModel.shared.assignAutoEQ(device.uid, name: url.deletingPathExtension().lastPathComponent, parsed: parsed)
        message = "Datei importiert."
    }
}
