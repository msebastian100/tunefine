import Foundation
import Testing
@testable import FaderCore

@Test func priorityPicksHighestConnectedDevice() {
    let uid = OutputPolicy.resolve(
        mode: .priorityOnly,
        priority: ["speakers", "headphones", "dac"],
        connected: ["headphones", "dac"],
        lastSwitched: "dac"
    )
    #expect(uid == "headphones")
}

@Test func rememberLastKeepsManualDeviceBelowPriority() {
    let uid = OutputPolicy.resolve(
        mode: .rememberLast,
        priority: ["speakers", "headphones"],
        connected: ["speakers", "headphones"],
        lastSwitched: "headphones"
    )
    #expect(uid == "headphones")
}

@Test func rememberLastFallsBackToPriorityWhenMissing() {
    let uid = OutputPolicy.resolve(
        mode: .rememberLast,
        priority: ["speakers", "headphones"],
        connected: ["speakers"],
        lastSwitched: "headphones"
    )
    #expect(uid == "speakers")
}

@Test func newDevicesAreAppended() {
    let order = OutputPolicy.appendingNewDevices(priority: ["speakers"], seen: ["speakers", "dac"])
    #expect(order == ["speakers", "dac"])
}

@Test func headsetMicFollowsMatchingName() {
    let paired = InputPolicy.pairedInput(
        outputName: "Soundcore Life Q30",
        inputs: [
            NamedEndpoint(uid: "laptop-mic", name: "MacBook Pro-Mikrofon"),
            NamedEndpoint(uid: "soundcore-mic", name: "soundcore life q30")
        ]
    )
    let decision = InputPolicy.resolve(
        mode: .rememberLast,
        priority: ["laptop-mic"],
        connected: ["laptop-mic", "soundcore-mic"],
        lastSwitched: "laptop-mic",
        lastUser: "laptop-mic",
        pairedInputUID: paired,
        followEnabled: true
    )
    #expect(decision.uid == "soundcore-mic")
    #expect(decision.automatic)
    #expect(InputPolicy.rememberedUserInput(previous: "laptop-mic", decision: decision) == "laptop-mic")
}

@Test func manualMicrophoneStaysUntilTheOutputChanges() {
    let kept = InputPolicy.selection(
        followNow: false,
        followActive: false,
        mode: .rememberLast,
        priority: ["laptop-mic"],
        connected: ["laptop-mic", "usb-mic", "soundcore-mic"],
        lastSwitched: "laptop-mic",
        lastUser: "usb-mic",
        pairedInputUID: "soundcore-mic",
        followEnabled: true
    )
    #expect(kept.uid == "usb-mic")
    #expect(!kept.automatic)

    let followed = InputPolicy.selection(
        followNow: true,
        followActive: false,
        mode: .rememberLast,
        priority: ["laptop-mic"],
        connected: ["laptop-mic", "usb-mic", "soundcore-mic"],
        lastSwitched: "laptop-mic",
        lastUser: "usb-mic",
        pairedInputUID: "soundcore-mic",
        followEnabled: true
    )
    #expect(followed.uid == "soundcore-mic")
    #expect(followed.automatic)
}

@Test func disconnectRestoresLastManualMicrophone() {
    let decision = InputPolicy.resolve(
        mode: .rememberLast,
        priority: ["laptop-mic", "usb-mic"],
        connected: ["laptop-mic", "usb-mic"],
        lastSwitched: "soundcore-mic",
        lastUser: "usb-mic",
        pairedInputUID: nil,
        followEnabled: true
    )
    #expect(decision.uid == "usb-mic")
    #expect(!decision.automatic)
}

@Test func priorityMicrophoneIgnoresLastChoice() {
    let decision = InputPolicy.resolve(
        mode: .priorityOnly,
        priority: ["laptop-mic", "usb-mic"],
        connected: ["laptop-mic", "usb-mic"],
        lastSwitched: nil,
        lastUser: "usb-mic",
        pairedInputUID: nil,
        followEnabled: false
    )
    #expect(decision.uid == "laptop-mic")
}

