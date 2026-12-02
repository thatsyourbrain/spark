// Generates Spark's reward sounds into Resources/Sounds (16-bit mono WAV, each under 0.5 s).
// Run from the project folder: swift scripts/make_sounds.swift
import Foundation

let rate = 44_100.0

struct Sound {
    var samples: [Double]
    init(seconds: Double) { samples = Array(repeating: 0, count: Int(seconds * rate)) }

    /// A plucked/bell tone: partials (frequency multiple, amplitude), exponential decay.
    mutating func tone(_ freq: Double, at start: Double, amp: Double, decay: Double,
                       partials: [(Double, Double)] = [(1, 1), (2, 0.3), (3, 0.1)], attack: Double = 0.004) {
        let s0 = Int(start * rate)
        for i in s0..<samples.count {
            let t = Double(i - s0) / rate
            let env = min(1, t / attack) * exp(-t / decay)
            if env < 0.0005 && t > attack { break }
            var v = 0.0
            for (m, a) in partials { v += a * sin(2 * .pi * freq * m * t) }
            samples[i] += amp * env * v
        }
    }

    /// A pitch sweep (the little "zip" of a neuron firing).
    mutating func chirp(from f0: Double, to f1: Double, at start: Double, length: Double, amp: Double) {
        let s0 = Int(start * rate), n = Int(length * rate)
        var phase = 0.0
        for k in 0..<n where s0 + k < samples.count {
            let u = Double(k) / Double(n)
            phase += 2 * .pi * (f0 + (f1 - f0) * u) / rate
            samples[s0 + k] += amp * sin(phase) * sin(.pi * u)
        }
    }

    /// A soft filtered-noise tick (the "fire" transient).
    mutating func tick(at start: Double, amp: Double, length: Double = 0.006) {
        var rng = SystemRandomNumberGenerator()
        let s0 = Int(start * rate), n = Int(length * rate)
        var last = 0.0
        for k in 0..<n where s0 + k < samples.count {
            let noise = Double.random(in: -1...1, using: &rng)
            last = last * 0.6 + noise * 0.4
            samples[s0 + k] += amp * last * (1 - Double(k) / Double(n))
        }
    }

    func write(_ name: String) throws {
        var out = samples
        let fade = Int(0.02 * rate)
        for k in 0..<fade { out[out.count - 1 - k] *= Double(k) / Double(fade) }
        let peak = out.map(abs).max() ?? 1
        let gain = 0.8 / max(peak, 0.0001)
        var data = Data()
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + out.count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(UInt32(out.count * 2))
        for v in out { u16(UInt16(bitPattern: Int16(max(-1, min(1, v * gain)) * 32_000))) }
        try data.write(to: URL(fileURLWithPath: "Resources/Sounds/\(name).wav"))
        print("wrote \(name).wav  \(String(format: "%.2f", Double(out.count) / rate)) s")
    }
}

let E6 = 1318.5, Gs6 = 1661.2, B6 = 1975.5, Cs7 = 2217.5, Fs6 = 1480.0, B5 = 987.8, A5 = 880.0
let bell: [(Double, Double)] = [(1, 1), (2.76, 0.35), (5.40, 0.12), (8.93, 0.04)]

// Normal start: a quick "zip" up into a bright pluck.
var spark = Sound(seconds: 0.32)
spark.tick(at: 0, amp: 0.35)
spark.chirp(from: 700, to: E6, at: 0, length: 0.03, amp: 0.25)
spark.tone(E6, at: 0.02, amp: 0.8, decay: 0.07)
try spark.write("spark")

// Surge: the pluck blooms into a rising major arpeggio with shimmer.
var surge = Sound(seconds: 0.45)
surge.tick(at: 0, amp: 0.4)
surge.chirp(from: 600, to: E6, at: 0, length: 0.03, amp: 0.3)
for (i, f) in [E6, Gs6, B6].enumerated() { surge.tone(f, at: 0.02 + Double(i) * 0.055, amp: 0.7, decay: 0.1) }
surge.tone(E6 * 2, at: 0.13, amp: 0.18, decay: 0.12, partials: [(1, 1)])
try surge.write("surge")

// Rare: a golden pentatonic run up into a bell.
var rare = Sound(seconds: 0.48)
rare.tick(at: 0, amp: 0.4)
for (i, f) in [E6, Fs6, Gs6, B6, Cs7].enumerated() { rare.tone(f, at: Double(i) * 0.04, amp: 0.5, decay: 0.07) }
rare.tone(E6, at: 0.2, amp: 0.9, decay: 0.16, partials: bell)
try rare.write("rare")

// Done: a soft, low, rounded "thock" with a warm tone. Smaller than the start on purpose.
var done = Sound(seconds: 0.3)
done.chirp(from: 520, to: 300, at: 0, length: 0.05, amp: 0.7)
done.tone(A5, at: 0.015, amp: 0.3, decay: 0.08, partials: [(1, 1), (2, 0.15)])
try done.write("done")

// Ignited: a gentle two-note chime.
var ignited = Sound(seconds: 0.42)
ignited.tone(B5, at: 0, amp: 0.6, decay: 0.12, partials: bell)
ignited.tone(E6, at: 0.11, amp: 0.7, decay: 0.15, partials: bell)
try ignited.write("ignited")
