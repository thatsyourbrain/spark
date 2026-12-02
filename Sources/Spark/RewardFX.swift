import SwiftUI

extension Theme {
    /// The golden spark of the logo.
    static let gold = Color(red: 1.0, green: 0.80, blue: 0.40)
    static let goldDeep = Color(red: 1.0, green: 0.60, blue: 0.22)
}

private func easeOut(_ t: Double) -> Double { 1 - pow(1 - min(max(t, 0), 1), 3) }
private func easeIn(_ t: Double) -> Double { pow(min(max(t, 0), 1), 2) }

/// A four-point sparkle, like the logo's.
private func sparklePath(center: CGPoint, radius: CGFloat) -> Path {
    var path = Path()
    let r = radius, w = radius * 0.28
    path.move(to: CGPoint(x: center.x, y: center.y - r))
    path.addQuadCurve(to: CGPoint(x: center.x + r, y: center.y), control: CGPoint(x: center.x + w, y: center.y - w))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y + r), control: CGPoint(x: center.x + w, y: center.y + w))
    path.addQuadCurve(to: CGPoint(x: center.x - r, y: center.y), control: CGPoint(x: center.x - w, y: center.y + w))
    path.addQuadCurve(to: CGPoint(x: center.x, y: center.y - r), control: CGPoint(x: center.x - w, y: center.y - w))
    return path
}

// MARK: - Window-wide effects

/// Effects that travel across a window: finished tasks flying into the brain meter, and the
/// rare-spark flare. Each window owns one and shares it through the environment.
@MainActor @Observable
final class FXCenter {
    nonisolated static let space = "sparkFX"

    struct Particle {
        let from: CGPoint
        let to: CGPoint
        let control: CGPoint
        let color: Color
        let delay: Double
        let size: CGFloat
    }

    struct Flight {
        let born: Date
        let particles: [Particle]
    }

    struct Flare {
        let born: Date
        let y: CGFloat
        let x: CGFloat
    }

    private(set) var flights: [Flight] = []
    private(set) var flare: Flare?
    /// Bumps when particles land in the meter.
    private(set) var meterPulse = 0
    @ObservationIgnored var meterFrame: CGRect = .null

    var isActive: Bool { !flights.isEmpty || flare != nil }
    private var reduceMotion: Bool { AppSettings.shared.reduceMotion }

    /// A finished task breaks into particles that fly into the brain meter.
    func dissolve(_ rect: CGRect, color: Color) {
        let travel = 0.62
        guard !reduceMotion, !rect.isNull, !meterFrame.isNull, rect.width > 0 else {
            meterPulse &+= 1
            return
        }
        let target = CGPoint(x: meterFrame.midX, y: meterFrame.midY)
        let colors = [color, color, Theme.gold, .white, Theme.primary]
        let particles = (0..<16).map { i -> Particle in
            let from = CGPoint(x: rect.minX + .random(in: 0.08...0.92) * rect.width,
                               y: rect.minY + .random(in: 0.2...0.8) * rect.height)
            let control = CGPoint(x: (from.x + target.x) / 2 + .random(in: -60...60),
                                  y: min(from.y, target.y) - .random(in: 20...70))
            return Particle(from: from, to: target, control: control, color: colors[i % colors.count],
                            delay: Double(i) * 0.012, size: .random(in: 2.5...5))
        }
        let flight = Flight(born: Date(), particles: particles)
        flights.append(flight)
        DispatchQueue.main.asyncAfter(deadline: .now() + travel) { self.meterPulse &+= 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + travel + 0.25) {
            self.flights.removeAll { $0.born == flight.born }
        }
    }

    /// A golden flare the full width of the window, centered on the row that earned it.
    func flare(at rect: CGRect) {
        let flare = Flare(born: Date(), y: rect.isNull ? 120 : rect.midY, x: rect.isNull ? 180 : rect.midX)
        self.flare = flare
        DispatchQueue.main.asyncAfter(deadline: .now() + RewardEngine.config.effectDuration) {
            if self.flare?.born == flare.born { self.flare = nil }
        }
    }
}

/// Draws an `FXCenter`'s effects. Lay it over the view that defines `FXCenter.space`.
struct FXLayer: View {
    let fx: FXCenter

