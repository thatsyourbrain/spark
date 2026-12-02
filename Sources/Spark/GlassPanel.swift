import AppKit
import SwiftUI

/// Open/closed state for the floating glass panel (drives the bounce in/out).
@MainActor
final class PanelState: ObservableObject {
    @Published var isOpen = false
}

/// Borderless, transparent window that hosts the Liquid Glass card under the menu bar.
final class GlassPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false            // the SwiftUI card draws its own soft shadow
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isMovable = false
        hidesOnDeactivate = false
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The card: dark cinematic backdrop inside real Liquid Glass, with a lit, cursor-reactive rim.
struct GlassPanelRoot: View {
    @ObservedObject var state: PanelState
    @ObservedObject private var settings = AppSettings.shared
    let store: TaskStore
    let focus: PopoverFocus
    let onClose: @MainActor () -> Void
    let onExpand: @MainActor (Bool) -> Void
    let onSize: (CGSize) -> Void

    /// Room around the card for the shadow and the bounce.
    static let margins = EdgeInsets(top: 8, leading: 30, bottom: 46, trailing: 30)
    static let cornerRadius: CGFloat = 28

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous) }

    var body: some View {
        ContentView(store: store, focus: focus, onClose: onClose, onExpand: onExpand)
            .id(settings.themeID)   // redraw everything in the new colors
            // Slightly see-through so the glass refraction reads at the edges.
            .background { CinematicBackdrop().opacity(0.8) }
            .clipShape(shape)
            .glassEffect(.regular.tint(Theme.ink.opacity(0.35)), in: shape)
            // Tracks the cursor in its own small view, so moving the mouse only redraws the rim.
            .modifier(LiquidRimHover(shape: shape))
            .onGeometryChange(for: CGSize.self) { $0.size } action: { onSize($0) }
            .background { CardShadow(shape: shape) }
            // Siri-style drop: overshoots, then settles. (Transform + fade only: cheap to animate.)
            .scaleEffect(x: state.isOpen ? 1 : 0.9, y: state.isOpen ? 1 : 0.8, anchor: .top)
            .offset(y: state.isOpen ? 0 : -16)
            .opacity(state.isOpen ? 1 : 0)
            .padding(Self.margins)
            .fixedSize()
            // Keep the card pinned to the top while the window catches up with a size change,
            // so it never jumps when content grows or shrinks.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .preferredColorScheme(.dark)
    }
}

/// An even, soft shadow around a see-through card.
///
/// It's cast by a solid copy of the card's shape (so it doesn't get lighter or darker with what's
/// behind the glass), then cut out where the card is, so none of it shows through the glass.
/// Three layers: a crisp contact edge, a key shadow and a wide, faint ambient one. Each is sized
/// to fade out fully inside the window's margins, so it never ends in a hard line.
struct CardShadow<S: Shape>: View {
    let shape: S

    /// (opacity, blur radius, downward offset)
    static var layers: [(Double, CGFloat, CGFloat)] { [(0.22, 1.5, 1), (0.30, 6, 6), (0.20, 12, 12)] }

    var body: some View {
        ZStack {
            ForEach(Self.layers.indices, id: \.self) { i in
                let (opacity, radius, y) = Self.layers[i]
                shape.fill(.black).shadow(color: .black.opacity(opacity), radius: radius, y: y)
            }
        }
        .compositingGroup()
        .mask {
            ZStack {
                Rectangle().padding(-120)
                shape.fill(.black).blendMode(.destinationOut)
            }
            .compositingGroup()
        }
        .allowsHitTesting(false)
    }
}

/// The glass edge: specular rim, inner thickness glow, coral refraction, and a cursor-following highlight.
struct LiquidRim<S: InsettableShape>: View {
    let shape: S
    let cursor: CGPoint?
    let size: CGSize

    var body: some View {
        ZStack {
            // The fixed parts don't depend on the cursor, so SwiftUI skips redrawing them on mouse moves.
            StaticRim(shape: shape)

            // The edge catches light near the cursor.
            if let cursor, size.width > 0 {
                let gradient = RadialGradient(
                    colors: [.white.opacity(0.95), Theme.accentSoft.opacity(0.4), .clear],
                    center: UnitPoint(x: cursor.x / size.width, y: cursor.y / size.height),
                    startRadius: 0, endRadius: 150)
                shape.strokeBorder(gradient, lineWidth: 1.5)
                shape.strokeBorder(gradient, lineWidth: 6)
                    .blur(radius: 5)
                    .opacity(0.45)
                    .clipShape(shape)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Specular rim, inner thickness glow and warm top light.
private struct StaticRim<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        ZStack {
            // Specular rim — bright where the "light" hits (top-left), cool blue on the far edge.
            shape.strokeBorder(
                LinearGradient(stops: [
                    .init(color: .white.opacity(0.6), location: 0),
                    .init(color: .white.opacity(0.12), location: 0.35),
                    .init(color: .white.opacity(0.04), location: 0.6),
                    .init(color: Theme.accent.opacity(0.35), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1)

            // Thickness: a soft inner glow just inside the edge.
            shape.strokeBorder(.white.opacity(0.09), lineWidth: 8)
                .blur(radius: 7)
                .clipShape(shape)

            // Warm coral light bleeding in along the top edge.
            shape.strokeBorder(
                LinearGradient(colors: [Theme.primary.opacity(0.45), .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.35)),
                lineWidth: 2.5)
                .blur(radius: 2.5)
                .clipShape(shape)

        }
        .drawingGroup()
    }
}

/// Draws the liquid rim and keeps the cursor highlight to itself.
struct LiquidRimHover<S: InsettableShape>: ViewModifier {
    let shape: S
    @State private var cursor: CGPoint?
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .overlay {
                LiquidRim(shape: shape, cursor: cursor, size: size)
                    .animation(.interactiveSpring(response: 0.25, dampingFraction: 0.8), value: cursor)
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onContinuousHover { phase in
                switch phase {
                case .active(let p): cursor = p
                case .ended: cursor = nil
                }
            }
    }
}
