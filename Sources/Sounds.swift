import AVFoundation

/// Small 8-bit style effects, generated in code when the app starts.
enum Sound: String, CaseIterable {
    case meow, chirp, sadMeow, yawn, purr, step, yarn, land, crunch

    /// Quiet by design: the cat is around all day.
    var volume: Float {
        switch self {
        case .step: return 0.05
        case .yarn: return 0.1
        case .purr: return 0.3
        case .land: return 0.2
        case .crunch: return 0.16
        default: return 0.28
        }
    }

    static let rate = 22050.0

    func samples() -> [Double] {
        /// A pulse wave gliding through pitch points (time from 0 to 1, hertz).
        func voice(_ seconds: Double, _ pitch: [(Double, Double)], duty: Double = 0.3, vibrato: Double = 0, trill: Double = 0) -> [Double] {
            var phase = 0.0
            let count = Int(seconds * Self.rate)
            return (0..<count).map { i in
                let t = Double(i) / Double(count), time = Double(i) / Self.rate
                let next = pitch.firstIndex { $0.0 >= t } ?? pitch.count - 1
                let a = pitch[max(next - 1, 0)], b = pitch[next]
                let mixAmount = b.0 > a.0 ? (t - a.0) / (b.0 - a.0) : 0
                var hertz = a.1 + (b.1 - a.1) * mixAmount
                hertz *= 1 + vibrato * sin(time * 2 * .pi * 7)
                // Pitch moves in small steps, as on an old sound chip.
                hertz = pow(2, (log2(hertz) * 24).rounded() / 24)
                phase += hertz / Self.rate
                phase -= phase.rounded(.down)
                // The mouth opens and closes, which turns a beep into a "me-ow".
                let mouth = duty + 0.2 * sin(t * .pi)
                let pulse = (phase < mouth ? 1.0 : -1.0) * 0.6 + (1 - 4 * abs(phase - 0.5)) * 0.4
                let envelope = min(t / 0.08, 1) * min((1 - t) / 0.3, 1)
                let flutter = trill > 0 ? 0.55 + 0.45 * sin(time * 2 * .pi * trill) : 1
                return pulse * envelope * flutter
            }
        }
        var noise: UInt16 = 0xACE1
        func hiss() -> Double {   // shift-register noise, like a game console
            let bit = (noise ^ noise >> 2 ^ noise >> 3 ^ noise >> 5) & 1
            noise = noise >> 1 | bit << 15
            return noise & 1 == 1 ? 1 : -1
        }
        func thump(_ seconds: Double, from: Double, to: Double, noise amount: Double) -> [Double] {
            var phase = 0.0
            let count = Int(seconds * Self.rate)
            return (0..<count).map { i in
                let t = Double(i) / Double(count)
                phase += (from + (to - from) * t) / Self.rate
                return ((sin(phase * 2 * .pi) > 0 ? 1 : -1) * (1 - amount) + hiss() * amount) * pow(1 - t, 2)
            }
        }
        let raw: [Double]
        switch self {
        case .meow: raw = voice(0.55, [(0, 480), (0.25, 820), (0.5, 760), (1, 430)], vibrato: 0.015)
        case .chirp: raw = voice(0.24, [(0, 420), (0.5, 620), (1, 980)], trill: 28)
        case .sadMeow: raw = voice(0.8, [(0, 520), (0.2, 600), (1, 280)], vibrato: 0.03)
        case .yawn: raw = voice(1.0, [(0, 380), (0.35, 640), (1, 210)], duty: 0.4, vibrato: 0.01)
        case .purr:
            let count = Int(2.2 * Self.rate)
            var low = 0.0
            raw = (0..<count).map { i in
                let time = Double(i) / Self.rate, t = Double(i) / Double(count)
                low += (hiss() - low) * 0.12
                let motor = pow(0.5 + 0.5 * sin(time * 2 * .pi * 25), 2)
                let breath = 0.65 + 0.35 * sin(time * 2 * .pi * 0.9)
                return (low * 1.6 + 0.35 * sin(time * 2 * .pi * 75)) * motor * breath * min(t / 0.1, 1) * min((1 - t) / 0.2, 1)
            }
        case .step: raw = thump(0.035, from: 260, to: 120, noise: 0.5)
        case .yarn: raw = thump(0.07, from: 700, to: 1100, noise: 0.05)
        case .land: raw = thump(0.14, from: 200, to: 60, noise: 0.3)
        case .crunch: raw = thump(0.06, from: 500, to: 200, noise: 0.8) + thump(0.09, from: 340, to: 120, noise: 0.85)
        }
        let peak = raw.map(abs).max() ?? 1
        return raw.map { ($0 / max(peak, 0.001) * 31).rounded() / 31 }   // about 6 bits, for the crunch
    }

    /// A 16-bit mono WAV file.
    func wav() -> Data {
        let pcm = samples().map { Int16($0 * 30000) }
        var data = Data()
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: "RIFF".utf8); put(UInt32(36 + pcm.count * 2))
        data.append(contentsOf: "WAVEfmt ".utf8); put(UInt32(16)); put(UInt16(1)); put(UInt16(1))
        put(UInt32(Self.rate)); put(UInt32(Self.rate) * 2); put(UInt16(2)); put(UInt16(16))
        data.append(contentsOf: "data".utf8); put(UInt32(pcm.count * 2))
        pcm.forEach { put($0) }
        return data
    }
}

final class SoundBox {
    var isOn = UserDefaults.standard.object(forKey: "sound") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "sound")
            if !isOn { players.values.forEach { $0.stop() } }
        }
    }
    var isMuted = false   // for tests, not saved
    private var players: [Sound: AVAudioPlayer] = [:]

    init() {
        for sound in Sound.allCases {
            guard let player = try? AVAudioPlayer(data: sound.wav()) else { continue }
            player.volume = sound.volume
            players[sound] = player
        }
    }

    func play(_ sound: Sound) {
        guard isOn, !isMuted, let player = players[sound] else { return }
        player.currentTime = 0
        player.play()
    }
}
