import AppKit
import Carbon
import FaderCore

@MainActor
final class ShortcutCenter {
    static let shared = ShortcutCenter()

    private var hotKeys: [EventHotKeyRef?] = []
    private var eventTap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var installed = false

    func start() {
        installHandler()
        register(AppModel.shared.settings.shortcuts)
        setMediaKeys(AppModel.shared.settings.mediaKeysEnabled)
    }

    func register(_ bindings: [ShortcutBinding]) {
        for key in hotKeys {
            if let key { UnregisterEventHotKey(key) }
        }
        hotKeys.removeAll()
        for binding in bindings {
            var ref: EventHotKeyRef?
            let hotKeyID = EventHotKeyID(signature: OSType(0x4641_4445), id: binding.action.stableID)
            let status = RegisterEventHotKey(
                UInt32(binding.keyCode),
                carbonModifiers(binding.modifiers),
                hotKeyID,
                GetApplicationEventTarget(),
                0,
                &ref
            )
            if status == noErr {
                hotKeys.append(ref)
                ShortcutRouter.shared.remember(id: hotKeyID.id, action: binding.action)
            }
        }
    }

    func setMediaKeys(_ enabled: Bool) {
        if enabled {
            startMediaTap()
        } else {
            stopMediaTap()
        }
    }

    var mediaKeysAvailable: Bool { eventTap != nil || !AppModel.shared.settings.mediaKeysEnabled }

    private func installHandler() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ -> OSStatus in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let actionID = hotKeyID.id
            DispatchQueue.main.async {
                ShortcutRouter.shared.perform(id: actionID)
            }
            return noErr
        }, 1, &spec, nil, nil)
    }

    private func carbonModifiers(_ raw: UInt) -> UInt32 {
        var result: UInt32 = 0
        let flags = NSEvent.ModifierFlags(rawValue: raw)
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }

    private func startMediaTap() {
        guard eventTap == nil else { return }
        let mask = CGEventMask(1 << 14)
        let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, _ in
                guard type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else {
                    return ShortcutCenter.handleMedia(event)
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: nil
        )
        eventTap = tap
        guard let tap else { return }
        tapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        if let tapSource {
            CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    private func stopMediaTap() {
        if let eventTap { CGEvent.tapEnable(tap: eventTap, enable: false) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        eventTap = nil
        tapSource = nil
    }

    private nonisolated static func handleMedia(_ event: CGEvent) -> Unmanaged<CGEvent>? {
        guard let nsEvent = NSEvent(cgEvent: event) else { return Unmanaged.passUnretained(event) }
        let data = nsEvent.data1
        let keyCode = (data & 0xFFFF0000) >> 16
        let keyState = (data & 0xFF00) >> 8
        guard keyState == 0x0A else { return Unmanaged.passUnretained(event) }
        let code = keyCode
        switch code {
        case 0:
            DispatchQueue.main.async { AppModel.shared.nudgeOutputVolume(by: AppModel.shared.settings.volumeStep.fraction) }
            return nil
        case 1:
            DispatchQueue.main.async { AppModel.shared.nudgeOutputVolume(by: -AppModel.shared.settings.volumeStep.fraction) }
            return nil
        case 7:
            DispatchQueue.main.async { AppModel.shared.toggleMediaMute() }
            return nil
        default:
            return Unmanaged.passUnretained(event)
        }
    }
}

@MainActor
final class ShortcutRouter {
    static let shared = ShortcutRouter()
    private var actions: [UInt32: ShortcutAction] = [:]

    func remember(id: UInt32, action: ShortcutAction) {
        actions[id] = action
    }

    func perform(id: UInt32) {
        guard let action = actions[id] else { return }
        switch action {
        case .togglePopup:
            StatusBarController.shared.toggle()
        case .appVolumeUp:
            AppModel.shared.adjustActiveApp(by: AppModel.shared.settings.volumeStep.fraction)
        case .appVolumeDown:
            AppModel.shared.adjustActiveApp(by: -AppModel.shared.settings.volumeStep.fraction)
        case .appMute:
            AppModel.shared.toggleActiveAppMute()
        }
    }
}
