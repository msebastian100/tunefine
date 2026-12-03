import CoreAudio
import Foundation
import os

public struct TapRequest: Sendable {
    public var bundleID: String
    public var processIDs: [AudioObjectID]
    public var gain: Float
    public var muted: Bool
    public var outputUIDs: [String]
    public var appFilters: [FilterSpec]
    public var deviceFilters: [String: [FilterSpec]]
    public var preampDB: Float
    public var meterOnly: Bool

    public init(
        bundleID: String,
        processIDs: [AudioObjectID],
        gain: Float,
        muted: Bool,
        outputUIDs: [String],
        appFilters: [FilterSpec],
        deviceFilters: [String: [FilterSpec]],
        preampDB: Float,
        meterOnly: Bool = false
    ) {
        self.bundleID = bundleID
        self.processIDs = processIDs
        self.gain = gain
        self.muted = muted
        self.outputUIDs = outputUIDs
        self.appFilters = appFilters
        self.deviceFilters = deviceFilters
        self.preampDB = preampDB
        self.meterOnly = meterOnly
    }
}

public final class ProcessTapEngine: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: [String: TapSession]())
    private let levels = OSAllocatedUnfairLock(initialState: [String: Float]())
    /// Fertig gemischter App-Ton, der an ein virtuelles Kabel geht. Das Kabel bleibt
    /// außerhalb des Aggregats, sonst nimmt es seine eigene Ausgabe wieder auf.
    public var cableWriter: ((String, UnsafePointer<Float>, Int, Int) -> Void)?

    public init() {}

    public func sync(_ requests: [TapRequest]) {
        let wanted = Set(requests.map(\.bundleID))
        lock.withLock { sessions in
            for bundleID in sessions.keys where !wanted.contains(bundleID) {
                sessions[bundleID]?.stop()
                sessions[bundleID] = nil
            }
            for request in requests where !request.processIDs.isEmpty && (request.meterOnly || !request.outputUIDs.isEmpty) {
                if let existing = sessions[request.bundleID] {
                    existing.update(request)
                } else {
                    let session = TapSession(request: request, cableWriter: { [weak self] in
                        self?.cableWriter
                    }) { [weak self] bundleID, level in
                        self?.levels.withLock { $0[bundleID] = level }
                    }
                    if session.start() {
                        sessions[request.bundleID] = session
                    }
                }
            }
        }
        levels.withLock { stored in
            for key in stored.keys where !wanted.contains(key) {
                stored[key] = nil
            }
        }
    }

    public func level(for bundleID: String) -> Float {
        levels.withLock { $0[bundleID] ?? 0 }
    }

    public func stopAll() {
        lock.withLock { sessions in
            for session in sessions.values { session.stop() }
            sessions.removeAll()
        }
    }
}

private final class TapSession: @unchecked Sendable {
    private var request: TapRequest
    private let onLevel: (String, Float) -> Void
    private let cableWriter: () -> ((String, UnsafePointer<Float>, Int, Int) -> Void)?
    private let state = OSAllocatedUnfairLock(initialState: Processor())
    private var tap: AudioHardwareTap?
    private var aggregate: AudioHardwareAggregateDevice?
    private var ioProc: AudioDeviceIOProcID?
    private var started = false
    private var boundOutputs: [String] = []
    private var boundProcesses: [AudioObjectID] = []

    init(
        request: TapRequest,
        cableWriter: @escaping () -> ((String, UnsafePointer<Float>, Int, Int) -> Void)?,
        onLevel: @escaping (String, Float) -> Void
    ) {
        self.request = request
        self.cableWriter = cableWriter
        self.onLevel = onLevel
        state.withLock { $0.configure(request, sampleRate: 48_000) }
    }

    func update(_ request: TapRequest) {
        let outputsChanged = request.outputUIDs != boundOutputs || request.meterOnly != self.request.meterOnly
        let processesChanged = request.processIDs != boundProcesses
        self.request = request
        let rate = (try? aggregate?.nominalSampleRate) ?? 48_000
        state.withLock { $0.configure(request, sampleRate: Float(rate)) }
        if outputsChanged || processesChanged || aggregate == nil {
            stop()
            _ = start()
        }
    }