    var body: some View {
        TimelineView(.animation(paused: !fx.isActive)) { timeline in
            Canvas { context, size in
                let now = timeline.date
                if let flare = fx.flare { drawFlare(flare, now: now, in: &context, size: size) }
                for flight in fx.flights { drawFlight(flight, now: now, in: &context) }
            }
        }
        .allowsHitTesting(false)
    }

    private func drawFlight(_ flight: FXCenter.Flight, now: Date, in context: inout GraphicsContext) {
        let t = now.timeIntervalSince(flight.born)
        for p in flight.particles {
            let u = easeIn((t - p.delay) / 0.6)
            guard u > 0, u < 1 else { continue }
            let a = 1 - u, b = u
            let point = CGPoint(x: a * a * p.from.x + 2 * a * b * p.control.x + b * b * p.to.x,
                                y: a * a * p.from.y + 2 * a * b * p.control.y + b * b * p.to.y)
            let size = p.size * (1 - 0.55 * u)
            var glow = context
            glow.addFilter(.blur(radius: 3))
            glow.fill(Path(ellipseIn: CGRect(x: point.x - size, y: point.y - size, width: size * 2, height: size * 2)),
                      with: .color(p.color.opacity(0.6)))
            context.fill(Path(ellipseIn: CGRect(x: point.x - size / 2, y: point.y - size / 2, width: size, height: size)),
                         with: .color(p.color))
        }
    }

    private func drawFlare(_ flare: FXCenter.Flare, now: Date, in context: inout GraphicsContext, size: CGSize) {
        let t = now.timeIntervalSince(flare.born)
        let duration = RewardEngine.config.effectDuration
        guard t < duration else { return }
        let reduce = AppSettings.shared.reduceMotion
        let grow = reduce ? 1 : easeOut(t / 0.3)
        let fade = t < 0.45 ? min(1, t / 0.08) : max(0, 1 - (t - 0.45) / (duration - 0.45))
        let width = size.width * grow
        let x0 = flare.x - width / 2 - (flare.x - size.width / 2) * grow

        // Soft golden wash, then a bright beam with a white-hot core.
        var wash = context
        wash.addFilter(.blur(radius: 26))
        wash.fill(Path(ellipseIn: CGRect(x: x0, y: flare.y - 34, width: width, height: 68)),
                  with: .color(Theme.gold.opacity(0.35 * fade)))
        var beam = context
        beam.addFilter(.blur(radius: 6))
        beam.fill(Path(roundedRect: CGRect(x: x0, y: flare.y - 5, width: width, height: 10), cornerRadius: 5),
                  with: .color(Theme.gold.opacity(0.9 * fade)))
        context.fill(Path(roundedRect: CGRect(x: x0 + width * 0.08, y: flare.y - 1, width: width * 0.84, height: 2),
                          cornerRadius: 1),
                     with: .linearGradient(Gradient(colors: [.clear, .white.opacity(fade), .clear]),
                                           startPoint: CGPoint(x: x0, y: flare.y),
                                           endPoint: CGPoint(x: x0 + width, y: flare.y)))
        guard !reduce else { return }
        // Sparkles drifting off the beam.
        for i in 0..<12 {
            let along = (Double(i) + 0.5) / 12
            let drift = easeOut(t / duration) * (i.isMultiple(of: 2) ? -22 : 22) * (0.5 + Double(i % 3) * 0.3)
            let center = CGPoint(x: x0 + width * along, y: flare.y + drift)
            context.fill(sparklePath(center: center, radius: 3 + CGFloat(i % 3) * 1.5),
                         with: .color((i.isMultiple(of: 3) ? Color.white : Theme.gold).opacity(fade)))
        }
    }
}

// MARK: - Row effects

struct FireEvent: Equatable {
    var tier: RewardTier
    var token: Int
}

/// The Start reward on a task row: the row's dot is a neuron, a pulse runs down its axon to the
/// Start button, and it bursts into a golden spark. Bigger for a Surge, biggest for a Rare spark.
struct NeuronFire: View {
    let event: FireEvent?
    let tint: Color

    @State private var began: Date?
    private let margin: CGFloat = 70

