import CoreGraphics
import Foundation

public enum AppearanceChoice: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Hell"
        case .dark: return "Dunkel"
        }
    }
}

public enum PopupDensity: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case compact
    case comfortable
    case spacious

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .compact: return "Kompakt"
        case .comfortable: return "Mittel"
        case .spacious: return "Luftig"
        }
    }

    public var width: CGFloat {
        switch self {
        case .compact: return 320
        case .comfortable: return 360
        case .spacious: return 420
        }
    }
}

public enum MenuIconStyle: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case speaker
    case speakerLevel
    case headphones
    case waveform
    case equalizer

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .speaker: return "Lautsprecher"
        case .speakerLevel: return "Pegel"
        case .headphones: return "Kopfhörer"
        case .waveform: return "Wellenform"
        case .equalizer: return "Equalizer"
        }
    }

    public func symbolName(volume: Float, muted: Bool) -> String {
        if muted { return "speaker.slash" }
        switch self {
        case .speaker:
            return "speaker.wave.2"
        case .speakerLevel:
            if volume <= 0.001 { return "speaker" }
            if volume < 0.33 { return "speaker.wave.1" }
            if volume < 0.66 { return "speaker.wave.2" }
            return "speaker.wave.3"
        case .headphones:
            return "headphones"
        case .waveform:
            return "waveform"
        case .equalizer:
            return "chart.bar"
        }
    }
}

public enum VolumeStep: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case coarse
    case normal
    case fine
    case extraFine

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .coarse: return "Grob (12,5 %)"
        case .normal: return "Normal (6,25 %)"
        case .fine: return "Fein (2 %)"
        case .extraFine: return "Sehr fein (1 %)"
        }
    }

    public var fraction: Float {
        switch self {
        case .coarse: return 0.125
        case .normal: return 0.0625
        case .fine: return 0.02
        case .extraFine: return 0.01
        }
    }
}

public enum HUDStyle: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case bar
    case compact

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .bar: return "Balken"
        case .compact: return "Kompakt"
        }
    }
}

public enum ShortcutAction: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case togglePopup
    case appVolumeUp
    case appVolumeDown
    case appMute

    public var id: String { rawValue }

    public var stableID: UInt32 {
        switch self {
        case .togglePopup: return 1
        case .appVolumeUp: return 2
        case .appVolumeDown: return 3
        case .appMute: return 4
        }
    }

    public var title: String {
        switch self {
        case .togglePopup: return "Menü ein- oder ausblenden"
        case .appVolumeUp: return "App lauter"
        case .appVolumeDown: return "App leiser"
        case .appMute: return "App stumm"
        }
    }
}

public struct ShortcutBinding: Codable, Equatable, Sendable, Identifiable {
    public var action: ShortcutAction
    public var keyCode: UInt16
    public var modifiers: UInt

    public var id: ShortcutAction { action }

    public init(action: ShortcutAction, keyCode: UInt16, modifiers: UInt) {
        self.action = action
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
}

public enum VoiceEffect: String, Codable, CaseIterable, Sendable {
    case normal
    case deep
    case high
    case robot
    case echo
    case radio

    public var title: String {
        switch self {
        case .normal: "Normal"
        case .deep: "Tief"
        case .high: "Hoch"
        case .robot: "Roboter"
        case .echo: "Echo"
        case .radio: "Funk"
        }
    }
}

public struct AppAudioSettings: Codable, Equatable, Sendable {
    public var volume: Float
    public var boostStage: Int
    public var muted: Bool
    public var inputMuted: Bool
    public var monitorEnabled: Bool
    /// 0…2. Wirkt auf das Mithören, zusätzlich zur Lautstärke des Mikrofons.
    public var inputGain: Float
    public var voice: VoiceEffect
    public var route: AppRoute
    public var eqEnabled: Bool
    public var eq: EQCurve
    public var presetName: String?

    /// 0 ist aus. Die drei Stufen heben die Reglerstellung auf 200 %, 300 % und 400 %.
    public var playbackGain: Float {
        let multipliers: [Float] = [1, 2, 3, 4]
        let index = min(multipliers.count - 1, max(0, boostStage))
        return min(4, max(0, volume * multipliers[index]))
    }

