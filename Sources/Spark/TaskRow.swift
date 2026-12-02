import SwiftUI

struct TaskRow: View {
    let task: SparkTask
    let now: Date
    /// Starts the task and returns its reward (nil if nothing happened).
    let onStart: () -> StartReward?
    let onDone: () -> Void
    let onCategory: (TaskCategory) -> Void
    /// 1 (most important) … 5 (least), or nil to unrank.
    let onPriority: (Int?) -> Void
    let onDelete: () -> Void

    @State private var hovering = false
    @State private var checking = false
    @State private var fire: FireEvent?
    @State private var rowFrame: CGRect = .null
    @Environment(FXCenter.self) private var fx: FXCenter?

    private var overdue: Bool { task.isOverdue(at: now) }
    private var tint: Color { task.category.color }

    var body: some View {
        HStack(spacing: 11) {
            checkCircle
            VStack(alignment: .leading, spacing: 3) {
                Text(task.title)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .strikethrough(checking, color: .secondary)
                    .foregroundStyle(checking ? .secondary : .primary)
                subtitle
            }
            Spacer(minLength: 6)
            startButton
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(hovering ? 0.06 : 0))
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay { NeuronFire(event: fire, tint: tint) }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(FXCenter.space)) } action: { rowFrame = $0 }
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .jelly(RoundedRectangle(cornerRadius: 12, style: .continuous), .row)
        .contextMenu { menuItems }
    }

    // MARK: Pieces

    /// Reminders-style completion circle in the category color.
    private var checkCircle: some View {
        Button(action: complete) {
            ZStack {
                Circle()
                    .strokeBorder(tint.opacity(0.85), lineWidth: 1.5)
                Circle()
                    .fill(tint.gradient)
                    .scaleEffect(checking ? 1 : 0.001)
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(.white)
                    .scaleEffect(checking ? 1 : 0.3)
                    .opacity(checking ? 1 : 0)
            }
            .frame(width: 19, height: 19)
        }
        .buttonStyle(SoftPressStyle())
        // Mouse clicks complete on press, handled below SwiftUI so a firm press never freezes it.
        // (The Button itself remains for keyboard and accessibility.)
        .pressAction("done-\(task.id)", enabled: !checking) {
            complete()
            return PressFeedback(rhythm: Haptics.done, onPhysicalPress: .skip)
        }
        .jelly(Circle(), JellyStyle(magnet: 2, hoverScale: 1.15, tilt: true))
        .help("Mark as done")
    }

    private func complete() {
        guard !checking else { return }
        // Remove the task as soon as the checkmark has landed. This is driven by the animation
        // itself (not a timer), so it isn't held up while the trackpad is being force-clicked.
        withAnimation(.spring(response: 0.22, dampingFraction: 0.62), completionCriteria: .logicallyComplete) {
            checking = true
        } completion: {
            fx?.dissolve(rowFrame, color: tint)
            onDone()
        }
    }

    /// Starts the task; the reward decides the effect and the haptic.
    private func start() -> PressFeedback? {
        guard !task.isStarted, let reward = onStart() else { return nil }
        fire = FireEvent(tier: reward.tier, token: (fire?.token ?? 0) + 1)
        if reward.tier == .rare { fx?.flare(at: rowFrame) }
        // A physical click stands in for the first beat of the spin.
        return PressFeedback(rhythm: Haptics.start(for: reward.tier), onPhysicalPress: .dropFirst)
    }

    private var subtitle: some View {
        HStack(spacing: 5) {
            if let rank = task.priority {
                Menu {
                    priorityPicker
                } label: {
                    PriorityBadge(rank: rank)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Importance: #\(rank) of 5 (click to change)")
            }
            Menu {
                categoryPicker
            } label: {
                HStack(spacing: 3) {
                    Circle().fill(tint).frame(width: 6, height: 6)
                    Text(task.category.title)
                }
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .foregroundStyle(.secondary)
            .help("Change category")

            if task.isStarted {
                Text("·").foregroundStyle(.tertiary)
                Label("In progress", systemImage: "play.fill")
                    .labelStyle(.titleAndIcon)
                    .foregroundStyle(Theme.accent)
            } else if let due = task.due {
                Text("·").foregroundStyle(.tertiary)
                Label(DueFormatter.string(for: due, now: now),
                      systemImage: overdue ? "exclamationmark.circle.fill" : "calendar")
                    .foregroundStyle(overdue ? AnyShapeStyle(Theme.primary) : AnyShapeStyle(.secondary))
            }
        }
        .font(.system(size: 11))
        .imageScale(.small)
    }

    @ViewBuilder
    private var startButton: some View {
        if let startedAt = task.startedAt {
            IgnitionRing(startedAt: startedAt, tint: tint)
                .frame(width: 28, height: 28)
                .transition(.scale.combined(with: .opacity))
        } else {
            // Mouse presses start on press-down (see `pressAction`); the Button covers keyboard and accessibility.
            Button {
                _ = start()
            } label: {
                Text("Start")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.primary)
            .shadow(color: Theme.primary.opacity(0.35), radius: 8, y: 2)
            .controlSize(.small)
            .pressAction("start-\(task.id)", enabled: !task.isStarted) { start() }
            .jelly(Capsule())
            .transition(.scale.combined(with: .opacity))
            .help("Start now. That's the hard part.")
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if !task.isStarted {
            Button("Start", systemImage: "play.fill") { _ = start() }
        }
        Button("Mark as Done", systemImage: "checkmark.circle", action: onDone)
        Menu("Category") { categoryPicker }
        Menu("Priority") { priorityPicker }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
    }

    @ViewBuilder
    private var priorityPicker: some View {
        ForEach(1...5, id: \.self) { rank in
            Button {
                onPriority(rank)
            } label: {
                let name = rank == 1 ? "  most important" : rank == 5 ? "  least important" : ""
                Label("#\(rank)\(name)", systemImage: task.priority == rank ? "checkmark" : "\(rank).circle")
            }
        }
        if task.priority != nil {
            Divider()
            Button("No priority", systemImage: "minus.circle") { onPriority(nil) }
        }
    }

    @ViewBuilder
    private var categoryPicker: some View {
        ForEach(TaskCategory.allCases) { c in
            Button {
                onCategory(c)
            } label: {
                Label(c.title, systemImage: c == task.category ? "checkmark" : c.symbol)
            }
        }
    }
}

/// A small "#1"–"#5" chip: hotter for more important.
struct PriorityBadge: View {
    let rank: Int

    private var strength: Double { [1.0, 0.78, 0.58, 0.42, 0.3][max(0, min(rank - 1, 4))] }

    var body: some View {
        Text("#\(rank)")
            .font(.system(size: 9.5, weight: .heavy, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(rank <= 2 ? Color.white : Color.primary.opacity(0.85))
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Capsule().fill(Theme.primary.opacity(strength)))
            .overlay(Capsule().strokeBorder(.white.opacity(rank == 1 ? 0.35 : 0.12), lineWidth: 0.5))
            .shadow(color: rank == 1 ? Theme.primary.opacity(0.6) : .clear, radius: 4)
    }
}

/// Buttons squish softly when pressed.
struct SoftPressStyle: ButtonStyle {
    /// Runs the moment the button goes down (e.g. a haptic that should coincide with the physical click).
    var onPress: (() -> Void)?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
            .contentShape(Rectangle())
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { onPress?() }
            }
    }
}