    func start() -> Bool {
        let description = CATapDescription(stereoMixdownOfProcesses: request.processIDs)
        description.name = "Fader \(request.bundleID)"
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = request.meterOnly ? .unmuted : .mutedWhenTapped
        guard let tap = try? AudioHardwareSystem.shared.makeProcessTap(description: description),
              let tapUID = try? tap.uid
        else { return false }
        if !request.meterOnly && request.outputUIDs.isEmpty {
            try? AudioHardwareSystem.shared.destroyProcessTap(tap)
            return false
        }
        self.tap = tap
        var ordered = request.outputUIDs.filter { !$0.hasPrefix("cable.fader.") }
        if ordered.isEmpty, let clock = try? AudioHardwareSystem.shared.defaultOutputDevice?.uid, !clock.hasPrefix("cable.fader.") {
            ordered = [clock]
        }
        var subdevices: [[String: Any]] = []
        for (index, uid) in ordered.enumerated() {
            subdevices.append([
                kAudioSubDeviceUIDKey: uid,
                kAudioSubDeviceDriftCompensationKey: index == 0 ? 0 : 1
            ])
        }
        var composition: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "fader.\(UUID().uuidString)",
            kAudioAggregateDeviceNameKey: "Fader \(request.bundleID)",
            kAudioAggregateDeviceIsPrivateKey: 1,
            kAudioAggregateDeviceIsStackedKey: 0,
            kAudioAggregateDeviceTapAutoStartKey: request.meterOnly ? 1 : 0,
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: tapUID,
                kAudioSubTapDriftCompensationKey: 1
            ]]
        ]
        if let primary = ordered.first {
            composition[kAudioAggregateDeviceMainSubDeviceKey] = primary
            composition[kAudioAggregateDeviceSubDeviceListKey] = subdevices
        }
        var aggregate = try? AudioHardwareSystem.shared.makeAggregateDevice(description: composition)
        if aggregate == nil, request.meterOnly, let clock = try? AudioHardwareSystem.shared.defaultOutputDevice?.uid {
            composition[kAudioAggregateDeviceMainSubDeviceKey] = clock
            composition[kAudioAggregateDeviceSubDeviceListKey] = [[
                kAudioSubDeviceUIDKey: clock,
                kAudioSubDeviceDriftCompensationKey: 0
            ]]
            composition[kAudioAggregateDeviceUIDKey] = "fader.\(UUID().uuidString)"
            aggregate = try? AudioHardwareSystem.shared.makeAggregateDevice(description: composition)
        }
        guard let aggregate else {
            try? AudioHardwareSystem.shared.destroyProcessTap(tap)
            self.tap = nil
            return false
        }
        self.aggregate = aggregate
        let sampleRate = (try? aggregate.nominalSampleRate) ?? 48_000
        state.withLock { $0.configure(request, sampleRate: Float(sampleRate)) }
        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregate.id, nil) { [weak self] _, input, _, output, _ in
            self?.render(input: input, output: output)
        }
        guard status == noErr, let proc else {
            stop()
            return false
        }
        ioProc = proc
        do {
            try aggregate.start(IOProcID: proc)
            started = true
            boundOutputs = request.outputUIDs
            boundProcesses = request.processIDs
            return true
        } catch {
            stop()
            return false
        }
    }

    func stop() {
        if let aggregate, let ioProc {
            if started {
                try? aggregate.stop(IOProcID: ioProc)
            }
            AudioDeviceDestroyIOProcID(aggregate.id, ioProc)
        }
        if let aggregate {
            try? AudioHardwareSystem.shared.destroyAggregateDevice(aggregate)
        }
        if let tap {
            try? AudioHardwareSystem.shared.destroyProcessTap(tap)
        }
        aggregate = nil
        tap = nil
        ioProc = nil
        started = false
    }

    private func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let inputList = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputList = UnsafeMutableAudioBufferListPointer(output)
        let meterOnly = request.meterOnly
        let bundleID = request.bundleID
        let level = state.withLock { processor -> Float in
            let level = processor.measure(inputList)
            if meterOnly {
                processor.silence(outputList)
            } else {
                processor.process(input: inputList, output: outputList)
                self.forwardToCables(outputList)
                let playsSpeaker = request.outputUIDs.contains { !$0.hasPrefix("cable.fader.") }
                if !playsSpeaker {
                    processor.silence(outputList)
                }
            }
            return level
        }
        onLevel(bundleID, level)
    }

    private func forwardToCables(_ output: UnsafeMutableAudioBufferListPointer) {
        guard let writer = cableWriter() else { return }
        let cables = request.outputUIDs.filter { $0.hasPrefix("cable.fader.") }
        guard !cables.isEmpty, let buffer = output.first, let data = buffer.mData else { return }
        let channels = max(Int(buffer.mNumberChannels), 1)
        let floats = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
        let frames = floats / channels
        guard frames > 0 else { return }
        let samples = data.bindMemory(to: Float.self, capacity: floats)
        for uid in cables {
            writer(uid, samples, frames, channels)
        }
    }

}

private struct Processor {
    var gain: Float = 1
    var muted = false
    var preamp: Float = 1
    var app: [Biquad] = []
    var appRight: [Biquad] = []
    var device: [Biquad] = []
    var deviceRight: [Biquad] = []
    var sampleRate: Float = 48_000
    var envelope: Float = 0

    mutating func measure(_ input: UnsafeMutableAudioBufferListPointer) -> Float {
        var peak: Float = 0
        for buffer in input {
            guard let data = buffer.mData, buffer.mDataByteSize >= MemoryLayout<Float>.size else { continue }
            let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let samples = data.bindMemory(to: Float.self, capacity: count)
            for index in 0..<count {
                let value = abs(samples[index])
                if value.isFinite, value < 8, value > peak {
                    peak = value
                }
            }
        }
        envelope = max(min(1, peak), envelope * 0.84)
        return envelope
    }

