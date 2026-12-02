import SwiftUI

// Playful, cursor-aware glass: elements lean toward the pointer, swell on hover,
// squish on press, and carry a specular highlight that follows the cursor.

struct JellyStyle {
    /// Max distance (pt) the element drifts toward the cursor.
    var magnet: CGFloat = 3
    /// Scale while hovered.
    var hoverScale: CGFloat = 1.05
    /// Squash & stretch while pressed.
    var squish = true
    /// Specular highlight strength (0 disables).
    var shine: Double = 0.28
    /// 3D tilt toward the cursor. Liquid Glass doesn't follow 3D transforms, so keep this
    /// off for anything drawn with `.glassEffect` or overlays drift away from the glass.
    var tilt = false

    static let button = JellyStyle()
    static let pill = JellyStyle(magnet: 2, hoverScale: 1.06)
    static let field = JellyStyle(magnet: 1.5, hoverScale: 1.012, squish: false, shine: 0.04)
    static let row = JellyStyle(magnet: 1.2, hoverScale: 1.012, squish: false, shine: 0.08)

    static var spring: Animation = .spring(response: 0.38, dampingFraction: 0.52)
}

struct Jelly<S: Shape>: ViewModifier {
    let shape: S
    let style: JellyStyle
    @ObservedObject private var settings = AppSettings.shared

    @State private var cursor: CGPoint?
    @State private var size: CGSize = .zero
    @State private var pressed = false

    private var hovering: Bool { cursor != nil }

    /// -1...1 position of the cursor relative to the element's center.
    private var pull: CGSize {
        guard let cursor, size.width > 0, size.height > 0 else { return .zero }
        let x = (cursor.x / size.width - 0.5) * 2
        let y = (cursor.y / size.height - 0.5) * 2
        return CGSize(width: max(-1, min(1, x)), height: max(-1, min(1, y)))
    }

    func body(content: Content) -> some View {
        if settings.playfulMotion && !settings.reduceMotion { jelly(content) } else { content }
    }

    private func jelly(_ content: Content) -> some View {
        let base: CGFloat = hovering ? style.hoverScale : 1
        return content
            .overlay { highlight }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let p): cursor = p
                case .ended: cursor = nil
                }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if style.squish && !pressed { pressed = true } }
                    .onEnded { _ in pressed = false },
                including: style.squish ? .all : .subviews
            )
            .scaleEffect(x: pressed ? base * 1.09 : base, y: pressed ? base * 0.9 : base)
            // Tilt very slightly toward the cursor, like the glass is being tugged.
            .rotation3DEffect(.degrees(style.tilt ? Double(pull.width) * 6 : 0), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
            .rotation3DEffect(.degrees(style.tilt ? Double(-pull.height) * 6 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.6)
            .offset(x: pull.width * style.magnet, y: pull.height * style.magnet)
            .animation(JellyStyle.spring, value: hovering)
            .animation(.spring(response: 0.22, dampingFraction: 0.45), value: pressed)
            .animation(.interactiveSpring(response: 0.3, dampingFraction: 0.7), value: pull)
    }

    @ViewBuilder
    private var highlight: some View {
        if let cursor, style.shine > 0, size.width > 0 {
            RadialGradient(
                colors: [.white.opacity(style.shine), .white.opacity(0)],
                center: UnitPoint(x: cursor.x / size.width, y: cursor.y / size.height),
                startRadius: 0,
                endRadius: max(size.width, size.height) * 0.9)
                .clipShape(shape)
                .blendMode(.plusLighter)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

extension View {
    func jelly<S: Shape>(_ shape: S, _ style: JellyStyle = .button) -> some View {
        modifier(Jelly(shape: shape, style: style))
    }
}

/// Siri-style flowing rainbow edge glow.
struct SiriGlow<S: InsettableShape>: View {
    let shape: S
    /// 0 = hidden, 1 = full intensity.
    var intensity: Double
    @Environment(\.appearsActive) private var active

    private var colors: [Color] { [
        Theme.primary, Theme.primarySoft, Theme.accentSoft, Theme.accent, Theme.tertiary, Theme.primary,
    ] }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: intensity == 0 || !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let gradient = AngularGradient(colors: colors, center: .center, angle: .degrees(t * 70))
            ZStack {
                shape.strokeBorder(gradient, lineWidth: 6).blur(radius: 9).opacity(0.75)
                shape.strokeBorder(gradient, lineWidth: 3).blur(radius: 2.5).opacity(0.8)
                shape.strokeBorder(gradient, lineWidth: 1.2)
            }
            // Render the blurred rings on the GPU (padding keeps the outer glow from being clipped).
            .padding(16)
            .drawingGroup()
            .padding(-16)
            // Gentle breathing (brightness only, so the ring never leaves the glass edge).
            .opacity(0.82 + 0.18 * sin(t * 2.4))
        }
        .opacity(intensity)
        .allowsHitTesting(false)
    }
}

/// A soft light that follows the cursor across the whole panel.
struct CursorLight: ViewModifier {
    @State private var cursor: CGPoint?

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geo in
                    if let cursor {
                        RadialGradient(colors: [Theme.accent.opacity(0.08), .clear],
                                       center: UnitPoint(x: cursor.x / max(geo.size.width, 1),
                                                         y: cursor.y / max(geo.size.height, 1)),
                                       startRadius: 0, endRadius: 220)
                            .transition(.opacity)
                            .allowsHitTesting(false)
                    }
                }
                .animation(.easeOut(duration: 0.25), value: cursor == nil)
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): cursor = p
                case .ended: cursor = nil
                }
            }
    }
}

extension View {
    func cursorLight() -> some View { modifier(CursorLight()) }
}