    var body: some View {
        TimelineView(.animation(paused: began == nil)) { timeline in
            Canvas { context, size in
                guard let began, let event else { return }
                draw(event.tier, t: timeline.date.timeIntervalSince(began), in: &context, size: size)
            }
        }
        .padding(-margin)
        .allowsHitTesting(false)
        .onChange(of: event) {
            let start = Date()
            began = start
            DispatchQueue.main.asyncAfter(deadline: .now() + RewardEngine.config.effectDuration) {
                if began == start { began = nil }
            }
        }
    }

    private func draw(_ tier: RewardTier, t: Double, in context: inout GraphicsContext, size: CGSize) {
        // Row geometry: the check circle (soma) sits 10 + 9.5 pt in; the Start button ~24 pt from the end.
        let soma = CGPoint(x: margin + 19.5, y: size.height / 2)
        let terminal = CGPoint(x: size.width - margin - 24, y: size.height / 2)
        let travel = 0.24
        let reduce = AppSettings.shared.reduceMotion

        if !reduce && t < travel + 0.15 {
            // Soma lights up and the axon glows as the pulse runs along it.
            let lit = 1 - easeIn((t - travel) / 0.15)
            var glow = context
            glow.addFilter(.blur(radius: 5))
            glow.fill(Path(ellipseIn: CGRect(x: soma.x - 12, y: soma.y - 12, width: 24, height: 24)),
                      with: .color(tint.opacity(0.7 * lit)))
            var axon = Path()
            axon.move(to: soma)
            axon.addLine(to: terminal)
            context.stroke(axon, with: .linearGradient(Gradient(colors: [tint.opacity(0.5 * lit), Theme.gold.opacity(0.7 * lit)]),
                                                       startPoint: soma, endPoint: terminal),
                           style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 3]))
            let u = easeIn(t / travel)
            if u < 1 {
                let p = CGPoint(x: soma.x + (terminal.x - soma.x) * u, y: soma.y)
                glow.fill(Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14)),
                          with: .color(Theme.gold.opacity(0.9)))
                context.fill(Path(ellipseIn: CGRect(x: p.x - 2.5, y: p.y - 2.5, width: 5, height: 5)), with: .color(.white))
            }
        }

        let burstStart = reduce ? 0 : travel
        let bt = t - burstStart
        guard bt > 0 else { return }
        let length = RewardEngine.config.effectDuration - burstStart
        let u = easeOut(bt / (length * 0.75))
        let fade = max(0, 1 - bt / length)
        let (count, radius): (Int, CGFloat) = switch tier {
        case .normal: (12, 30)
        case .surge: (22, 46)
        case .rare: (32, 62)
        }

        // Flash and shock ring at the terminal.
        var glow = context
        glow.addFilter(.blur(radius: 8))
        let flash = CGFloat(18 + 14 * (tier == .normal ? 0 : 1)) * CGFloat(1 - u * 0.5)
        glow.fill(Path(ellipseIn: CGRect(x: terminal.x - flash, y: terminal.y - flash, width: flash * 2, height: flash * 2)),
                  with: .color(Theme.gold.opacity(0.75 * fade)))
        guard !reduce else { return }
        let ring = 6 + radius * 1.1 * CGFloat(u)
        context.stroke(Path(ellipseIn: CGRect(x: terminal.x - ring, y: terminal.y - ring, width: ring * 2, height: ring * 2)),
                       with: .color(Theme.gold.opacity(0.5 * fade)), lineWidth: tier == .normal ? 1.5 : 2.5)
        if tier != .normal {
            let ring2 = 4 + radius * 0.7 * CGFloat(easeOut(bt / (length * 0.55)))
            context.stroke(Path(ellipseIn: CGRect(x: terminal.x - ring2, y: terminal.y - ring2, width: ring2 * 2, height: ring2 * 2)),
                           with: .color(tint.opacity(0.45 * fade)), lineWidth: 1.5)
        }

        // Particles: mostly gold, with the task's color and white mixed in.
        let colors = [Theme.gold, Theme.gold, Theme.goldDeep, .white, tint]
        for i in 0..<count {
            let angle = Double(i) / Double(count) * 2 * .pi + Double(i % 3) * 0.17
            let reach = radius * (i.isMultiple(of: 2) ? 1 : 0.66)
            let p = CGPoint(x: terminal.x + CGFloat(cos(angle)) * reach * CGFloat(u),
                            y: terminal.y + CGFloat(sin(angle)) * reach * CGFloat(u))
            let color = colors[i % colors.count].opacity(fade)
            if i.isMultiple(of: 3) {
                context.fill(sparklePath(center: p, radius: CGFloat(4.5 - 2 * u)), with: .color(color))
            } else {
                let s = CGFloat(3.6 - 1.6 * u)
                context.fill(Path(ellipseIn: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)), with: .color(color))
            }
        }
    }
}