    public init(
        volume: Float = 1,
        boostStage: Int = 0,
        muted: Bool = false,
        inputMuted: Bool = false,
        monitorEnabled: Bool = false,
        inputGain: Float = 1,
        voice: VoiceEffect = .normal,
        route: AppRoute = .single,
        eqEnabled: Bool = false,
        eq: EQCurve = EQCurve(),
        presetName: String? = nil
    ) {
        self.volume = min(1, max(0, volume))
        self.boostStage = min(3, max(0, boostStage))
        self.muted = muted
        self.inputMuted = inputMuted
        self.monitorEnabled = monitorEnabled
        self.inputGain = min(2, max(0, inputGain))
        self.voice = voice
        self.route = route
        self.eqEnabled = eqEnabled
        self.eq = eq
        self.presetName = presetName
    }

    public static func splitLegacyVolume(_ value: Float) -> (volume: Float, boostStage: Int) {
        let value = min(4, max(0, value))
        if value <= 1 { return (value, 0) }
        if value <= 2 { return (value / 2, 1) }
        if value <= 3 { return (value / 3, 2) }
        return (value / 4, 3)
    }

    private enum CodingKeys: String, CodingKey {
        case volume, boostStage, muted, inputMuted, monitorEnabled, inputGain, voice, route, eqEnabled, eq, presetName
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let storedVolume = try container.decodeIfPresent(Float.self, forKey: .volume) ?? 1
        if let stage = try container.decodeIfPresent(Int.self, forKey: .boostStage) {
            boostStage = min(3, max(0, stage))
            volume = min(1, max(0, storedVolume))
        } else {
            let split = Self.splitLegacyVolume(storedVolume)
            volume = split.volume
            boostStage = split.boostStage
        }
        muted = try container.decodeIfPresent(Bool.self, forKey: .muted) ?? false
        inputMuted = try container.decodeIfPresent(Bool.self, forKey: .inputMuted) ?? false
        monitorEnabled = try container.decodeIfPresent(Bool.self, forKey: .monitorEnabled) ?? false
        inputGain = min(2, max(0, try container.decodeIfPresent(Float.self, forKey: .inputGain) ?? 1))
        voice = try container.decodeIfPresent(VoiceEffect.self, forKey: .voice) ?? .normal
        route = try container.decodeIfPresent(AppRoute.self, forKey: .route) ?? .single
        eqEnabled = try container.decodeIfPresent(Bool.self, forKey: .eqEnabled) ?? false
        eq = try container.decodeIfPresent(EQCurve.self, forKey: .eq) ?? EQCurve()
        presetName = try container.decodeIfPresent(String.self, forKey: .presetName)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(volume, forKey: .volume)
        try container.encode(boostStage, forKey: .boostStage)
        try container.encode(muted, forKey: .muted)
        try container.encode(inputMuted, forKey: .inputMuted)
        try container.encode(monitorEnabled, forKey: .monitorEnabled)
        try container.encode(inputGain, forKey: .inputGain)
        try container.encode(voice, forKey: .voice)
        try container.encode(route, forKey: .route)
        try container.encode(eqEnabled, forKey: .eqEnabled)
        try container.encode(eq, forKey: .eq)
        try container.encodeIfPresent(presetName, forKey: .presetName)
    }
}

public struct AutoEQAssignment: Codable, Equatable, Sendable {
    public var name: String
    public var enabled: Bool
    public var preampDB: Float
    public var filters: [FilterSpec]
    public var favorite: Bool

    public init(name: String, enabled: Bool = true, preampDB: Float, filters: [FilterSpec], favorite: Bool = false) {
        self.name = name
        self.enabled = enabled
        self.preampDB = preampDB
        self.filters = filters
        self.favorite = favorite
    }
}

public struct Scene: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var outputUID: String?
    public var inputUID: String?
    public var setsPriority: Bool
    public var triggerDeviceUID: String?
    public var appVolumes: [String: Float]?
    public var deviceEQ: [String: EQCurve]?

