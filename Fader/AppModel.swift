import AppKit
import CoreAudio
import FaderCore
import Observation
import ServiceManagement
import UserNotifications

@MainActor
@Observable
final class AppModel {
    static let shared = AppModel()

    private(set) var settings: FaderSettings
    private(set) var outputs: [AudioEndpoint] = []
    private(set) var inputs: [AudioEndpoint] = []
    private(set) var apps: [ListedApp] = []
    private(set) var levels: [String: Float] = [:]
    private(set) var activeOutputUID: String?
    private(set) var activeInputUID: String?
    var editingDevices = false
    var statusMessage: String?

    private let audio = AudioSystem()
    private let engine = ProcessTapEngine()
    private let settingsURL = SettingsStore.fileURL()
    private var previousOutputUIDs: Set<String> = []
    private var followAnchor: String?
    private var micFollowLatched = false
    private var micBlockLatched = false
    private var blockedInputID: AudioObjectID?
    private var timer: Timer?
    private var levelTimer: Timer?
    private var updateTimer: Timer?
    private(set) var offeredUpdate: ReleaseInfo?
    private(set) var updateBusy = false
    private(set) var updateStatus = "Noch nicht geprüft."
    private(set) var updateError: String?

    private init() {
        settings = SettingsStore.load(from: settingsURL)
        engine.cableWriter = { uid, samples, frames, channels in
            CableMicMixer.shared.writeApp(uid: uid, samples: samples, frames: frames, channels: channels)
        }
        audio.onDevicesChanged = { [weak self] in
            DispatchQueue.main.async { self?.refreshDevices() }
        }
        refreshDevices()
        applyLoginItem()
        Task { await self.checkForUpdatesIfDue() }
        updateTimer = Timer.scheduledTimer(withTimeInterval: 30 * 60, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { Task { await self?.checkForUpdatesIfDue() } }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshApps() }
        }
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            DispatchQueue.main.async { self?.refreshLevels() }
        }
    }

    func shutdown() {
        timer?.invalidate()
        levelTimer?.invalidate()
        updateTimer?.invalidate()
        micBlockLatched = false
        if let blockedInputID {
            _ = audio.setExclusiveAccess(deviceID: blockedInputID, enabled: false)
            self.blockedInputID = nil
        }
        MicMonitor.shared.update(active: false, gain: 1, effect: .normal)
        CableMicMixer.shared.stopAll()
        engine.stopAll()
    }

    var menuSymbol: String {
        let volume = activeOutputUID.flatMap { settings.outputGain[$0] } ?? 0.5
        let muted = activeOutputUID.flatMap { uid in
            outputs.first { $0.uid == uid }.map { audio.isMuted(deviceID: $0.deviceID, scope: kAudioObjectPropertyScopeOutput) }
        } ?? false
        return settings.iconStyle.symbolName(volume: volume, muted: muted)
    }

    func visibleOutputs() -> [AudioEndpoint] {
        ordered(outputs, priority: settings.outputPriority, hidden: Set(settings.hiddenOutputs))
    }

    func visibleInputs() -> [AudioEndpoint] {
        ordered(inputs, priority: settings.inputPriority, hidden: Set(settings.hiddenInputs))
    }

    func refreshDevices() {
        let nextOutputs = audio.outputs()
        let nextInputs = audio.inputs()
        let gone = previousOutputUIDs.subtracting(Set(nextOutputs.map(\.uid)))
        if settings.disconnectAlerts && !previousOutputUIDs.isEmpty {
            for uid in gone {
                notifyDisconnected(name: outputs.first { $0.uid == uid }?.name ?? "Audiogerät")
            }
        }
        previousOutputUIDs = Set(nextOutputs.map(\.uid))
        outputs = nextOutputs
        inputs = nextInputs
        settings.mergeDeviceOrder(outputUIDs: nextOutputs.map(\.uid), inputUIDs: nextInputs.map(\.uid))
        for device in nextOutputs where settings.outputGain[device.uid] == nil {
            settings.outputGain[device.uid] = audio.volume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput) ?? 1
        }
        for device in nextInputs where settings.inputGain[device.uid] == nil {
            settings.inputGain[device.uid] = audio.volume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeInput) ?? 1
        }
        applyPolicy()
        save()
        refreshApps()
        syncCableMics()
    }

    func refreshApps() {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> RunningAppSnapshot? in
            guard app.activationPolicy == .regular, let bundleID = app.bundleIdentifier else { return nil }
            return RunningAppSnapshot(bundleID: bundleID, name: app.localizedName ?? bundleID)
        }
        for app in running {
            _ = settings.ensureApp(bundleID: app.bundleID, name: app.name)
        }
        let grouped = ProcessHost.grouped(audio.processes())
        let heldMics = Set(settings.apps.compactMap { $0.value.inputMuted ? $0.key : nil })
        let audible = grouped.playing.union(grouped.capturing).union(heldMics)
        var snapshots = running
        let known = Set(running.map(\.bundleID))
        for bundleID in audible where !known.contains(bundleID) {
            guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first,
                  app.activationPolicy != .prohibited else { continue }
            snapshots.append(RunningAppSnapshot(bundleID: bundleID, name: app.localizedName ?? bundleID))
        }
        apps = AppList.visible(
            running: snapshots,
            pinned: settings.pinnedBundleIDs,
            ignored: Set(settings.ignoredBundleIDs),
            pinnedNames: settings.appNames,
            audible: audible,
            capturing: grouped.capturing,
            playing: grouped.playing,
            onlyAudible: !settings.showAllApps
        ).filter { $0.bundleID != Bundle.main.bundleIdentifier }
        syncTaps(grouped.ids)
        refreshLevels()
        updateMicBlock(capturing: grouped.capturing)
        updateMonitor()
    }

    func setInputMuted(_ bundleID: String, _ muted: Bool) {
        updateApp(bundleID) { $0.inputMuted = muted }
        updateMicBlock(capturing: ProcessHost.grouped(audio.processes()).capturing)
    }

    func setInputGain(_ bundleID: String, _ gain: Float) {
        updateApp(bundleID) { $0.inputGain = min(2, max(0, gain)) }
        updateMonitor()
    }

    func setVoice(_ bundleID: String, _ effect: VoiceEffect) {
        if effect != .normal { silenceOtherMonitors(except: bundleID) }
        updateApp(bundleID) { settings in
            settings.voice = effect
            if effect != .normal { settings.monitorEnabled = true }
        }
        updateMonitor()
    }

    func setMonitor(_ bundleID: String, _ enabled: Bool) {
        if enabled { silenceOtherMonitors(except: bundleID) }
        updateApp(bundleID) { $0.monitorEnabled = enabled }
        updateMonitor()
    }

    private func silenceOtherMonitors(except bundleID: String) {
        for id in settings.apps.keys where id != bundleID && settings.apps[id]?.monitorEnabled == true {
            settings.apps[id]?.monitorEnabled = false
        }
    }

    func setAppCable(_ bundleID: String, cable uid: String?, alsoSpeakers: Bool) {
        updateApp(bundleID) { settings in
            guard let uid else {
                settings.route = .single
                return
            }
            var destinations = [uid]
            if alsoSpeakers, let speaker = activeOutputUID, speaker != uid {
                destinations.append(speaker)
            }
            settings.route = .multi(uids: destinations)
        }
    }

    func setCableMic(_ uid: String, _ enabled: Bool) {
        settings.cableMic[uid] = enabled
        save()
        syncCableMics()
    }

    func setShowAllApps(_ enabled: Bool) {
        settings.showAllApps = enabled
        save()
        refreshApps()
    }

    func selectOutput(_ uid: String) {
        settings.lastOutputUID = uid
        if settings.deviceChoiceMode == .priorityOnly {
            settings.outputPriority = OutputPolicy.movingToFront(uid, priority: settings.outputPriority)
        }
        audio.setDefaultOutput(uid: uid)
        applyPolicy()
        save()
    }

    func selectInput(_ uid: String) {
        micFollowLatched = false
        settings.lastInputUID = uid
        settings.lastUserInputUID = uid
        if settings.deviceChoiceMode == .priorityOnly {
            settings.inputPriority = OutputPolicy.movingToFront(uid, priority: settings.inputPriority)
        }
        activeInputUID = uid
        audio.setDefaultInput(uid: uid)
        applyPolicy()
        save()
    }

    func moveOutputs(from offsets: IndexSet, to destination: Int) {
        let visible = visibleOutputs().map(\.uid)
        let moved = OutputPolicy.moving(priority: visible, from: offsets, to: destination)
        settings.outputPriority = mergeVisibleOrder(moved, into: settings.outputPriority)
        applyPolicy()
        save()
    }

    func moveInputs(from offsets: IndexSet, to destination: Int) {
        let visible = visibleInputs().map(\.uid)
        let moved = OutputPolicy.moving(priority: visible, from: offsets, to: destination)
        settings.inputPriority = mergeVisibleOrder(moved, into: settings.inputPriority)
        applyPolicy()
        save()
    }

    func toggleHiddenOutput(_ uid: String) {
        toggle(&settings.hiddenOutputs, uid)
    }

    func toggleHiddenInput(_ uid: String) {
        toggle(&settings.hiddenInputs, uid)
    }

    func setOutputVolume(_ uid: String, _ value: Float) {
        settings.outputGain[uid] = value
        if settings.softwareVolume[uid] != true, let device = outputs.first(where: { $0.uid == uid }) {
            audio.setVolume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput, value: value)
        }
        save()
        syncTaps()
    }

    func inputVolume(_ uid: String) -> Float {
        if let device = inputs.first(where: { $0.uid == uid }),
           let live = audio.volume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeInput) {
            return live
        }
        return settings.inputGain[uid] ?? 1
    }

    func setInputVolume(_ uid: String, _ value: Float) {
        let clamped = min(1, max(0, value))
        if let device = inputs.first(where: { $0.uid == uid }) {
            audio.setVolume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeInput, value: clamped)
            settings.inputGain[uid] = audio.volume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeInput) ?? clamped
        } else {
            settings.inputGain[uid] = clamped
        }
        save()
    }

    func toggleOutputMute(_ uid: String) {
        guard let device = outputs.first(where: { $0.uid == uid }) else { return }
        let muted = audio.isMuted(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput)
        audio.setMuted(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput, muted: !muted)
    }

    func toggleInputMute(_ uid: String) {
        guard let device = inputs.first(where: { $0.uid == uid }) else { return }
        let muted = audio.isMuted(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeInput)
        audio.setMuted(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeInput, muted: !muted)
    }

    func outputMuted(_ uid: String) -> Bool {
        guard let device = outputs.first(where: { $0.uid == uid }) else { return false }
        return audio.isMuted(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput)
    }

    func setDeviceChoiceMode(_ mode: DeviceChoiceMode) {
        settings.deviceChoiceMode = mode
        applyPolicy()
        save()
    }

    func setFollow(_ enabled: Bool, for outputUID: String) {
        settings.micFollow[outputUID] = enabled
        applyPolicy()
        save()
    }

    func setSoftwareVolume(_ enabled: Bool, for uid: String) {
        settings.softwareVolume[uid] = enabled
        save()
        syncTaps()
    }

    func updateApp(_ bundleID: String, _ change: (inout AppAudioSettings) -> Void) {
        var value = settings.appSettings(for: bundleID)
        change(&value)
        settings.apps[bundleID] = value
        save()
        syncTaps()
    }

    func togglePinned(_ bundleID: String) {
        toggle(&settings.pinnedBundleIDs, bundleID)
    }

    func toggleIgnored(_ bundleID: String) {
        if settings.ignoredBundleIDs.contains(bundleID) {
            settings.ignoredBundleIDs.removeAll { $0 == bundleID }
        } else {
            settings.ignoredBundleIDs.append(bundleID)
            settings.pinnedBundleIDs.removeAll { $0 == bundleID }
        }
        save()
        refreshApps()
    }

    func setDeviceEQ(_ uid: String, curve: EQCurve, enabled: Bool) {
        settings.deviceEQ[uid] = curve
        settings.deviceEQEnabled[uid] = enabled
        save()
        syncTaps()
    }

    func assignAutoEQ(_ uid: String, name: String, parsed: ParsedParametricEQ) {
        settings.autoEQ[uid] = AutoEQAssignment(name: name, preampDB: parsed.preampDB, filters: parsed.filters)
        save()
        syncTaps()
    }

    func setAutoEQEnabled(_ uid: String, _ enabled: Bool) {
        settings.autoEQ[uid]?.enabled = enabled
        save()
        syncTaps()
    }

    func clearAutoEQ(_ uid: String) {
        settings.autoEQ[uid] = nil
        save()
        syncTaps()
    }

    func toggleAutoEQFavorite(_ uid: String) {
        settings.autoEQ[uid]?.favorite.toggle()
        save()
    }

    func saveUserPreset(name: String, curve: EQCurve) {
        settings.userPresets.append(UserEQPreset(name: name, curve: curve))
        save()
    }

    func deleteUserPreset(_ id: UUID) {
        settings.userPresets.removeAll { $0.id == id }
        save()
    }

    func addScene(_ scene: Scene) {
        settings.scenes.append(scene)
        save()
    }

    func deleteScene(_ id: UUID) {
        settings.scenes.removeAll { $0.id == id }
        save()
    }

    func activateScene(_ scene: Scene) {
        settings.apply(scene: scene)
        applyPolicy()
        save()
        statusMessage = "Szene „\(scene.name)“ ist aktiv."
    }

    func adjustActiveApp(by delta: Float) {
        guard let bundleID = audibleBundleID() else { return }
        updateApp(bundleID) { settings in
            if delta > 0, settings.muted {
                settings.muted = false
            }
            settings.volume = min(1, max(0, settings.volume + delta))
        }
    }

    func toggleActiveAppMute() {
        guard let bundleID = audibleBundleID() else { return }
        updateApp(bundleID) { $0.muted.toggle() }
    }

    func nudgeOutputVolume(by delta: Float) {
        guard let uid = activeOutputUID, let device = outputs.first(where: { $0.uid == uid }) else { return }
        let current = audio.volume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput) ?? settings.outputGain[uid] ?? 1
        let next = min(1, max(0, current + delta))
        audio.setVolume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput, value: next)
        if settings.softwareVolume[uid] != true {
            settings.outputGain[uid] = next
            save()
        }
        let name = device.name
        VolumeHUD.shared.show(title: name, value: next, style: settings.hudStyle)
    }

    func toggleMediaMute() {
        guard let uid = activeOutputUID else { return }
        toggleOutputMute(uid)
        let muted = outputMuted(uid)
        let name = outputs.first { $0.uid == uid }?.name ?? "Ausgabe"
        VolumeHUD.shared.show(title: muted ? "\(name) stumm" : name, value: muted ? 0 : (settings.outputGain[uid] ?? 1), style: settings.hudStyle)
    }

    func updateSettings(_ change: (inout FaderSettings) -> Void) {
        change(&settings)
        applyLoginItem()
        if let uid = settings.systemSoundsUID {
            audio.setSystemSoundsDevice(uid: uid)
        }
        audio.setAlertVolume(settings.alertVolume)
        applyPolicy()
        save()
    }

    func resetSettings() {
        settings = FaderSettings()
        save()
        refreshDevices()
    }

    private func applyPolicy() {
        let connectedOutputs = Set(outputs.map(\.uid))
        let connectedInputs = Set(inputs.map(\.uid))
        if let outputUID = OutputPolicy.resolve(
            mode: settings.deviceChoiceMode,
            priority: settings.outputPriority,
            connected: connectedOutputs,
            lastSwitched: settings.lastOutputUID
        ) {
            activeOutputUID = outputUID
            if audio.defaultOutputUID() != outputUID {
                audio.setDefaultOutput(uid: outputUID)
            }
        }
        let outputChanged = followAnchor != nil && activeOutputUID != followAnchor
        if outputChanged { micFollowLatched = false }
        let outputName = outputs.first { $0.uid == activeOutputUID }?.name ?? ""
        let paired = InputPolicy.pairedInput(outputName: outputName, inputs: inputs.map { NamedEndpoint(uid: $0.uid, name: $0.name) })
        let decision = InputPolicy.selection(
            followNow: outputChanged,
            followActive: micFollowLatched,
            mode: settings.deviceChoiceMode,
            priority: settings.inputPriority,
            connected: connectedInputs,
            lastSwitched: settings.lastInputUID,
            lastUser: settings.lastUserInputUID,
            pairedInputUID: paired,
            followEnabled: settings.followEnabled(for: activeOutputUID)
        )
        if decision.automatic { micFollowLatched = true }
        followAnchor = activeOutputUID
        activeInputUID = decision.uid
        if let inputUID = decision.uid, audio.defaultInputUID() != inputUID {
            audio.setDefaultInput(uid: inputUID)
        }
        if let trigger = settings.scenes.first(where: { $0.triggerDeviceUID == activeOutputUID }),
           settings.lastOutputUID != trigger.outputUID {
            settings.apply(scene: trigger)
            if let outputUID = settings.lastOutputUID {
                activeOutputUID = outputUID
                if audio.defaultOutputUID() != outputUID {
                    audio.setDefaultOutput(uid: outputUID)
                }
            }
        }
        if let sounds = settings.systemSoundsUID {
            audio.setSystemSoundsDevice(uid: sounds)
        }
        followStandardVolume()
        syncTaps()
    }

    /// Die Lautstärketasten ändern die Systemlautstärke des Standardgeräts. Fader übernimmt denselben Wert.
    private func followStandardVolume() {
        guard let uid = activeOutputUID, let device = outputs.first(where: { $0.uid == uid }) else { return }
        audio.followOutputVolume(deviceID: device.deviceID) { [weak self] in
            self?.adoptStandardVolume()
        }
        adoptStandardVolume()
    }

    private func adoptStandardVolume() {
        guard let uid = activeOutputUID, settings.softwareVolume[uid] != true,
              let device = outputs.first(where: { $0.uid == uid }),
              let live = audio.volume(deviceID: device.deviceID, scope: kAudioObjectPropertyScopeOutput) else { return }
        let stored = settings.outputGain[uid] ?? live
        guard abs(stored - live) >= 0.008 else { return }
        settings.outputGain[uid] = live
        save()
    }

    private func syncTaps() {
        syncTaps(ProcessHost.grouped(audio.processes()).ids)
    }

    private func syncTaps(_ processIDs: [String: [AudioObjectID]]) {
        var requests: [TapRequest] = []
        for app in apps where app.isRunning && !settings.ignoredBundleIDs.contains(app.bundleID) {
            let stored = settings.appSettings(for: app.bundleID)
            let destinations = RouteResolver.outputs(route: stored.route, currentOutput: activeOutputUID)
            let deviceFilters = destinations.reduce(into: [String: [FilterSpec]]()) { result, uid in
                result[uid] = filters(forDevice: uid)
            }
            let deviceProcessing = deviceFilters.values.contains { !$0.isEmpty } || destinations.contains { settings.softwareVolume[$0] == true }
            let processing = TapNeed.required(
                volume: stored.playbackGain,
                muted: stored.muted,
                route: stored.route,
                appEQEnabled: stored.eqEnabled,
                appEQFlat: stored.eq.isFlat,
                deviceProcessing: deviceProcessing
            )
            let ids = processIDs[app.bundleID] ?? []
            guard !ids.isEmpty else { continue }
            if !processing {
                requests.append(TapRequest(
                    bundleID: app.bundleID,
                    processIDs: ids,
                    gain: 1,
                    muted: false,
                    outputUIDs: [],
                    appFilters: [],
                    deviceFilters: [:],
                    preampDB: 0,
                    meterOnly: true
                ))
                continue
            }
            var gain = stored.muted ? 0 : stored.playbackGain
            if let uid = destinations.first, settings.softwareVolume[uid] == true {
                gain *= settings.outputGain[uid] ?? 1
            }
            let preamp = destinations.first.flatMap { uid -> Float? in
                guard settings.autoEQ[uid]?.enabled == true else { return nil }
                return settings.autoEQ[uid]?.preampDB
            } ?? 0
            requests.append(TapRequest(
                bundleID: app.bundleID,
                processIDs: ids,
                gain: gain,
                muted: stored.muted,
                outputUIDs: destinations,
                appFilters: stored.eqEnabled ? stored.eq.peakingSpecs() : [],
                deviceFilters: deviceFilters,
                preampDB: preamp,
                meterOnly: false
            ))
        }
        syncCableMics()
        engine.sync(requests)
    }

    private func syncCableMics() {
        var routed: Set<String> = []
        for app in settings.apps.values {
            if case .multi(let uids) = app.route {
                routed.formUnion(uids.filter { $0.hasPrefix("cable.fader.") })
            }
        }
        let micOn = Set(settings.cableMic.filter { $0.value }.map(\.key))
        let wanted = routed.union(micOn)
        let cables = outputs.filter { wanted.contains($0.uid) }
        let mic = micOn.isEmpty ? nil : (
            inputs.first { $0.uid == settings.lastUserInputUID && !$0.uid.hasPrefix("cable.fader.") }
            ?? inputs.first { $0.uid == "BuiltInMicrophoneDevice" }
        )
        CableMicMixer.shared.sync(cables: cables, inputDeviceID: mic?.deviceID, micUIDs: micOn)
    }

    private func preferredInputDevice() -> AudioEndpoint? {
        let uid = settings.lastUserInputUID ?? activeInputUID ?? audio.defaultInputUID()
        return inputs.first { $0.uid == uid }
    }

    private func updateMicBlock(capturing: Set<String>) {
        let mutedCapturing = capturing.contains { settings.appSettings(for: $0).inputMuted }
        if mutedCapturing { micBlockLatched = true }
        if !settings.apps.values.contains(where: \.inputMuted) {
            micBlockLatched = false
        }
        guard let device = preferredInputDevice() else { return }
        if micBlockLatched {
            if audio.setExclusiveAccess(deviceID: device.deviceID, enabled: true) {
                blockedInputID = device.deviceID
                statusMessage = "\(device.name) ist gesperrt, solange die App stumm geschaltet ist."
            } else if blockedInputID == nil {
                statusMessage = "Das Mikrofon lässt sich gerade nicht für diese App sperren."
            }
        } else if let blocked = blockedInputID {
            _ = audio.setExclusiveAccess(deviceID: blocked, enabled: false)
            blockedInputID = nil
            statusMessage = nil
        }
    }

    private func updateMonitor() {
        guard let active = settings.apps.first(where: { $0.value.monitorEnabled })?.value else {
            MicMonitor.shared.update(active: false, gain: 1, effect: .normal)
            return
        }
        MicMonitor.shared.update(active: true, gain: active.inputGain, effect: active.voice)
    }

    private func refreshLevels() {
        var nextLevels: [String: Float] = [:]
        for app in apps {
            nextLevels[app.bundleID] = engine.level(for: app.bundleID)
        }
        levels = nextLevels
    }

    private func filters(forDevice uid: String) -> [FilterSpec] {
        var specs: [FilterSpec] = []
        if settings.deviceEQEnabled[uid] == true, let curve = settings.deviceEQ[uid], !curve.isFlat {
            specs.append(contentsOf: curve.peakingSpecs())
        }
        if let auto = settings.autoEQ[uid], auto.enabled {
            specs.append(contentsOf: auto.filters)
        }
        if settings.loudnessCompensation {
            let volume = settings.outputGain[uid] ?? 1
            specs.append(contentsOf: LoudnessCompensation.shelves(volume: volume))
        }
        return specs
    }

    private func audibleBundleID() -> String? {
        if let loudest = levels.max(by: { $0.value < $1.value }), loudest.value > 0.01 {
            return loudest.key
        }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let front, apps.contains(where: { $0.bundleID == front }) { return front }
        return apps.first?.bundleID
    }

    private func ordered(_ devices: [AudioEndpoint], priority: [String], hidden: Set<String>) -> [AudioEndpoint] {
        let visible = devices.filter { !hidden.contains($0.uid) }
        return visible.sorted { lhs, rhs in
            let left = priority.firstIndex(of: lhs.uid) ?? Int.max
            let right = priority.firstIndex(of: rhs.uid) ?? Int.max
            return left < right
        }
    }

    private func mergeVisibleOrder(_ visible: [String], into priority: [String]) -> [String] {
        var result: [String] = []
        var seen = Set<String>()
        for uid in visible where !seen.contains(uid) {
            result.append(uid)
            seen.insert(uid)
        }
        for uid in priority where !seen.contains(uid) {
            result.append(uid)
            seen.insert(uid)
        }
        return result
    }

    private func toggle(_ list: inout [String], _ uid: String) {
        if list.contains(uid) {
            list.removeAll { $0 == uid }
        } else {
            list.append(uid)
        }
        save()
    }

    private func applyLoginItem() {
        if settings.launchAtLogin {
            try? SMAppService.mainApp.register()
        } else {
            try? SMAppService.mainApp.unregister()
        }
    }

    private func save() {
        try? SettingsStore.save(settings, to: settingsURL)
    }

    func checkForUpdatesIfDue() async {
        guard isUpdateCheckDue else { return }
        _ = await checkForUpdates(forcePrompt: false)
    }

    func checkForUpdates(forcePrompt: Bool) async -> String {
        let owner = settings.updateOwner.trimmingCharacters(in: .whitespacesAndNewlines)
        let repo = settings.updateRepo.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !owner.isEmpty, !repo.isEmpty else {
            updateStatus = "Besitzer und Repository fehlen noch."
            return updateStatus
        }
        do {
            let result = try await UpdateController.shared.check(owner: owner, repo: repo)
            settings.lastUpdateCheck = Date()
            save()
            switch result {
            case .upToDate(let version):
                offeredUpdate = nil
                updateStatus = "Aktuell (\(version))."
            case .available(let release):
                offeredUpdate = release
                updateStatus = "Version \(release.version) ist da."
                let alreadySeen = settings.dismissedUpdateVersion == release.version
                if forcePrompt || !alreadySeen {
                    UpdatePromptWindow.shared.show()
                    notifyUpdate(release)
                }
            }
        } catch {
            updateStatus = (error as? LocalizedError)?.errorDescription ?? "Prüfung fehlgeschlagen."
        }
        return updateStatus
    }

    func downloadOfferedUpdate() async {
        guard let release = offeredUpdate, !updateBusy else { return }
        updateBusy = true
        updateError = nil
        defer { updateBusy = false }
        do {
            updateStatus = "Version \(release.version) wird geladen…"
            try await UpdateController.shared.install(release)
            updateStatus = "Update installiert. Die App startet neu."
        } catch {
            updateError = (error as? LocalizedError)?.errorDescription ?? "Das Laden ist fehlgeschlagen."
            updateStatus = updateError ?? updateStatus
        }
    }

    func rememberDismissedUpdate() {
        guard let version = offeredUpdate?.version else { return }
        guard settings.dismissedUpdateVersion != version else { return }
        settings.dismissedUpdateVersion = version
        save()
    }

    private var isUpdateCheckDue: Bool {
        guard let lastUpdateCheck = settings.lastUpdateCheck else { return true }
        return Date().timeIntervalSince(lastUpdateCheck) >= 24 * 60 * 60
    }

    private func notifyUpdate(_ release: ReleaseInfo) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = "Version \(release.version) ist da"
        let line = release.notes.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        content.body = line.isEmpty ? "Die Änderungen stehen im Fenster. Laden kannst du sie dort." : line
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "fader-update", content: content, trigger: nil))
    }

    private func notifyDisconnected(name: String) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        let content = UNMutableNotificationContent()
        content.title = "Gerät getrennt"
        content.body = "\(name) ist nicht mehr verbunden."
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