/// After Start, a ring fills over two minutes; then the task is "Ignited".
struct IgnitionRing: View {
    let startedAt: Date
    let tint: Color

    var body: some View {
        let duration = RewardEngine.config.ignitionDuration
        if Date().timeIntervalSince(startedAt) < duration {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                ring(progress: min(1, timeline.date.timeIntervalSince(startedAt) / duration))
            }
        } else {
            ring(progress: 1)
        }
    }

    private func ring(progress: Double) -> some View {
        let ignited = progress >= 1
        return ZStack {
            Circle().stroke(tint.opacity(0.18), lineWidth: 2.5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(AngularGradient(colors: [Theme.accent, Theme.gold], center: .center),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.linear(duration: 1), value: progress)
            Image(systemName: ignited ? "flame.fill" : "figure.run")
                .font(.system(size: ignited ? 11 : 10, weight: .semibold))
                .foregroundStyle(ignited ? AnyShapeStyle(LinearGradient(colors: [Theme.gold, Theme.goldDeep],
                                                                       startPoint: .top, endPoint: .bottom))
                                         : AnyShapeStyle(Theme.accent))
                .contentTransition(.symbolEffect(.replace))
        }
        .frame(width: 24, height: 24)
        .shadow(color: ignited ? Theme.gold.opacity(0.6) : .clear, radius: 6)
        .help(ignited ? "Ignited: you kept going for two minutes." : "Igniting… keep going for two minutes.")
    }
}

// MARK: - Brain meter

/// A brain that fills as you finish tasks today. Finished tasks fly into it.
struct BrainMeter: View {
    let finished: Int
    var goal: Int = RewardEngine.config.meterGoal
    var size: CGFloat = 15

    @Environment(FXCenter.self) private var fx: FXCenter?
    @State private var bump = false

    private var fill: Double { min(1, Double(finished) / Double(max(goal, 1))) }

    var body: some View {
        HStack(spacing: 4) {
            ZStack {
                Image(systemName: "brain.fill")
                    .font(.system(size: size))
                    .foregroundStyle(.white.opacity(0.18))
                Image(systemName: "brain.fill")
                    .font(.system(size: size))
                    .foregroundStyle(LinearGradient(colors: [Theme.gold, Theme.primary], startPoint: .top, endPoint: .bottom))
                    .mask(alignment: .bottom) {
                        Rectangle().frame(height: size * 1.1 * fill)
                    }
                    .animation(.spring(response: 0.5, dampingFraction: 0.7), value: fill)
            }
            .shadow(color: fill >= 1 ? Theme.gold.opacity(0.7) : .clear, radius: 6)
            .scaleEffect(bump ? 1.3 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.45), value: bump)
            Text("\(finished)")
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(finished)))
                .animation(.spring(response: 0.35, dampingFraction: 0.7), value: finished)
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FXCenter.space)) } action: { frame in
            fx?.meterFrame = frame
        }
        .onChange(of: fx?.meterPulse) {
            bump = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { bump = false }
        }
    }
}

// MARK: - Your network

/// Draws a week's network: neurons in their category colors, glowing connections between them.
struct NetworkCanvas: View {
    let net: NeuralNet
    var highlightNewest = true