@Test func rememberedMicrophoneBeatsAnEarlierFallback() {
    let decision = InputPolicy.selection(
        followNow: false,
        followActive: false,
        mode: .rememberLast,
        priority: ["BlackHole2ch_UID", "BuiltInMicrophoneDevice"],
        connected: ["BlackHole2ch_UID", "BuiltInMicrophoneDevice"],
        lastSwitched: "BlackHole2ch_UID",
        lastUser: "BuiltInMicrophoneDevice",
        pairedInputUID: "BlackHole2ch_UID",
        followEnabled: true
    )
    #expect(decision.uid == "BuiltInMicrophoneDevice")
    #expect(!decision.automatic)
}

@Test func microphoneAppsCountAsActive() {
    let listed = AppList.visible(
        running: [RunningAppSnapshot(bundleID: "com.kchromik.WhisperBar", name: "WhisperBar")],
        pinned: [],
        ignored: [],
        pinnedNames: [:],
        audible: ["com.kchromik.WhisperBar"],
        capturing: ["com.kchromik.WhisperBar"],
        onlyAudible: true
    )
    #expect(listed.map(\.bundleID) == ["com.kchromik.WhisperBar"])
    #expect(listed.first?.isCapturing == true)
}

@Test func audibleFilterShowsOnlyAppsThatPlaySound() {
    let listed = AppList.visible(
        running: [
            RunningAppSnapshot(bundleID: "com.apple.Safari", name: "Safari"),
            RunningAppSnapshot(bundleID: "com.plex", name: "Plex")
        ],
        pinned: ["com.music"],
        ignored: [],
        pinnedNames: ["com.music": "Musik"],
        audible: ["com.apple.Safari"],
        onlyAudible: true
    )
    #expect(listed.map(\.bundleID) == ["com.apple.Safari"])
}

@Test func silentRunningAppsStayListed() {
    let listed = AppList.visible(
        running: [RunningAppSnapshot(bundleID: "com.browser", name: "Browser")],
        pinned: ["com.music"],
        ignored: ["com.helper"],
        pinnedNames: ["com.music": "Musik"]
    )
    #expect(listed.map(\.bundleID) == ["com.browser", "com.music"])
    #expect(listed.first?.isRunning == true)
    #expect(listed.last?.isRunning == false)
}

@Test func ignoredAppsAreHidden() {
    let listed = AppList.visible(
        running: [RunningAppSnapshot(bundleID: "com.browser", name: "Browser")],
        pinned: [],
        ignored: ["com.browser"],
        pinnedNames: [:]
    )
    #expect(listed.isEmpty)
}

@Test func singleRouteFollowsCurrentSpeaker() {
    #expect(RouteResolver.outputs(route: .single, currentOutput: "boxen") == ["boxen"])
}

@Test func multiRouteKeepsChosenDevices() {
    let outputs = RouteResolver.outputs(route: .multi(uids: ["laptop", "boxen", "laptop"]), currentOutput: "other")
    #expect(outputs == ["laptop", "boxen"])
}

@Test func unitySingleRouteDoesNotNeedATap() {
    let needed = TapNeed.required(
        volume: 1,
        muted: false,
        route: .single,
        appEQEnabled: false,
        appEQFlat: true,
        deviceProcessing: false
    )
    #expect(!needed)
}

@Test func boostMuteAndMultiNeedATap() {
    #expect(TapNeed.required(volume: 1.25, muted: false, route: .single, appEQEnabled: false, appEQFlat: true, deviceProcessing: false))
    #expect(TapNeed.required(volume: 1, muted: true, route: .single, appEQEnabled: false, appEQFlat: true, deviceProcessing: false))
    #expect(TapNeed.required(volume: 1, muted: false, route: .multi(uids: ["a", "b"]), appEQEnabled: false, appEQFlat: true, deviceProcessing: false))
}