    func silence(_ output: UnsafeMutableAudioBufferListPointer) {
        for buffer in output {
            guard let data = buffer.mData, buffer.mDataByteSize > 0 else { continue }
            memset(data, 0, Int(buffer.mDataByteSize))
        }
    }

    mutating func configure(_ request: TapRequest, sampleRate: Float) {
        self.sampleRate = sampleRate
        gain = request.muted ? 0 : request.gain
        muted = request.muted
        preamp = pow(10, request.preampDB / 20)
        let primary = request.outputUIDs.first ?? ""
        app = request.appFilters.map { Biquad.make(spec: $0, sampleRate: sampleRate) }
        appRight = app
        device = (request.deviceFilters[primary] ?? []).map { Biquad.make(spec: $0, sampleRate: sampleRate) }
        deviceRight = device
    }

    mutating func process(
        input: UnsafeMutableAudioBufferListPointer,
        output: UnsafeMutableAudioBufferListPointer
    ) {
        let source = Self.tapSource(input)
        let destinations = Self.playbackBuffers(output)
        guard let source, !destinations.isEmpty else { return }
        let frames = min(source.frames, destinations.map(\.frames).min() ?? 0)
        guard frames > 0, source.channels > 0 else { return }
        for frame in 0..<frames {
            let left = render(source.sample(frame: frame, channel: 0), right: false)
            let right = render(source.sample(frame: frame, channel: 1), right: true)
            for destination in destinations {
                destination.store(left, frame: frame, channel: 0)
                if destination.channels > 1 {
                    destination.store(right, frame: frame, channel: 1)
                }
            }
        }
    }

    /// Ein Aggregat mit Lautsprecher und Kabel liefert pro Gerät einen eigenen
    /// Stereopuffer. Der Prozess-Ton steht im letzten Eingang, davor liegt der
    /// stille Eingang des Kabels. Dieselbe Stereo wird an jeden Ausgang geschrieben.
    private struct TapSource {
        var pointer: UnsafeMutablePointer<Float>?
        var planar: [UnsafeMutablePointer<Float>]
        var frames: Int
        var channels: Int

        func sample(frame: Int, channel: Int) -> Float {
            guard frame < frames, channels > 0 else { return 0 }
            if let pointer {
                let index = min(channel, channels - 1)
                return pointer[frame * channels + index]
            }
            guard !planar.isEmpty else { return 0 }
            return planar[min(channel, planar.count - 1)][frame]
        }
    }

    private struct PlaybackBuffer {
        var pointer: UnsafeMutablePointer<Float>
        var frames: Int
        var channels: Int

        func store(_ sample: Float, frame: Int, channel: Int) {
            guard frame < frames, channel < channels else { return }
            pointer[frame * channels + channel] = sample
        }
    }

    private static func tapSource(_ list: UnsafeMutableAudioBufferListPointer) -> TapSource? {
        let populated = list.filter { $0.mData != nil && $0.mDataByteSize >= MemoryLayout<Float>.size }
        guard let chosen = populated.last(where: { $0.mNumberChannels > 1 }) ?? populated.last else { return nil }
        guard let data = chosen.mData else { return nil }
        let floats = Int(chosen.mDataByteSize) / MemoryLayout<Float>.size
        if populated.count > 1, populated.allSatisfy({ $0.mNumberChannels <= 1 }) {
            let pointers = populated.compactMap { buffer -> UnsafeMutablePointer<Float>? in
                guard let bufferData = buffer.mData else { return nil }
                let count = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                return bufferData.bindMemory(to: Float.self, capacity: max(count, 1))
            }
            let frames = pointers.map { _ in floats }.min() ?? floats
            return TapSource(pointer: nil, planar: pointers, frames: frames, channels: pointers.count)
        }
        let channels = max(Int(chosen.mNumberChannels), 1)
        let frames = floats / channels
        guard frames > 0 else { return nil }
        return TapSource(
            pointer: data.bindMemory(to: Float.self, capacity: floats),
            planar: [],
            frames: frames,
            channels: channels
        )
    }

    private static func playbackBuffers(_ list: UnsafeMutableAudioBufferListPointer) -> [PlaybackBuffer] {
        list.compactMap { buffer in
            guard let data = buffer.mData, buffer.mDataByteSize >= MemoryLayout<Float>.size else { return nil }
            let floats = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
            let channels = max(Int(buffer.mNumberChannels), 1)
            let frames = floats / channels
            guard frames > 0 else { return nil }
            return PlaybackBuffer(
                pointer: data.bindMemory(to: Float.self, capacity: floats),
                frames: frames,
                channels: channels
            )
        }
    }

    private mutating func render(_ input: Float, right: Bool) -> Float {
        if muted || gain <= 0.0001 { return 0 }
        var sample = input * preamp
        if right {
            for index in appRight.indices { sample = appRight[index].process(sample) }
            for index in deviceRight.indices { sample = deviceRight[index].process(sample) }
        } else {
            for index in app.indices { sample = app[index].process(sample) }
            for index in device.indices { sample = device[index].process(sample) }
        }
        return SoftLimiter.apply(sample * gain)
    }
}