    public init(
        id: UUID = UUID(),
        name: String,
        outputUID: String? = nil,
        inputUID: String? = nil,
        setsPriority: Bool = false,
        triggerDeviceUID: String? = nil,
        appVolumes: [String: Float]? = nil,
        deviceEQ: [String: EQCurve]? = nil
    ) {
        self.id = id
        self.name = name
        self.outputUID = outputUID
        self.inputUID = inputUID
        self.setsPriority = setsPriority
        self.triggerDeviceUID = triggerDeviceUID
        self.appVolumes = appVolumes
        self.deviceEQ = deviceEQ
    }
}

public struct FaderSettings: Codable, Equatable, Sendable {
    public var version: Int
    public var deviceChoiceMode: DeviceChoiceMode
    public var outputPriority: [String]
    public var inputPriority: [String]
    public var lastOutputUID: String?
    public var lastInputUID: String?
    public var lastUserInputUID: String?
    public var outputGain: [String: Float]
    public var inputGain: [String: Float]
    public var micFollow: [String: Bool]
    public var cableMic: [String: Bool]
    public var cablesEnabled: Bool
    public var cableCount: Int
    public var cableNames: [String]
    public var hiddenOutputs: [String]
    public var hiddenInputs: [String]
    public var softwareVolume: [String: Bool]
    public var apps: [String: AppAudioSettings]
    public var appNames: [String: String]
    public var pinnedBundleIDs: [String]
    public var ignoredBundleIDs: [String]
    public var showAllApps: Bool
    public var defaultAppVolume: Float
    public var scenes: [Scene]
    public var appearance: AppearanceChoice
    public var popupDensity: PopupDensity
    public var iconStyle: MenuIconStyle
    public var launchAtLogin: Bool
    public var disconnectAlerts: Bool
    public var loudnessCompensation: Bool
    public var systemSoundsUID: String?
    public var alertVolume: Float
    public var volumeStep: VolumeStep
    public var mediaKeysEnabled: Bool
    public var hudStyle: HUDStyle
    public var shortcuts: [ShortcutBinding]
    public var deviceEQ: [String: EQCurve]
    public var deviceEQEnabled: [String: Bool]
    public var autoEQ: [String: AutoEQAssignment]
    public var userPresets: [UserEQPreset]
    public var updateOwner: String
    public var updateRepo: String
    public var lastUpdateCheck: Date?
    public var dismissedUpdateVersion: String?

    public init() {
        version = 1
        deviceChoiceMode = .rememberLast
        outputPriority = []
        inputPriority = []
        lastOutputUID = nil
        lastInputUID = nil
        lastUserInputUID = nil
        outputGain = [:]
        inputGain = [:]
        micFollow = [:]
        cableMic = [:]
        cablesEnabled = true
        cableCount = 2
        cableNames = ["Stream", "Zweiton"]
        hiddenOutputs = []
        hiddenInputs = []
        softwareVolume = [:]
        apps = [:]
        appNames = [:]
        pinnedBundleIDs = []
        ignoredBundleIDs = []
        showAllApps = false
        defaultAppVolume = 1
        scenes = []
        appearance = .system
        popupDensity = .compact
        iconStyle = .speakerLevel
        launchAtLogin = false
        disconnectAlerts = true
        loudnessCompensation = false
        systemSoundsUID = nil
        alertVolume = 1
        volumeStep = .normal
        mediaKeysEnabled = false
        hudStyle = .bar
        shortcuts = []
        deviceEQ = [:]
        deviceEQEnabled = [:]
        autoEQ = [:]
        userPresets = []
        updateOwner = Self.defaultUpdateOwner
        updateRepo = Self.defaultUpdateRepo
        lastUpdateCheck = nil
        dismissedUpdateVersion = nil
    }

    public static let defaultUpdateOwner = "msebastian100"
    public static let defaultUpdateRepo = "tunefine"