@Test func parametricFileReadsFiltersAndPreamp() {
    let text = """
    Preamp: -6.2 dB
    Filter 1: ON PK Fc 100 Hz Gain -2.3 dB Q 1.41
    Filter 2: ON LSC Fc 105 Hz Gain 7.0 dB Q 0.71
    Filter 3: OFF PK Fc 1000 Hz Gain 3 dB Q 1
    Filter 4: ON HSC Fc 8000 Hz Gain 2.1 dB Q 0.71
    """
    let parsed = ParametricEQFile.parse(text)
    #expect(abs(parsed.preampDB - (-6.2)) < 0.01)
    #expect(parsed.filters.count == 3)
    #expect(parsed.filters[0].kind == .peaking)
    #expect(parsed.filters[1].kind == .lowShelf)
    #expect(parsed.filters[2].kind == .highShelf)
}

@Test func flatBiquadLeavesSilenceAndUnity() {
    var biquad = Biquad.make(spec: FilterSpec(kind: .peaking, frequency: 1_000, q: 1.41, gainDB: 0), sampleRate: 48_000)
    let output = biquad.process(0.5)
    #expect(abs(output - 0.5) < 0.02)
}

@Test func limiterKeepsFullScaleInsideRange() {
    let limited = SoftLimiter.apply(4)
    #expect(limited < 1.01)
    #expect(limited > 0.89)
}

@Test func loudnessIsNeutralAtFullVolume() {
    let shelves = LoudnessCompensation.shelves(volume: 1)
    #expect(shelves.allSatisfy { abs($0.gainDB) < 0.001 })
}

@Test func sceneSwitchesDeviceWithoutRewritingPriority() {
    var settings = FaderSettings()
    settings.outputPriority = ["speakers", "headphones"]
    settings.lastUserInputUID = "laptop-mic"
    let scene = Scene(name: "Unterwegs", outputUID: "headphones", inputUID: "headset-mic", setsPriority: false)
    settings.apply(scene: scene)
    #expect(settings.lastOutputUID == "headphones")
    #expect(settings.outputPriority == ["speakers", "headphones"])
    #expect(settings.lastUserInputUID == "headset-mic")
}

@Test func sceneCanPromoteDeviceToPriority() {
    var settings = FaderSettings()
    settings.outputPriority = ["speakers", "headphones"]
    let scene = Scene(name: "Schreibtisch", outputUID: "headphones", setsPriority: true)
    settings.apply(scene: scene)
    #expect(settings.outputPriority.first == "headphones")
}

@Test func boostStagesRaiseFullScaleInThreeSteps() {
    #expect(abs(AppAudioSettings(volume: 1, boostStage: 0).playbackGain - 1) < 0.001)
    #expect(abs(AppAudioSettings(volume: 1, boostStage: 1).playbackGain - 2) < 0.001)
    #expect(abs(AppAudioSettings(volume: 1, boostStage: 2).playbackGain - 3) < 0.001)
    #expect(abs(AppAudioSettings(volume: 1, boostStage: 3).playbackGain - 4) < 0.001)
    #expect(abs(AppAudioSettings(volume: 0.5, boostStage: 1).playbackGain - 1) < 0.001)
}

@Test func legacyVolumeAboveUnityBecomesBoostStage() {
    let split = AppAudioSettings.splitLegacyVolume(2.5)
    #expect(split.boostStage == 2)
    #expect(abs(split.volume - (2.5 / 3)) < 0.001)
    let restored = AppAudioSettings(volume: split.volume, boostStage: split.boostStage)
    #expect(abs(restored.playbackGain - 2.5) < 0.001)
}

@Test func olderAppSettingsKeepMicGainAtFullAndVoicePlain() throws {
    let settings = try JSONDecoder().decode(AppAudioSettings.self, from: Data("{}".utf8))
    #expect(abs(settings.inputGain - 1) < 0.001)
    #expect(settings.voice == .normal)
    #expect(settings.monitorEnabled == false)
}

@Test func settingsRoundTripKeepsDeviceChoice() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("fader-settings-\(UUID().uuidString).json")
    var settings = FaderSettings()
    settings.deviceChoiceMode = .priorityOnly
    settings.lastOutputUID = "boxen"
    settings.defaultAppVolume = 0.8
    try SettingsStore.save(settings, to: url)
    let loaded = SettingsStore.load(from: url)
    #expect(loaded.deviceChoiceMode == .priorityOnly)
    #expect(loaded.lastOutputUID == "boxen")
    #expect(abs(loaded.defaultAppVolume - 0.8) < 0.001)
}
