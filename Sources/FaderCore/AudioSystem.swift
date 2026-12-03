import AudioToolbox
import CoreAudio
import Foundation

public struct AudioEndpoint: Equatable, Sendable, Identifiable {
    public var uid: String
    public var name: String
    public var transport: UInt32
    public var isOutput: Bool
    public var isInput: Bool
    public var deviceID: AudioObjectID

    public var id: String { uid }

    public init(uid: String, name: String, transport: UInt32, isOutput: Bool, isInput: Bool, deviceID: AudioObjectID) {
        self.uid = uid
        self.name = name
        self.transport = transport
        self.isOutput = isOutput
        self.isInput = isInput
        self.deviceID = deviceID
    }

    public var symbolName: String {
        let loweredName = name.lowercased()
        let loweredUID = uid.lowercased()
        if loweredName.contains("blackhole") || loweredUID.contains("blackhole") {
            return "cable.connector"
        }
        if loweredUID.contains("ud-aufnahme") || loweredName == "ud aufnahme" {
            return "record.circle"
        }
        if loweredUID.contains("ud-tap") || loweredName.contains("tonspur") {
            return "waveform"
        }
        if loweredName.contains("multiausgang") || loweredUID.contains("stackedoutput") {
            return "speaker.wave.3"
        }
        switch transport {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return isInput && !isOutput ? "mic" : "headphones"
        case kAudioDeviceTransportTypeBuiltIn:
            return isInput && !isOutput ? "mic" : "laptopcomputer"
        case kAudioDeviceTransportTypeUSB, kAudioDeviceTransportTypeThunderbolt:
            return isInput && !isOutput ? "mic" : "hifispeaker"
        case kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeHDMI:
            return "tv"
        case kAudioDeviceTransportTypeVirtual:
            return "cable.connector"
        case kAudioDeviceTransportTypeAggregate:
            return "square.stack.3d.up"
        default:
            return isInput && !isOutput ? "mic" : "speaker.wave.2"
        }
    }

    /// Kurzer Hinweis für virtuelle Geräte, deren Name allein nicht sagt, was sie tun.
    public var kindLabel: String? {
        let loweredName = name.lowercased()
        let loweredUID = uid.lowercased()
        if loweredUID.hasPrefix("cable.fader.") || loweredName.contains("blackhole") || loweredUID.contains("blackhole") {
            return "Virtuelles Kabel"
        }
        if loweredUID.contains("ud-aufnahme") || loweredName == "ud aufnahme" {
            return "Aufnahme"
        }
        if loweredUID.contains("ud-tap") || loweredName.contains("tonspur") {
            return "App-Ton"
        }
        if loweredName.contains("multiausgang") || loweredUID.contains("stackedoutput") {
            return "Mehrere Ausgänge"
        }
        return nil
    }
}

public struct AudioProcessInfo: Equatable, Sendable {
    public var bundleID: String
    public var pid: pid_t
    public var objectID: AudioObjectID
    public var isPlaying: Bool
    public var isCapturing: Bool

    public init(bundleID: String, pid: pid_t, objectID: AudioObjectID, isPlaying: Bool, isCapturing: Bool = false) {
        self.bundleID = bundleID
        self.pid = pid
        self.objectID = objectID
        self.isPlaying = isPlaying
        self.isCapturing = isCapturing
    }
}

public final class AudioSystem: @unchecked Sendable {
    public var onDevicesChanged: (() -> Void)?
    private let watcher = DeviceWatcher()
    private let volumeWatcher = VolumeWatcher()

    public init() {
        watcher.onChange = { [weak self] in
            self?.onDevicesChanged?()
        }
        watcher.start()
    }

