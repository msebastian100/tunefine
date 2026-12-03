import AVFoundation
import FaderCore
import os

/// Spielt das gewählte Mikrofon auf die aktuelle Ausgabe, mit eigener Lautstärke und Stimme.
/// Die Engine bleibt verbunden. Effekte laufen im Puffer, damit ein Stimmwechsel die App nicht abreißt.
final class MicMonitor {
    static let shared = MicMonitor()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let dry = AVAudioMixerNode()
    private let box = VoiceBox()
    private let controls = OSAllocatedUnfairLock(initialState: Control(gain: 1, effect: .normal))
    private var running = false
    private var wired = false
    private var failed = false

    func update(active: Bool, gain: Float, effect: VoiceEffect) {
        let gain = min(2, max(0, gain))
        controls.withLock { $0 = Control(gain: gain, effect: effect) }
        if active {
            startIfNeeded()
        } else {
            failed = false
            stop()
        }
    }

    private func startIfNeeded() {
        if running || failed { return }
        let input = engine.inputNode
        let hardware = input.outputFormat(forBus: 0)
        guard hardware.channelCount > 0, hardware.sampleRate > 0,
              let stereo = AVAudioFormat(standardFormatWithSampleRate: hardware.sampleRate, channels: 2) else {
            failed = true
            return
        }

        if !wired {
            engine.attach(dry)
            engine.attach(player)
            dry.outputVolume = 0
            engine.connect(input, to: dry, format: hardware)
            engine.connect(dry, to: engine.mainMixerNode, format: hardware)
            engine.connect(player, to: engine.mainMixerNode, format: stereo)
            wired = true
        }
        engine.mainMixerNode.outputVolume = 0.2

        let box = self.box
        let controls = self.controls
        let player = self.player
        input.installTap(onBus: 0, bufferSize: 512, format: hardware) { buffer, _ in
            let snapshot = controls.withLock { $0 }
            guard let rendered = box.render(buffer, gain: snapshot.gain, effect: snapshot.effect, format: stereo) else { return }
            player.scheduleBuffer(rendered, completionHandler: nil)
        }

        let started = FaderCatchException {
            do {
                try self.engine.start()
                self.player.play()
            } catch {
                self.failed = true
            }
        }
        if started && !failed {
            running = true
        } else {
            failed = true
            tearDown()
        }
    }

    private func stop() {
        guard running else { return }
        tearDown()
    }

    private func tearDown() {
        _ = FaderCatchException {
            self.engine.inputNode.removeTap(onBus: 0)
            self.player.stop()
            if self.engine.isRunning { self.engine.stop() }
        }
        running = false
    }
}

private struct Control {
    var gain: Float
    var effect: VoiceEffect
}

/// Tonhöhe, Roboter, Echo und Funk, ohne die Audio-Engine neu zu verkabeln.
private final class VoiceBox: @unchecked Sendable {
    private var ring = [Float](repeating: 0, count: 8192)
    private var write = 0
    private var cursor: Float = 0
    private var phase: Float = 0
    private var low: Float = 0
    private var band: Float = 0
    private var echo = [Float](repeating: 0, count: 8192)
    private var echoWrite = 0
    private let mask = 8191
    private let minDelay: Float = 512
    private let span: Float = 2048

    func render(_ input: AVAudioPCMBuffer, gain: Float, effect: VoiceEffect, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard input.format.commonFormat == .pcmFormatFloat32,
              let source = input.floatChannelData?[0],
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: input.frameLength),
              let left = output.floatChannelData?[0],
              let right = output.floatChannelData?[1] else { return nil }
        let frames = Int(input.frameLength)
        output.frameLength = input.frameLength
        let rate = Float(input.format.sampleRate)
        let ratio: Float = switch effect {
        case .deep: 0.76
        case .high: 1.48
        default: 1
        }
        for index in 0..<frames {
            let sample = source[index]
            ring[write & mask] = sample
            var heard = ratio == 1 ? sample : pitched(ratio)
            write &+= 1
            switch effect {
            case .robot:
                heard *= sin(phase)
                phase += 2 * .pi * 42 / max(rate, 1)
            case .radio:
                heard = radio(heard)
            case .echo:
                let delayed = echo[(echoWrite - 4200) & mask]
                echo[echoWrite & mask] = heard * 0.35 + delayed * 0.28
                heard += delayed * 0.2
                echoWrite &+= 1
            case .normal, .deep, .high:
                break
            }
            let shaped = tanh(heard * gain)
            left[index] = shaped
            right[index] = shaped
        }
        return output
    }

    private func pitched(_ ratio: Float) -> Float {
        cursor += 1 - ratio
        if cursor >= span { cursor -= span }
        if cursor < 0 { cursor += span }
        let second = (cursor + span / 2).truncatingRemainder(dividingBy: span)
        let fadeA = sin(.pi * cursor / span)
        let fadeB = sin(.pi * second / span)
        let mixed = read(minDelay + cursor) * fadeA + read(minDelay + second) * fadeB
        return mixed / max(fadeA + fadeB, 0.001)
    }

    private func read(_ delay: Float) -> Float {
        var position = Float(write) - delay
        let length = Float(ring.count)
        position.formTruncatingRemainder(dividingBy: length)
        if position < 0 { position += length }
        let lower = Int(position)
        let fraction = position - Float(lower)
        let a = ring[lower & mask]
        let b = ring[(lower + 1) & mask]
        return a + (b - a) * fraction
    }

    private func radio(_ sample: Float) -> Float {
        low += 0.14 * (sample - low)
        let highPassed = sample - low
        band += 0.42 * (highPassed - band)
        return band * 1.5
    }
}
