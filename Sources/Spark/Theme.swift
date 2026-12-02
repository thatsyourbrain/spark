import SwiftUI

/// One color scheme for Spark. Every theme is dark; it swaps the light that plays across it.
struct ThemePalette: Identifiable, Equatable {
    let id: String
    let name: String
    let tagline: String
    /// Highlights and the primary action (Start, title, streak).
    let primary: Color
    let primarySoft: Color
    /// Secondary accents (in progress, counters, hints, cursor light).
    let accent: Color
    let accentSoft: Color
    /// A third tone for glows and confetti.
    let tertiary: Color
    /// Backgrounds.
    let ink: Color
    let inkDeep: Color
}

extension ThemePalette {
    static let all: [ThemePalette] = [.lavenderDusk, .aurora, .ember, .neonNoir]

    /// Spark's default look.
    static let standard = lavenderDusk

    /// Northern lights: mint highlights, violet accents, a deep teal night.
    static let aurora = ThemePalette(
        id: "aurora", name: "Aurora", tagline: "Mint & violet",
        primary: Color(red: 0.30, green: 0.88, blue: 0.68), primarySoft: Color(red: 0.62, green: 0.97, blue: 0.84),
        accent: Color(red: 0.70, green: 0.56, blue: 1.00), accentSoft: Color(red: 0.86, green: 0.80, blue: 1.00),
        tertiary: Color(red: 0.38, green: 0.74, blue: 1.00),
        ink: Color(red: 0.030, green: 0.070, blue: 0.075), inkDeep: Color(red: 0.008, green: 0.028, blue: 0.034))

    /// Golden hour by a fire: amber highlights, rose accents, warm black.
    static let ember = ThemePalette(
        id: "ember", name: "Ember", tagline: "Amber & rose",
        primary: Color(red: 1.00, green: 0.62, blue: 0.22), primarySoft: Color(red: 1.00, green: 0.80, blue: 0.48),
        accent: Color(red: 1.00, green: 0.44, blue: 0.62), accentSoft: Color(red: 1.00, green: 0.74, blue: 0.82),
        tertiary: Color(red: 0.96, green: 0.34, blue: 0.30),
        ink: Color(red: 0.078, green: 0.052, blue: 0.044), inkDeep: Color(red: 0.032, green: 0.018, blue: 0.014))

    /// Rain-slick city at night: electric cyan, hot pink, near-black purple.
    static let neonNoir = ThemePalette(
        id: "neon", name: "Neon Noir", tagline: "Cyan & hot pink",
        primary: Color(red: 0.16, green: 0.80, blue: 0.96), primarySoft: Color(red: 0.55, green: 0.93, blue: 1.00),
        accent: Color(red: 1.00, green: 0.36, blue: 0.74), accentSoft: Color(red: 1.00, green: 0.70, blue: 0.88),
        tertiary: Color(red: 0.62, green: 0.40, blue: 1.00),
        ink: Color(red: 0.050, green: 0.035, blue: 0.082), inkDeep: Color(red: 0.018, green: 0.010, blue: 0.036))

    /// Soft twilight: lavender highlights, peach accents, plum-black sky.
    static let lavenderDusk = ThemePalette(
        id: "lavender", name: "Lavender Dusk", tagline: "Lavender & peach · default",
        primary: Color(red: 0.68, green: 0.54, blue: 1.00), primarySoft: Color(red: 0.84, green: 0.76, blue: 1.00),
        accent: Color(red: 1.00, green: 0.72, blue: 0.56), accentSoft: Color(red: 1.00, green: 0.87, blue: 0.76),
        tertiary: Color(red: 0.98, green: 0.54, blue: 0.74),
        ink: Color(red: 0.062, green: 0.050, blue: 0.090), inkDeep: Color(red: 0.026, green: 0.018, blue: 0.042))
}

/// The active palette (follows Settings → Appearance).
@MainActor
enum Theme {
    static var current: ThemePalette {
        ThemePalette.all.first { $0.id == AppSettings.shared.themeID } ?? .standard
    }

    static var primary: Color { current.primary }
    static var primarySoft: Color { current.primarySoft }
    static var accent: Color { current.accent }
    static var accentSoft: Color { current.accentSoft }
    static var tertiary: Color { current.tertiary }
    static var ink: Color { current.ink }
    static var inkDeep: Color { current.inkDeep }

    /// Primary → soft, for titles and the main action.
    static var primaryGradient: LinearGradient {
        LinearGradient(colors: [primary, primarySoft], startPoint: .leading, endPoint: .trailing)
    }
    /// Primary → accent, for decorative touches.
    static var duoGradient: LinearGradient {
        LinearGradient(colors: [primary, accent], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Full-bleed background: deep ink, slow drifting light leaks, film grain, vignette.
/// Only the light leaks animate; they render on the GPU and pause when the window isn't active.
struct CinematicBackdrop: View {
    @Environment(\.appearsActive) private var active

    var body: some View {
        GeometryReader { geo in
            // Light sizes scale with the window, so the big board is as lit as the small panel.
            let span = max(geo.size.width, geo.size.height)
            ZStack {
                LinearGradient(colors: [Theme.ink, Theme.inkDeep], startPoint: .top, endPoint: .bottom)

                // Light leaks drifting slowly, like stage lights. Slow motion, so 24fps is plenty.
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !active)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    ZStack {
                        RadialGradient(colors: [Theme.primary.opacity(0.30), Theme.primary.opacity(0.08), .clear],
                                       center: UnitPoint(x: 0.85 + 0.10 * sin(t * 0.21), y: 0.02 + 0.06 * cos(t * 0.17)),
                                       startRadius: 0, endRadius: span * 0.75)
                        RadialGradient(colors: [Theme.accent.opacity(0.22), Theme.accent.opacity(0.06), .clear],
                                       center: UnitPoint(x: 0.08 + 0.10 * cos(t * 0.15), y: 0.95 + 0.05 * sin(t * 0.19)),
                                       startRadius: 0, endRadius: span * 0.8)
                        RadialGradient(colors: [Theme.tertiary.opacity(0.12), .clear],
                                       center: UnitPoint(x: 0.5 + 0.3 * sin(t * 0.09), y: 0.5),
                                       startRadius: 0, endRadius: span * 0.6)
                    }
                    .drawingGroup()
                }

                FilmGrain().opacity(0.07).blendMode(.overlay)

                // Vignette: keeps a little black at the edges for depth.
                RadialGradient(colors: [.clear, .black.opacity(0.4)], center: .center,
                               startRadius: span * 0.35, endRadius: span * 0.9)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Static noise: one small pre-rendered tile, repeated. Costs nothing per frame.
struct FilmGrain: View {
    var body: some View {
        Image(nsImage: Self.tile)
            .resizable(resizingMode: .tile)
    }

    private static let tile: NSImage = {
        let size = 160
        var rng = SeededRandom(seed: 0x5EED)
        var pixels = [UInt8](repeating: 0, count: size * size * 4)
        for i in 0..<(size * size) where rng.next() % 28 == 0 {
            let a = UInt8(rng.next() % 256)
            // Premultiplied white at alpha a.
            pixels[i * 4] = a; pixels[i * 4 + 1] = a; pixels[i * 4 + 2] = a; pixels[i * 4 + 3] = a
        }
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: size * 4, bitsPerPixel: 32)!
        _ = pixels.withUnsafeBytes { memcpy(rep.bitmapData!, $0.baseAddress!, size * size * 4) }
        let image = NSImage(size: NSSize(width: size / 2, height: size / 2))   // 2x for Retina
        image.addRepresentation(rep)
        return image
    }()
}

private struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
}