    public func endpoints() -> [AudioEndpoint] {
        guard let devices = try? AudioHardwareSystem.shared.devices else { return [] }
        return devices.compactMap { device in
            guard let uid = try? device.uid, let name = try? device.name else { return nil }
            if uid.hasPrefix("fader.") || name.hasPrefix("Fader ") { return nil }
            if (try? device.isHidden) == true { return nil }
            let streams = (try? device.streams) ?? []
            let isOutput = streams.contains { (try? $0.direction) == .output }
            let isInput = streams.contains { (try? $0.direction) == .input }
            guard isOutput || isInput else { return nil }
            let transport = (try? device.transportType) ?? 0
            return AudioEndpoint(uid: uid, name: name, transport: transport, isOutput: isOutput, isInput: isInput, deviceID: device.id)
        }
    }

    public func outputs() -> [AudioEndpoint] { endpoints().filter(\.isOutput) }
    public func inputs() -> [AudioEndpoint] { endpoints().filter(\.isInput) }

    public func defaultOutputUID() -> String? {
        try? AudioHardwareSystem.shared.defaultOutputDevice?.uid
    }

    public func defaultInputUID() -> String? {
        try? AudioHardwareSystem.shared.defaultInputDevice?.uid
    }

    public func setDefaultOutput(uid: String) {
        guard let device = try? AudioHardwareSystem.shared.device(forUID: uid) else { return }
        try? AudioHardwareSystem.shared.setDefaultOutputDevice(device)
    }

