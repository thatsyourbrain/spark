import SwiftUI

/// The first-launch tour: why Spark exists, how to use it, and picking a theme.
struct WelcomeView: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var page: Int
    /// Which way the pages slide (forward or back).
    @State private var forward = true
    let onFinish: () -> Void

    static let pageCount = 3

    init(startPage: Int = 0, onFinish: @escaping () -> Void) {
        _page = State(initialValue: startPage)
        self.onFinish = onFinish
    }

    var body: some View {
        ZStack {
            CinematicBackdrop()
                .id(settings.themeID)
                .ignoresSafeArea()

            VStack(spacing: 0) {
                ZStack {
                    switch page {
                    case 0: PurposePage().transition(slide)
                    case 1: HowToPage().transition(slide)
                    default: ThemePage().transition(slide)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .id(settings.themeID)

                bottomBar
            }
            .padding(.horizontal, 44)
            .padding(.top, 40)
            .padding(.bottom, 28)
        }
        .frame(width: 640, height: 560)
        // The window's title bar is transparent: lay out edge to edge (the top padding clears the window buttons).
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .tint(Theme.primary)
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: page)
    }

    private var slide: AnyTransition {
        .asymmetric(insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: forward ? .leading : .trailing).combined(with: .opacity))
    }

    private var bottomBar: some View {
        HStack {
            Button("Back") { go(to: page - 1) }
                .buttonStyle(.glass)
                .controlSize(.large)
                .opacity(page == 0 ? 0 : 1)
                .disabled(page == 0)
                .keyboardShortcut(.leftArrow, modifiers: [])

            Spacer()
            HStack(spacing: 7) {
                ForEach(0..<Self.pageCount, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? AnyShapeStyle(Theme.primaryGradient) : AnyShapeStyle(.white.opacity(0.22)))
                        .frame(width: i == page ? 22 : 7, height: 7)
                        .onTapGesture { go(to: i) }
                }
            }
            .help("Page \(page + 1) of \(Self.pageCount)")
            Spacer()

            Button {
                page == Self.pageCount - 1 ? onFinish() : go(to: page + 1)
            } label: {
                Text(page == Self.pageCount - 1 ? "Get Started" : "Next")
                    .fontWeight(.semibold)
                    .frame(minWidth: 84)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
    }

    private func go(to newPage: Int) {
        guard (0..<Self.pageCount).contains(newPage), newPage != page else { return }
        forward = newPage > page
        page = newPage
    }
}

// MARK: - Page 1: Why Spark

private struct PurposePage: View {
    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            AppLogo()
                .frame(width: 96, height: 96)
                .scaleEffect(1.0)
            VStack(spacing: 8) {
                Text("SPARK")
                    .font(.system(size: 30, weight: .heavy))
                    .tracking(10)
                    .foregroundStyle(Theme.primaryGradient)
                    .shadow(color: Theme.primary.opacity(0.5), radius: 14)
                HStack(spacing: 5) {
                    Text("Starting is the hard part.").foregroundStyle(.secondary)
                    Text("We made it the fun part.").foregroundStyle(Theme.primaryGradient)
                }
                .font(.system(size: 15, weight: .medium))
                .italic()
            }

            Text("Procrastination isn’t laziness. The hardest part of any task is the first minute, so Spark takes the friction out of it. Capturing a task takes a second, reminders nudge you until you begin, and your brain gets its reward the moment you **start**, not only when you finish.")
                .font(.system(size: 14))
                .foregroundStyle(.primary.opacity(0.85))
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 500)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 10) {
                pill("bolt.fill", "One second to capture")
                pill("bell.badge.fill", "Nudges until you start")
                pill("sparkles", "Rewards for starting")
            }
            .padding(.top, 4)
            Spacer(minLength: 0)
        }
    }

    private func pill(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(Theme.accent)
            Text(text)
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }
}

// MARK: - Page 2: How to use it

private struct HowToPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("How to use Spark", "Five things, and you’ve got it.")
            VStack(alignment: .leading, spacing: 13) {
                step(icon: AnyView(Image(nsImage: StatusIcon.image).renderingMode(.template)),
                     "Open it from the menu bar",
                     "Click the brain at the top of your screen, or press **⌥ Space** from anywhere. The number beside it is how many tasks are unfinished.")
                step(icon: AnyView(Image(systemName: "text.cursor")),
                     "Type it the way you’d say it",
                     "*“email professor tomorrow 3pm #school #1”*. Spark finds the time, the category (**#tag**) and the rank (**#1** most important to **#5** least). Give it a range like **2-4pm** and it runs by itself.")
                step(icon: AnyView(Image(systemName: "sparkle")),
                     "Press Start",
                     "Starting is what gets rewarded: a spark, a sound and a click. Some sparks are bigger than others. Keep going for two minutes and it ignites 🔥.")
                step(icon: AnyView(Image(systemName: "checkmark.circle")),
                     "Tap the circle when it’s done",
                     "It flies into your brain meter. Click the brain at the top of Spark to watch your network grow.")
                step(icon: AnyView(Image(systemName: "bell.badge")),
                     "Get nudged until you begin",
                     "At the due time Spark reminds you, then every 30 minutes until you start. It waits out your meetings and holds off while you're away.")
            }
            Spacer(minLength: 0)
        }
    }

    private func step(icon: AnyView, _ title: String, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            icon
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.primary)
                .frame(width: 38, height: 38)
                .glassEffect(.regular.tint(Theme.primary.opacity(0.12)), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Page 3: Make it yours

private struct ThemePage: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("Make it yours", "Pick a look. It changes everywhere, right away.")

            preview

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(ThemePalette.all) { palette in
                    ThemeSwatch(palette: palette, selected: settings.themeID == palette.id) {
                        guard settings.themeID != palette.id else { return }
                        withAnimation(.easeInOut(duration: 0.35)) { settings.themeID = palette.id }
                    }
                }
            }

            Label("You can change this anytime in Settings ⚙, along with sounds, haptics, reminders and motion.",
                  systemImage: "gearshape")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    /// A miniature of a task row in the chosen theme.
    private var preview: some View {
        HStack(spacing: 12) {
            Circle().strokeBorder(Theme.primary, lineWidth: 1.5).frame(width: 18, height: 18)
            VStack(alignment: .leading, spacing: 3) {
                Text("Start the essay outline").font(.system(size: 13, weight: .medium))
                HStack(spacing: 5) {
                    PriorityBadge(rank: 1)
                    Circle().fill(TaskCategory.school.color).frame(width: 6, height: 6)
                    Text("School").foregroundStyle(.secondary)
                    Text("·").foregroundStyle(.tertiary)
                    Image(systemName: "calendar").foregroundStyle(.secondary)
                    Text("Tomorrow 3:00 PM").foregroundStyle(.secondary)
                }
                .font(.system(size: 11))
            }
            Spacer()
            Text("Start")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Capsule().fill(Theme.primary))
                .shadow(color: Theme.primary.opacity(0.45), radius: 8, y: 2)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .glassEffect(.regular.tint(Theme.ink.opacity(0.3)), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .allowsHitTesting(false)
    }
}

private func header(_ title: String, _ subtitle: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Text(title)
            .font(.system(size: 26, weight: .bold))
        Text(subtitle)
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
    }
}