    public mutating func applyUpdateDefaults() {
        if updateOwner.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateOwner = Self.defaultUpdateOwner
        }
        if updateRepo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updateRepo = Self.defaultUpdateRepo
        }
    }

    public func cableName(at index: Int) -> String {
        if cableNames.indices.contains(index) {
            let trimmed = cableNames[index].trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        if index == 0 { return "Stream" }
        if index == 1 { return "Zweiton" }
        return "Kabel \(index + 1)"
    }

    public mutating func setCableName(_ name: String, at index: Int) {
        guard index >= 0, index < 8 else { return }
        while cableNames.count <= index {
            let next = cableNames.count
            cableNames.append(next == 0 ? "Stream" : next == 1 ? "Zweiton" : "Kabel \(next + 1)")
        }
        cableNames[index] = String(name.prefix(40))
    }

    public func followEnabled(for outputUID: String?) -> Bool {
        guard let outputUID else { return true }
        return micFollow[outputUID] ?? true
    }

    public func appSettings(for bundleID: String) -> AppAudioSettings {
        if let existing = apps[bundleID] { return existing }
        return AppAudioSettings(volume: defaultAppVolume)
    }

    public mutating func ensureApp(bundleID: String, name: String) -> AppAudioSettings {
        appNames[bundleID] = name
        if apps[bundleID] == nil {
            apps[bundleID] = AppAudioSettings(volume: defaultAppVolume)
        }
        return apps[bundleID] ?? AppAudioSettings(volume: defaultAppVolume)
    }

    public mutating func mergeDeviceOrder(outputUIDs: [String], inputUIDs: [String]) {
        outputPriority = OutputPolicy.appendingNewDevices(priority: outputPriority, seen: outputUIDs)
        inputPriority = OutputPolicy.appendingNewDevices(priority: inputPriority, seen: inputUIDs)
    }

    public mutating func apply(scene: Scene) {
        if let outputUID = scene.outputUID {
            lastOutputUID = outputUID
            if scene.setsPriority {
                outputPriority = OutputPolicy.movingToFront(outputUID, priority: outputPriority)
            }
        }
        if let inputUID = scene.inputUID {
            lastInputUID = inputUID
            lastUserInputUID = inputUID
            if scene.setsPriority {
                inputPriority = OutputPolicy.movingToFront(inputUID, priority: inputPriority)
            }
        }
        if let appVolumes = scene.appVolumes {
            for (bundleID, volume) in appVolumes {
                var settings = apps[bundleID] ?? AppAudioSettings(volume: defaultAppVolume)
                settings.volume = volume
                apps[bundleID] = settings
            }
        }
        if let deviceEQ = scene.deviceEQ {
            for (uid, curve) in deviceEQ {
                self.deviceEQ[uid] = curve
                deviceEQEnabled[uid] = !curve.isFlat
            }
        }
    }
}

public enum SettingsStore {
    public static func fileURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Fader", isDirectory: true).appendingPathComponent("settings.json")
    }

    public static func load(from url: URL) -> FaderSettings {
        guard let data = try? Data(contentsOf: url) else { return FaderSettings() }
        if var settings = try? JSONDecoder().decode(FaderSettings.self, from: data) {
            settings.applyUpdateDefaults()
            return settings
        }
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return FaderSettings() }
        if object["showAllApps"] == nil { object["showAllApps"] = false }
        if object["cableMic"] == nil { object["cableMic"] = [:] }
        if object["cablesEnabled"] == nil { object["cablesEnabled"] = true }
        if object["cableCount"] == nil { object["cableCount"] = 2 }
        if object["cableNames"] == nil { object["cableNames"] = ["Stream", "Zweiton"] }
        if object["updateOwner"] == nil { object["updateOwner"] = FaderSettings.defaultUpdateOwner }
        if object["updateRepo"] == nil { object["updateRepo"] = FaderSettings.defaultUpdateRepo }
        guard let patched = try? JSONSerialization.data(withJSONObject: object),
              var settings = try? JSONDecoder().decode(FaderSettings.self, from: patched) else {
            return FaderSettings()
        }
        settings.applyUpdateDefaults()
        return settings
    }

    public static func save(_ settings: FaderSettings, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: url, options: .atomic)
    }
}
