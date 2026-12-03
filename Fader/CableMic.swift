import AudioToolbox
import CoreAudio
import FaderCore

/// Mischt das echte Mikrofon in ein virtuelles Kabel, ohne das Systemmikrofon umzustellen.
final class CableMicMixer {
    static let shared = CableMicMixer()

    private final class Feed: @unchecked Sendable {
        private let lock = NSLock()
        private var samples = [Float](repeating: 0, count: 48_000 * 2)
        private var write = 0
        private var count = 0
        private var appSamples = [Float](repeating: 0, count: 48_000 * 2)
        private var appWrite = 0
        private var appCount = 0

        func storeInterleaved(_ samples: UnsafePointer<Float>, frames: Int, channels: Int) {
            guard frames > 0, channels > 0 else { return }
            lock.lock()
            for frame in 0..<frames {
                let left = samples[frame * channels]
                let right = channels > 1 ? samples[frame * channels + 1] : left
                appSamples[appWrite] = left.isFinite ? left : 0
                appSamples[appWrite + 1] = right.isFinite ? right : 0
                appWrite = (appWrite + 2) % appSamples.count
                appCount = min(appCount + 1, appSamples.count / 2)
            }
            lock.unlock()
        }

        func store(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int) {
            guard frames > 0 else { return }
            lock.lock()
            for frame in 0..<frames {
                samples[write] = left[frame]
                samples[write + 1] = right?[frame] ?? left[frame]
                write = (write + 2) % samples.count
                count = min(count + 1, samples.count / 2)
            }
            lock.unlock()
        }

        func render(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
            let buffers = UnsafeMutableAudioBufferListPointer(list)
            guard frames > 0, let first = buffers.first, let destination = first.mData?.assumingMemoryBound(to: Float.self) else { return }
            let channels = max(1, min(Int(first.mNumberChannels), 2))
            let capacity = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            guard capacity > 0 else { return }
            let interleaved = buffers.count == 1 && channels >= 2
            let frameLimit = min(frames, capacity / channels)
            guard frameLimit > 0 else { return }
            let separate = buffers.count > 1 ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
            lock.lock()
            fill(destination, separate, interleaved: interleaved, frames: frameLimit, sample: 0)
            overlay(source: samples, writeIndex: write, available: count, destination: destination, separate: separate, interleaved: interleaved, frames: frameLimit)
            count = max(0, count - min(frameLimit, count))
            overlay(source: appSamples, writeIndex: appWrite, available: appCount, destination: destination, separate: separate, interleaved: interleaved, frames: frameLimit)
            appCount = max(0, appCount - min(frameLimit, appCount))
            lock.unlock()
        }

        private func overlay(
            source: [Float],
            writeIndex: Int,
            available: Int,
            destination: UnsafeMutablePointer<Float>,
            separate: UnsafeMutablePointer<Float>?,
            interleaved: Bool,
            frames: Int
        ) {
            let take = min(frames, available)
            guard take > 0 else { return }
            var read = writeIndex - take * 2
            if read < 0 { read += source.count }
            if interleaved {
                let lead = frames - take
                for frame in 0..<take {
                    destination[(lead + frame) * 2] += source[read]
                    destination[(lead + frame) * 2 + 1] += source[read + 1]
                    read = (read + 2) % source.count
                }
            } else if let separate {
                let lead = frames - take
                for frame in 0..<take {
                    destination[lead + frame] += source[read]
                    separate[lead + frame] += source[read + 1]
                    read = (read + 2) % source.count
                }
            } else {
                let lead = frames - take
                for frame in 0..<take {
                    destination[lead + frame] += source[read]
                    read = (read + 2) % source.count
                }
            }
        }

        private func fill(_ left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>?, interleaved: Bool, frames: Int, sample: Float) {
            if interleaved {
                for frame in 0..<frames {
                    left[frame * 2] = sample
                    left[frame * 2 + 1] = sample
                }
            } else {
                for frame in 0..<frames {
                    left[frame] = sample
                    right?[frame] = sample
                }
            }
        }
    }

    private final class Session: @unchecked Sendable {
        var feeds: [String: Feed] = [:]
        var micFeeds: [Feed] = []
        var input: AudioUnit?
        var capture: UnsafeMutableAudioBufferListPointer?
        var captureData: [UnsafeMutableRawPointer] = []
        var outputs: [String: AudioUnit] = [:]
        var inputChannels = 1
        var inputInterleaved = true
        var inputFloat = true
        let key: String

        init(key: String) { self.key = key }

        func storeMic(left: UnsafePointer<Float>, right: UnsafePointer<Float>?, frames: Int) {
            for feed in micFeeds {
                feed.store(left: left, right: right, frames: frames)
            }
        }