    public func setDefaultInput(uid: String) {
        guard let device = try? AudioHardwareSystem.shared.device(forUID: uid) else { return }
        if (try? AudioHardwareSystem.shared.setDefaultInputDevice(device)) != nil {
            return
        }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = device.id
        AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            UInt32(MemoryLayout<AudioObjectID>.size),
            &deviceID
        )
    }

    public func setSystemSoundsDevice(uid: String) {
        guard let device = try? AudioHardwareSystem.shared.device(forUID: uid) else { return }
        try? AudioHardwareSystem.shared.setDefaultSoundEffectsDevice(device)
    }

    public func volume(deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Float? {
        if let virtual = virtualVolume(deviceID: deviceID, scope: scope) {
            return virtual
        }
        if let main = scalar(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: scope) {
            return main
        }
        return scalar(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: scope, element: 1)
    }

    /// Meldet Änderungen an der echten Gerätelautstärke, zum Beispiel durch die Lautstärketasten.
    public func followOutputVolume(deviceID: AudioObjectID, onChange: @escaping () -> Void) {
        volumeWatcher.follow(deviceID: deviceID, onChange: onChange)
    }

    public func setVolume(deviceID: AudioObjectID, scope: AudioObjectPropertyScope, value: Float) {
        let clamped = min(1, max(0, value))
        _ = setVirtualVolume(deviceID: deviceID, scope: scope, value: clamped)
        let wroteMain = setScalar(
            deviceID: deviceID,
            selector: kAudioDevicePropertyVolumeScalar,
            scope: scope,
            element: kAudioObjectPropertyElementMain,
            value: clamped
        )
        if !wroteMain {
            _ = setScalar(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: scope, element: 1, value: clamped)
            _ = setScalar(deviceID: deviceID, selector: kAudioDevicePropertyVolumeScalar, scope: scope, element: 2, value: clamped)
        }
    }

    public func isMuted(deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        guard let value = scalar(deviceID: deviceID, selector: kAudioDevicePropertyMute, scope: scope) else { return false }
        return value >= 0.5
    }

    /// Nimmt das Eingabegerät exklusiv, damit andere Programme kein Signal mehr bekommen.
    public func setExclusiveAccess(deviceID: AudioObjectID, enabled: Bool) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyHogMode,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var current: pid_t = -1
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &current) == noErr else { return false }
        let ours = pid_t(ProcessInfo.processInfo.processIdentifier)
        if enabled {
            if current == ours { return true }
            if current != -1 { return false }
            var value: pid_t = -1
            guard AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value) == noErr else { return false }
            size = UInt32(MemoryLayout<pid_t>.size)
            current = -1
            guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &current) == noErr else { return false }
            return current == ours
        }
        if current != ours { return true }
        var value: pid_t = -1
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value) == noErr
    }

    public func setMuted(deviceID: AudioObjectID, scope: AudioObjectPropertyScope, muted: Bool) {
        _ = setScalar(deviceID: deviceID, selector: kAudioDevicePropertyMute, scope: scope, element: kAudioObjectPropertyElementMain, value: muted ? 1 : 0)
    }

    public func processes() -> [AudioProcessInfo] {
        guard let processes = try? AudioHardwareSystem.shared.processes else { return [] }
        return processes.compactMap { process in
            guard let bundleID = try? process.bundleID, !bundleID.isEmpty else { return nil }
            let playing = (try? process.isRunningOutput) ?? false
            let capturing = flag(process.id, selector: kAudioProcessPropertyIsRunningInput)
            return AudioProcessInfo(
                bundleID: bundleID,
                pid: pid(of: process.id),
                objectID: process.id,
                isPlaying: playing,
                isCapturing: capturing
            )
        }
    }

    private func pid(of objectID: AudioObjectID) -> pid_t {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value) == noErr else { return 0 }
        return value
    }

    private func flag(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value) == noErr else { return false }
        return value != 0
    }

    public func setAlertVolume(_ value: Float) {
        let number = NSNumber(value: min(1, max(0, value)))
        CFPreferencesSetValue(
            "com.apple.sound.beep.volume" as CFString,
            number,
            kCFPreferencesAnyApplication,
            kCFPreferencesCurrentUser,
            kCFPreferencesCurrentHost
        )
        CFPreferencesSynchronize(kCFPreferencesAnyApplication, kCFPreferencesCurrentUser, kCFPreferencesCurrentHost)
    }

    private func virtualAddress(scope: AudioObjectPropertyScope) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func virtualVolume(deviceID: AudioObjectID, scope: AudioObjectPropertyScope) -> Float? {
        var address = virtualAddress(scope: scope)
        var size = UInt32(MemoryLayout<Float32>.size)
        var value: Float32 = 0
        if AudioObjectHasProperty(deviceID, &address),
           AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr {
            return value
        }
        size = UInt32(MemoryLayout<Float32>.size)
        if AudioHardwareServiceGetPropertyData(deviceID, &address, 0, nil, &size, &value) == noErr {
            return value
        }
        return nil
    }

    private func setVirtualVolume(deviceID: AudioObjectID, scope: AudioObjectPropertyScope, value: Float) -> Bool {
        var address = virtualAddress(scope: scope)
        var stored = Float32(value)
        let size = UInt32(MemoryLayout<Float32>.size)
        if AudioObjectHasProperty(deviceID, &address),
           AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &stored) == noErr {
            return true
        }
        return AudioHardwareServiceSetPropertyData(deviceID, &address, 0, nil, size, &stored) == noErr
    }

    private func scalar(deviceID: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope, element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> Float? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        var size = UInt32(MemoryLayout<Float32>.size)
        var value: Float32 = 0
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func setScalar(
        deviceID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope,
        element: AudioObjectPropertyElement,
        value: Float
    ) -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
        guard AudioObjectHasProperty(deviceID, &address) else { return false }
        var stored = Float32(value)
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &stored) == noErr
    }
}

private final class VolumeWatcher: @unchecked Sendable {
    private var deviceID: AudioObjectID = 0
    private var listening = false
    private var block: AudioObjectPropertyListenerBlock?
    private let selectors: [AudioObjectPropertySelector] = [
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyVolumeScalar,
        kAudioDevicePropertyMute
    ]

    func follow(deviceID: AudioObjectID, onChange: @escaping () -> Void) {
        stop()
        self.deviceID = deviceID
        let block: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        self.block = block
        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectAddPropertyListenerBlock(deviceID, &address, .main, block)
        }
        listening = true
    }

    func stop() {
        guard listening, let block else { return }
        for selector in selectors {
            var address = AudioObjectPropertyAddress(
                mSelector: selector,
                mScope: kAudioObjectPropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, .main, block)
        }
        listening = false
        self.block = nil
    }
}

private final class DeviceWatcher: @unchecked Sendable {
    var onChange: (() -> Void)?

    func start() {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main) { [weak self] _, _ in
            self?.onChange?()
        }
    }
}
