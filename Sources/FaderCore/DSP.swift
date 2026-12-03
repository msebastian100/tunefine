import Foundation

public struct FilterSpec: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case peaking
        case lowShelf
        case highShelf
    }

    public var kind: Kind
    public var frequency: Float
    public var q: Float
    public var gainDB: Float

    public init(kind: Kind, frequency: Float, q: Float, gainDB: Float) {
        self.kind = kind
        self.frequency = frequency
        self.q = q
        self.gainDB = gainDB
    }
}

public struct Biquad: Equatable, Sendable {
    public var b0: Float
    public var b1: Float
    public var b2: Float
    public var a1: Float
    public var a2: Float
    public var z1: Float
    public var z2: Float

    public init(b0: Float, b1: Float, b2: Float, a1: Float, a2: Float, z1: Float = 0, z2: Float = 0) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
        self.z1 = z1
        self.z2 = z2
    }

    public static func identity() -> Biquad {
        Biquad(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
    }

    /// Robert Bristow-Johnson, Audio EQ Cookbook.
    public static func make(spec: FilterSpec, sampleRate: Float) -> Biquad {
        let frequency = min(max(spec.frequency, 10), sampleRate * 0.45)
        let q = max(spec.q, 0.05)
        let gain = spec.gainDB
        let a = pow(10, gain / 40)
        let omega = 2 * Float.pi * frequency / sampleRate
        let sine = sin(omega)
        let cosine = cos(omega)
        let alpha = sine / (2 * q)
        let b0: Float
        let b1: Float
        let b2: Float
        let a0: Float
        let a1: Float
        let a2: Float
        switch spec.kind {
        case .peaking:
            b0 = 1 + alpha * a
            b1 = -2 * cosine
            b2 = 1 - alpha * a
            a0 = 1 + alpha / a
            a1 = -2 * cosine
            a2 = 1 - alpha / a
        case .lowShelf:
            let beta = 2 * sqrt(a) * alpha
            b0 = a * ((a + 1) - (a - 1) * cosine + beta)
            b1 = 2 * a * ((a - 1) - (a + 1) * cosine)
            b2 = a * ((a + 1) - (a - 1) * cosine - beta)
            a0 = (a + 1) + (a - 1) * cosine + beta
            a1 = -2 * ((a - 1) + (a + 1) * cosine)
            a2 = (a + 1) + (a - 1) * cosine - beta
        case .highShelf:
            let beta = 2 * sqrt(a) * alpha
            b0 = a * ((a + 1) + (a - 1) * cosine + beta)
            b1 = -2 * a * ((a - 1) + (a + 1) * cosine)
            b2 = a * ((a + 1) + (a - 1) * cosine - beta)
            a0 = (a + 1) - (a - 1) * cosine + beta
            a1 = 2 * ((a - 1) - (a + 1) * cosine)
            a2 = (a + 1) - (a - 1) * cosine - beta
        }
        return Biquad(
            b0: b0 / a0,
            b1: b1 / a0,
            b2: b2 / a0,
            a1: a1 / a0,
            a2: a2 / a0
        )
    }

    public mutating func process(_ sample: Float) -> Float {
        let output = b0 * sample + z1
        z1 = b1 * sample - a1 * output + z2
        z2 = b2 * sample - a2 * output
        if !output.isFinite {
            z1 = 0
            z2 = 0
            return 0
        }
        return output
    }

    public mutating func process(buffer: UnsafeMutablePointer<Float>, count: Int, stride: Int) {
        var index = 0
        while index < count {
            buffer[index * stride] = process(buffer[index * stride])
            index += 1
        }
    }
}

public enum SoftLimiter {
    public static func apply(_ sample: Float) -> Float {
        let threshold: Float = 0.89
        let magnitude = abs(sample)
        if magnitude <= threshold { return sample }
        let shaped = threshold + (1 - threshold) * tanh((magnitude - threshold) / (1 - threshold))
        return sample < 0 ? -shaped : shaped
    }
}

public struct EQCurve: Codable, Equatable, Sendable {
    public static let bandCount = 10
    public static let frequencies: [Float] = [31, 63, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000]

    public var gains: [Float]

    public init(gains: [Float] = Array(repeating: 0, count: EQCurve.bandCount)) {
        if gains.count == EQCurve.bandCount {
            self.gains = gains
        } else {
            var filled = Array(repeating: Float(0), count: EQCurve.bandCount)
            for (index, gain) in gains.prefix(EQCurve.bandCount).enumerated() {
                filled[index] = gain
            }
            self.gains = filled
        }
    }

    public var isFlat: Bool {
        gains.allSatisfy { abs($0) < 0.05 }
    }

    public func peakingSpecs() -> [FilterSpec] {
        zip(Self.frequencies, gains).map { frequency, gain in
            FilterSpec(kind: .peaking, frequency: frequency, q: 1.41, gainDB: gain)
        }
    }