        func storeRendered(frames: Int) {
            guard let capture, frames > 0 else { return }
            if inputFloat {
                guard let left = capture[0].mData?.assumingMemoryBound(to: Float.self) else { return }
                let right = inputChannels > 1 && inputInterleaved ? nil : (capture.count > 1 ? capture[1].mData?.assumingMemoryBound(to: Float.self) : nil)
                if inputInterleaved && inputChannels > 1 {
                    var splitLeft = [Float](repeating: 0, count: frames)
                    var splitRight = [Float](repeating: 0, count: frames)
                    for frame in 0..<frames {
                        splitLeft[frame] = left[frame * inputChannels]
                        splitRight[frame] = left[frame * inputChannels + 1]
                    }
                    splitLeft.withUnsafeBufferPointer { leftBuffer in
                        splitRight.withUnsafeBufferPointer { rightBuffer in
                            guard let leftBase = leftBuffer.baseAddress, let rightBase = rightBuffer.baseAddress else { return }
                            storeMic(left: leftBase, right: rightBase, frames: frames)
                        }
                    }
                } else {
                    storeMic(left: left, right: right, frames: frames)
                }
                return
            }
            guard let raw = capture[0].mData?.assumingMemoryBound(to: Int32.self) else { return }
            var left = [Float](repeating: 0, count: frames)
            var right = [Float](repeating: 0, count: frames)
            let stride = inputInterleaved ? inputChannels : 1
            let rightSource = inputChannels > 1 && !inputInterleaved ? capture[1].mData?.assumingMemoryBound(to: Int32.self) : nil
            for frame in 0..<frames {
                left[frame] = Float(raw[frame * stride]) / Float(Int32.max)
                if let rightSource {
                    right[frame] = Float(rightSource[frame]) / Float(Int32.max)
                } else if inputChannels > 1 {
                    right[frame] = Float(raw[frame * stride + 1]) / Float(Int32.max)
                } else {
                    right[frame] = left[frame]
                }
            }
            left.withUnsafeBufferPointer { leftBuffer in
                right.withUnsafeBufferPointer { rightBuffer in
                    guard let leftBase = leftBuffer.baseAddress, let rightBase = rightBuffer.baseAddress else { return }
                    storeMic(left: leftBase, right: rightBase, frames: frames)
                }
            }
        }
    }

    private var session: Session?
    private var activeKey: String?

    private static let inputProc: AURenderCallback = { refCon, flags, time, _, frames, _ in
        let session = Unmanaged<Session>.fromOpaque(refCon).takeUnretainedValue()
        guard let unit = session.input, let capture = session.capture, frames > 0, frames <= 8192 else { return noErr }
        let bytes = frames * UInt32(MemoryLayout<Float>.size) * (session.inputInterleaved ? UInt32(session.inputChannels) : 1)
        for index in 0..<capture.count {
            capture[index].mDataByteSize = bytes
        }
        let status = AudioUnitRender(unit, flags, time, 1, frames, capture.unsafeMutablePointer)
        if status == noErr {
            session.storeRendered(frames: Int(frames))
        }
        return noErr
    }

    private static let outputProc: AURenderCallback = { refCon, _, _, _, frames, data in
        guard let data else { return noErr }
        let feed = Unmanaged<Feed>.fromOpaque(refCon).takeUnretainedValue()
        feed.render(data, frames: Int(frames))
        return noErr
    }

    func writeApp(uid: String, samples: UnsafePointer<Float>, frames: Int, channels: Int) {
        session?.feeds[uid]?.storeInterleaved(samples, frames: frames, channels: channels)
    }

    func sync(cables: [AudioEndpoint], inputDeviceID: AudioObjectID?, micUIDs: Set<String> = []) {
        let key = cables.map(\.uid).sorted().joined(separator: "|") + ":" + String(inputDeviceID ?? 0) + ":" + micUIDs.sorted().joined(separator: ",")
        if key == activeKey { return }
        stopAll()
        guard !cables.isEmpty else { return }
        if start(cables, inputDeviceID: inputDeviceID, micUIDs: micUIDs, key: key) {
            activeKey = key
        }
    }

    func stopAll() {
        activeKey = nil
        guard let session else { return }
        self.session = nil
        if let input = session.input {
            AudioOutputUnitStop(input)
            AudioUnitUninitialize(input)
            AudioComponentInstanceDispose(input)
        }
        for output in session.outputs.values {
            AudioOutputUnitStop(output)
            AudioUnitUninitialize(output)
            AudioComponentInstanceDispose(output)
        }
        session.capture?.unsafeMutablePointer.deallocate()
        for pointer in session.captureData { pointer.deallocate() }
    }

