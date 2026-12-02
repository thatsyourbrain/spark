import AppKit
import SwiftUI

/// Everything that makes starting feel good. Swap sounds/animations here.
enum RewardEffects {
    /// Any name from /System/Library/Sounds (Glass, Hero, Pop, Purr, Tink, Funk…).
    static var startSoundName = "Glass"
    static var startSoundVolume: Float = 0.6
    static var soundEnabled = true

    static func playStartSound(force: Bool = false) {
        guard soundEnabled || force else { return }
        guard let sound = NSSound(named: NSSound.Name(startSoundName))?.copy() as? NSSound else { return }
        sound.volume = startSoundVolume
        sound.play()
    }

    @MainActor static var burstColors: [Color] { [Theme.primary, Theme.primarySoft, Theme.accent, Theme.accentSoft, Theme.tertiary, .white] }
    static var burstAnimation: Animation = .spring(response: 0.5, dampingFraction: 0.55)
    static var popAnimation: Animation = .spring(response: 0.3, dampingFraction: 0.45)
}

/// A radial confetti-like burst that fires every time `trigger` changes.
struct BurstView: View {
    let trigger: Int
    var particleCount = 14
    var radius: CGFloat = 34

    @State private var progress: CGFloat = 0
    @State private var opacity: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .stroke(RewardEffects.burstColors[1].opacity(0.55), lineWidth: 2)
                .frame(width: 24, height: 24)
                .scaleEffect(0.4 + progress * 1.8)
                .opacity(opacity * 0.8)

            ForEach(0..<particleCount, id: \.self) { i in
                let angle = Double(i) / Double(particleCount) * 2 * .pi + (i.isMultiple(of: 2) ? 0 : 0.2)
                let distance = radius * (i.isMultiple(of: 2) ? 1 : 0.68)
                let size: CGFloat = i.isMultiple(of: 3) ? 7 : 5
                Group {
                    if i.isMultiple(of: 3) {
                        Image(systemName: "sparkle")
                            .font(.system(size: size + 3, weight: .bold))
                            .foregroundStyle(RewardEffects.burstColors[i % RewardEffects.burstColors.count])
                    } else {
                        Circle()
                            .fill(RewardEffects.burstColors[i % RewardEffects.burstColors.count])
                            .frame(width: size, height: size)
                    }
                }
                .scaleEffect(1.2 - progress * 0.6)
                .offset(x: cos(angle) * distance * progress, y: sin(angle) * distance * progress)
                .opacity(opacity)
            }
        }
        .frame(width: 1, height: 1)
        .allowsHitTesting(false)
        .onChange(of: trigger) { fire() }
    }

    private func fire() {
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            progress = 0
            opacity = 1
        }
        DispatchQueue.main.async {
            withAnimation(RewardEffects.burstAnimation) { progress = 1 }
            withAnimation(.easeOut(duration: 0.55).delay(0.18)) { opacity = 0 }
        }
    }
}

/// Scales content up briefly whenever `trigger` changes.
struct PopEffect: ViewModifier {
    let trigger: Int
    @State private var popped = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(popped ? 1.3 : 1)
            .animation(RewardEffects.popAnimation, value: popped)
            .onChange(of: trigger) {
                popped = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { popped = false }
            }
    }
}

extension View {
    func pop(on trigger: Int) -> some View { modifier(PopEffect(trigger: trigger)) }
}