    public static func preset(_ kind: BuiltinEQPreset) -> EQCurve {
        switch kind {
        case .flat:
            return EQCurve()
        case .bass:
            return EQCurve(gains: [6, 4.5, 2.5, 1, 0, 0, 0, 0, 0, 0])
        case .lessBass:
            return EQCurve(gains: [-5, -3.5, -2, -0.5, 0, 0, 0, 0, 0, 0])
        case .treble:
            return EQCurve(gains: [0, 0, 0, 0, 0, 0.5, 2, 3.5, 4.5, 3])
        case .voice:
            return EQCurve(gains: [-3, -2, -1, 1, 2.5, 3.5, 3, 1.5, 0, -1])
        case .podcast:
            return EQCurve(gains: [-5, -3, -1, 0, 1.5, 3, 2.5, 1, -1, -3])
        case .night:
            return EQCurve(gains: [1.5, 1, 0, 0, 0, -0.5, -2, -3.5, -5, -6])
        case .smallSpeakers:
            return EQCurve(gains: [5, 3.5, 1.5, 0, 0, 0, 1,5, 2.5, 2, 0])
        }
    }
}

public enum BuiltinEQPreset: String, CaseIterable, Identifiable, Sendable {
    case flat
    case bass
    case lessBass
    case treble
    case voice
    case podcast
    case night
    case smallSpeakers

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .flat: return "Flach"
        case .bass: return "Bass"
        case .lessBass: return "Weniger Bass"
        case .treble: return "Höhen"
        case .voice: return "Stimme"
        case .podcast: return "Podcast"
        case .night: return "Nacht"
        case .smallSpeakers: return "Kleine Lautsprecher"
        }
    }
}

public struct UserEQPreset: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var curve: EQCurve

    public init(id: UUID = UUID(), name: String, curve: EQCurve) {
        self.id = id
        self.name = name
        self.curve = curve
    }
}

public enum LoudnessCompensation {
    /// Vereinfachte Lautheitskorrektur: bei leiser Stellung mehr Bass und etwas Höhen,
    /// angelehnt an die Form der Kurven gleicher Lautstärke. Bei voller Lautstärke ist sie wirkungslos.
    public static func shelves(volume: Float) -> [FilterSpec] {
        let quiet = max(0, min(1, 1 - volume))
        let bass = quiet * 8
        let treble = quiet * 3
        return [
            FilterSpec(kind: .lowShelf, frequency: 120, q: 0.71, gainDB: bass),
            FilterSpec(kind: .highShelf, frequency: 8_000, q: 0.71, gainDB: treble)
        ]
    }
}

public struct ParsedParametricEQ: Equatable, Sendable {
    public var preampDB: Float
    public var filters: [FilterSpec]

    public init(preampDB: Float, filters: [FilterSpec]) {
        self.preampDB = preampDB
        self.filters = filters
    }
}

public enum ParametricEQFile {
    public static func parse(_ text: String) -> ParsedParametricEQ {
        var preamp: Float = 0
        var filters: [FilterSpec] = []
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            if line.lowercased().hasPrefix("preamp:") {
                preamp = firstNumber(in: line) ?? preamp
                continue
            }
            guard line.lowercased().hasPrefix("filter"), filters.count < 10 else { continue }
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let body = parts[1].split(whereSeparator: \.isWhitespace).map(String.init)
            guard body.count >= 2 else { continue }
            let enabled = body[0].caseInsensitiveCompare("ON") == .orderedSame
            guard enabled else { continue }
            let code = body[1].uppercased()
            let kind: FilterSpec.Kind?
            switch code {
            case "PK", "PEQ": kind = .peaking
            case "LS", "LSC": kind = .lowShelf
            case "HS", "HSC": kind = .highShelf
            default: kind = nil
            }
            guard let kind else { continue }
            let frequency = labeledNumber("FC", in: body) ?? 1_000
            let gain = labeledNumber("GAIN", in: body) ?? 0
            let q = labeledNumber("Q", in: body) ?? 0.71
            filters.append(FilterSpec(kind: kind, frequency: frequency, q: q, gainDB: gain))
        }
        return ParsedParametricEQ(preampDB: preamp, filters: filters)
    }

    private static func labeledNumber(_ label: String, in tokens: [String]) -> Float? {
        guard let index = tokens.firstIndex(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) else {
            return nil
        }
        let next = tokens.index(after: index)
        guard next < tokens.endIndex else { return nil }
        return Float(tokens[next].replacingOccurrences(of: ",", with: "."))
    }

    private static func firstNumber(in line: String) -> Float? {
        var token = ""
        var started = false
        for character in line {
            if character == "-" || character == "+" || character.isNumber || character == "." || character == "," {
                token.append(character)
                started = true
            } else if started {
                break
            }
        }
        guard started else { return nil }
        return Float(token.replacingOccurrences(of: ",", with: "."))
    }
}
