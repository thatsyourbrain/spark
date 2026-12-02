import AVFoundation
import SwiftUI

/// Spark's reward sounds, loaded from Resources/Sounds (swap the .wav files to change them).
///
/// Momentum raises the pitch by resampling the sound in memory, so no audio engine has to stay
/// running between plays (an idle engine keeps the audio hardware awake and costs energy).
@MainActor
enum RewardSounds {
    enum Kind: String, CaseIterable {
        case spark, surge, rare, done, ignited
    }

    static var enabled = true
    static var volume: Float = 0.6

    private struct Clip {
        let sampleRate: Double
        let samples: [Float]
    }

    private static var clips: [Kind: Clip] = [:]
    private static var players: [String: AVAudioPlayer] = [:]
    private static var extraVoices: [AVAudioPlayer] = []

    /// Decodes every sound and readies the common ones so the first play is instant.
    static func preload() {
        for kind in Kind.allCases { _ = player(kind, step: 0) }
    }

    static func playStart(_ reward: StartReward) {
        let kind: Kind = switch reward.tier {
        case .normal: .spark
        case .surge: .surge
        case .rare: .rare
        }
        play(kind, step: reward.momentumStep)
    }

    /// `step` raises the pitch along the momentum scale.
    /// Every sound played, in order (read by the self-test).
    private(set) static var played: [Kind] = []

    static func play(_ kind: Kind, step: Int = 0, force: Bool = false) {
        guard enabled || force, let player = player(kind, step: step) else { return }
        played.append(kind)
        var voice = player
        // If the same sound is still ringing, layer a fresh copy instead of cutting it off.
        if player.isPlaying, let data = player.data, let copy = try? AVAudioPlayer(data: data) {
            voice = copy
            extraVoices.removeAll { !$0.isPlaying }
            extraVoices.append(copy)
        }
        voice.volume = volume
        voice.currentTime = 0
        voice.play()
    }

    /// Length of a sound in seconds (nil if it's missing).
    static func duration(_ kind: Kind) -> TimeInterval? {
        guard let clip = clip(kind) else { return nil }
        return Double(clip.samples.count) / clip.sampleRate
    }

    /// Whether a sound is ready at a given momentum step (used by the self-test).
    static func isReady(_ kind: Kind, step: Int) -> Bool { player(kind, step: step) != nil }

    // MARK: Internals

    private static func clip(_ kind: Kind) -> Clip? {
        if let clip = clips[kind] { return clip }
        let clip = load(kind)
        clips[kind] = clip
        return clip
    }

    private static func player(_ kind: Kind, step: Int) -> AVAudioPlayer? {
        let key = "\(kind.rawValue)-\(step)"
        if let player = players[key] { return player }
        guard let clip = clip(kind) else { return nil }
        let samples = resample(clip.samples, semitones: RewardEngine.semitones(forStep: step))
        guard let player = try? AVAudioPlayer(data: wav(samples, rate: clip.sampleRate)) else { return nil }
        player.prepareToPlay()
        players[key] = player
        return player
    }

    private static func load(_ kind: Kind) -> Clip? {
        guard let url = Bundle.main.url(forResource: kind.rawValue, withExtension: "wav", subdirectory: "Sounds"),
              let file = try? AVAudioFile(forReading: url),
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                            frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: buffer)) != nil,
              let channel = buffer.floatChannelData?[0]
        else { return nil }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        return Clip(sampleRate: file.processingFormat.sampleRate, samples: samples)
    }

    /// Plays the clip faster to raise its pitch (it gets a touch shorter, like a real instrument).
    private static func resample(_ input: [Float], semitones: Double) -> [Float] {
        guard semitones != 0, input.count > 1 else { return input }
        let ratio = pow(2, semitones / 12)
        let count = Int(Double(input.count) / ratio)
        var output = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let position = Double(i) * ratio
            let index = Int(position)
            let fraction = Float(position - Double(index))
            let a = input[min(index, input.count - 1)]
            let b = input[min(index + 1, input.count - 1)]
            output[i] = a + (b - a) * fraction
        }
        return output
    }

    private static func wav(_ samples: [Float], rate: Double) -> Data {
        var data = Data(capacity: 44 + samples.count * 2)
        func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + samples.count * 2))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
        u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
        data.append(contentsOf: Array("data".utf8)); u32(UInt32(samples.count * 2))
        for s in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32_000))) }
        return data
    }
}

/// Scales content up briefly whenever `trigger` changes.
struct PopEffect: ViewModifier {
    let trigger: Int
    @State private var popped = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(popped ? 1.3 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.45), value: popped)
            .onChange(of: trigger) {
                popped = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { popped = false }
            }
    }
}

extension View {
    func pop(on trigger: Int) -> some View { modifier(PopEffect(trigger: trigger)) }
}
