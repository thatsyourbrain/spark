import SwiftUI

struct TaskRow: View {
    let task: SparkTask
    let now: Date
    let onStart: () -> Void
    let onDone: () -> Void
    let onCategory: (TaskCategory) -> Void
    let onDelete: () -> Void

    @State private var burst = 0
    @State private var hovering = false
    @State private var checking = false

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
        .pressAction(id: task.id, rhythm: Haptics.done, enabled: !checking, perform: complete)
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
            onDone()
        }
    }

    private var subtitle: some View {
        HStack(spacing: 5) {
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
        if task.isStarted {
            Image(systemName: "figure.run")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28, height: 28)
                .glassEffect(.regular.tint(Theme.accent.opacity(0.22)).interactive(), in: .circle)
                .jelly(Circle(), .pill)
                .transition(.scale.combined(with: .opacity))
                .help("Started. Nice.")
        } else {
            Button {
                burst += 1
                onStart()
            } label: {
                Text("Start")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 4)
            }
            .buttonStyle(.glassProminent)
            .tint(Theme.primary)
            .shadow(color: Theme.primary.opacity(0.35), radius: 8, y: 2)
            .controlSize(.small)
            .jelly(Capsule())
            .overlay(BurstView(trigger: burst))
            .transition(.scale.combined(with: .opacity))
            .help("Start now. That's the hard part.")
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        if !task.isStarted {
            Button("Start", systemImage: "play.fill", action: onStart)
        }
        Button("Mark as Done", systemImage: "checkmark.circle", action: onDone)
        Menu("Category") { categoryPicker }
        Divider()
        Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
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