    var body: some View {
        Canvas { context, size in
            let inset: CGFloat = 12
            func point(_ n: Neuron) -> CGPoint {
                CGPoint(x: inset + n.x * (size.width - inset * 2), y: inset + n.y * (size.height - inset * 2))
            }
            let scale = min(size.width, size.height)
            let dot = max(2.5, scale * 0.028)

            var glow = context
            glow.addFilter(.blur(radius: max(2, scale * 0.02)))
            for s in net.synapses where net.neurons.indices.contains(s.a) && net.neurons.indices.contains(s.b) {
                let a = net.neurons[s.a], b = net.neurons[s.b]
                var path = Path()
                path.move(to: point(a))
                path.addLine(to: point(b))
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [a.category.color, b.category.color]), startPoint: point(a), endPoint: point(b))
                glow.stroke(path, with: shading, lineWidth: dot * 0.9)
                context.stroke(path, with: shading, style: StrokeStyle(lineWidth: max(0.8, dot * 0.35), lineCap: .round))
            }
            for (i, n) in net.neurons.enumerated() {
                let p = point(n)
                let newest = highlightNewest && i == net.neurons.count - 1
                let halo = dot * (newest ? 3.4 : 2.2)
                glow.fill(Path(ellipseIn: CGRect(x: p.x - halo, y: p.y - halo, width: halo * 2, height: halo * 2)),
                          with: .color((newest ? Theme.gold : n.category.color).opacity(0.55)))
                context.fill(Path(ellipseIn: CGRect(x: p.x - dot, y: p.y - dot, width: dot * 2, height: dot * 2)),
                             with: .color(n.category.color))
                context.fill(Path(ellipseIn: CGRect(x: p.x - dot * 0.4, y: p.y - dot * 0.4, width: dot * 0.8, height: dot * 0.8)),
                             with: .color(.white.opacity(0.85)))
            }
        }
    }
}

/// "Your network": this week's network, your stats, and past weeks.
struct NetworkCard: View {
    @ObservedObject var store: TaskStore
    var large = false

    @State private var selected: Date?

    private var shown: NeuralNet {
        if let selected, let past = store.rewards.gallery.first(where: { $0.weekStart == selected }) { return past }
        return store.rewards.network
    }

    var body: some View {
        VStack(alignment: .leading, spacing: large ? 16 : 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your network")
                    .font(.system(size: large ? 18 : 14, weight: .bold))
                Spacer()
                Text(weekLabel(shown.weekStart))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.black.opacity(0.25))
                if shown.neurons.isEmpty {
                    VStack(spacing: 4) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 22, weight: .light))
                            .foregroundStyle(Theme.duoGradient)
                        Text("Start a task to light your first neuron.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    NetworkCanvas(net: shown, highlightNewest: selected == nil)
                        .padding(6)
                }
            }
            .frame(height: large ? 300 : 160)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.08)))

            Text("\(shown.neurons.count) \(shown.neurons.count == 1 ? "neuron" : "neurons") · \(shown.synapses.count) \(shown.synapses.count == 1 ? "connection" : "connections")  —  every start lights a neuron, every finish wires two together.")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: large ? 4 : 2), spacing: 8) {
                stat("bolt.fill", Theme.accent, "\(store.sparksToday)", "sparks today")
                stat("sparkle", Theme.gold, "\(store.rewards.rareSparks)", "rare sparks")
                stat("flame.fill", Theme.primary, "\(store.streak)", "day streak")
                stat("trophy.fill", Theme.tertiary, "\(store.bestStreak)", "best streak")
            }

            if !store.rewards.gallery.isEmpty {
                Text("PAST WEEKS")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        thumbnail(store.rewards.network, label: "This week", isCurrent: true)
                        ForEach(store.rewards.gallery) { net in
                            thumbnail(net, label: net.weekStart.formatted(.dateTime.month(.abbreviated).day()), isCurrent: false)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.never)
            }
        }
    }

    private func weekLabel(_ start: Date) -> String {
        start == store.rewards.network.weekStart ? "This week"
            : "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private func stat(_ symbol: String, _ tint: Color, _ value: String, _ label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(value)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.05)))
    }

    private func thumbnail(_ net: NeuralNet, label: String, isCurrent: Bool) -> some View {
        let isSelected = isCurrent ? selected == nil : selected == net.weekStart
        return Button {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { selected = isCurrent ? nil : net.weekStart }
        } label: {
            VStack(spacing: 3) {
                NetworkCanvas(net: net, highlightNewest: false)
                    .frame(width: 64, height: 42)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.black.opacity(0.25)))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isSelected ? Theme.gold.opacity(0.8) : .white.opacity(0.08), lineWidth: isSelected ? 1.5 : 1))
                Text(label).font(.system(size: 9)).foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }
}