    private func start(_ cables: [AudioEndpoint], inputDeviceID: AudioObjectID?, micUIDs: Set<String>, key: String) -> Bool {
        let session = Session(key: key)
        var feeds: [String: Feed] = [:]
        var outputs: [String: AudioUnit] = [:]
        for cable in cables {
            let feed = Feed()
            guard let output = makeUnit(device: cable.deviceID, input: false, session: session, feed: feed) else { continue }
            feeds[cable.uid] = feed
            outputs[cable.uid] = output
        }
        guard !outputs.isEmpty else { return false }
        session.feeds = feeds
        session.outputs = outputs
        session.micFeeds = micUIDs.compactMap { feeds[$0] }
        if let inputDeviceID, !session.micFeeds.isEmpty,
           let input = makeUnit(device: inputDeviceID, input: true, session: session, feed: nil),
           prepareCapture(input, session: session) {
            session.input = input
        }
        self.session = session
        for output in outputs.values {
            guard AudioUnitInitialize(output) == noErr, AudioOutputUnitStart(output) == noErr else {
                stopAll()
                return false
            }
        }
        if let input = session.input, AudioUnitInitialize(input) != noErr || AudioOutputUnitStart(input) != noErr {
            AudioOutputUnitStop(input)
            AudioUnitUninitialize(input)
            AudioComponentInstanceDispose(input)
            session.input = nil
        }
        return true
    }

    private func makeUnit(device: AudioDeviceID, input: Bool, session: Session, feed: Feed?) -> AudioUnit? {
        var description = AudioComponentDescription(
            componentType: kAudioUnitType_Output,
            componentSubType: kAudioUnitSubType_HALOutput,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        guard let component = AudioComponentFindNext(nil, &description) else { return nil }
        var unit: AudioUnit?
        guard AudioComponentInstanceNew(component, &unit) == noErr, let unit else { return nil }
        var enable: UInt32 = 1
        var disable: UInt32 = 0
        let enableScope: AudioUnitScope = input ? kAudioUnitScope_Input : kAudioUnitScope_Output
        let disableScope: AudioUnitScope = input ? kAudioUnitScope_Output : kAudioUnitScope_Input
        let enableElement: AudioUnitElement = input ? 1 : 0
        let disableElement: AudioUnitElement = input ? 0 : 1
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, enableScope, enableElement, &enable, 4)
        AudioUnitSetProperty(unit, kAudioOutputUnitProperty_EnableIO, disableScope, disableElement, &disable, 4)
        var deviceID = device
        guard AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &deviceID, UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr else {
            AudioComponentInstanceDispose(unit)
            return nil
        }
        if !input {
            var format = AudioStreamBasicDescription()
            var formatSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            guard AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &format, &formatSize) == noErr,
                  AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &format, formatSize) == noErr else {
                AudioComponentInstanceDispose(unit)
                return nil
            }
        }
        let refCon: UnsafeMutableRawPointer
        if input {
            refCon = Unmanaged.passUnretained(session).toOpaque()
        } else if let feed {
            refCon = Unmanaged.passUnretained(feed).toOpaque()
        } else {
            AudioComponentInstanceDispose(unit)
            return nil
        }
        let callback = AURenderCallbackStruct(
            inputProc: input ? Self.inputProc : Self.outputProc,
            inputProcRefCon: refCon
        )
        var callbackValue = callback
        let selector: AudioUnitPropertyID = input ? kAudioOutputUnitProperty_SetInputCallback : kAudioUnitProperty_SetRenderCallback
        let scope: AudioUnitScope = input ? kAudioUnitScope_Global : kAudioUnitScope_Input
        let element: AudioUnitElement = input ? 0 : 0
        guard AudioUnitSetProperty(unit, selector, scope, element, &callbackValue, UInt32(MemoryLayout<AURenderCallbackStruct>.size)) == noErr else {
            AudioComponentInstanceDispose(unit)
            return nil
        }
        return unit
    }

    private func prepareCapture(_ unit: AudioUnit, session: Session) -> Bool {
        var format = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        guard AudioUnitGetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 1, &format, &size) == noErr,
              format.mChannelsPerFrame > 0,
              AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, &format, size) == noErr else {
            return false
        }
        let interleaved = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved == 0
        let channels = Int(format.mChannelsPerFrame)
        let buffers = interleaved ? 1 : channels
        let list = AudioBufferList.allocate(maximumBuffers: buffers)
        let bytes = 8192 * MemoryLayout<Float>.size * (interleaved ? channels : 1)
        for index in 0..<buffers {
            let pointer = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 16)
            session.captureData.append(pointer)
            list[index] = AudioBuffer(mNumberChannels: interleaved ? format.mChannelsPerFrame : 1, mDataByteSize: UInt32(bytes), mData: pointer)
        }
        session.capture = list
        session.inputChannels = channels
        session.inputInterleaved = interleaved
        session.inputFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        return true
    }
}
