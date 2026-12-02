import SwiftUI

@MainActor
final class DashboardState: ObservableObject {
    @Published var showSettings = false
    @Published var showNetwork = false
    @Published var focusToken = 0
}

/// Full-screen board: every open task, grouped into category columns.
struct DashboardView: View {
    @ObservedObject var store: TaskStore
    @ObservedObject var state: DashboardState
    @ObservedObject var settings = AppSettings.shared

    @State private var text = ""
    @Environment(\.appearsActive) private var windowActive
    @State private var placeholder = Messages.placeholders[0]
    @State private var emptyTitle = Messages.emptyTitles[0]
    @State private var emptyHint = Messages.emptyHints[0]
    @State private var toast: String?
    @State private var toastToken = 0
    @State private var appeared = false
    @State private var fx = FXCenter()
    @FocusState private var fieldFocused: Bool

    private let spring = Animation.spring(response: 0.45, dampingFraction: 0.8)

    private var columns: [(TaskCategory, [SparkTask])] {
        let open = store.openTasks
        return TaskCategory.allCases.compactMap { c in
            let tasks = open.filter { $0.category == c }
            return tasks.isEmpty ? nil : (c, tasks)
        }
    }

    var body: some View {
        ZStack {
            CinematicBackdrop().ignoresSafeArea()

            VStack(spacing: 28) {
                topBar
                inputField
                if columns.isEmpty {
                    emptyState
                } else {
                    board
                }
            }
            .padding(.horizontal, 56)
            .padding(.top, 36)
            .frame(maxWidth: 1600)
            .opacity(appeared ? 1 : 0)
            .scaleEffect(appeared ? 1 : 0.97)
            .id(settings.themeID)   // redraw the board in the new colors

            // Discoverability: where Spark lives when this window is closed.
            if toast == nil && !state.showSettings && !state.showNetwork {
                VStack {
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "sparkle")
                        Text("Spark lives in your menu bar. Press")
                        Text("⌥ Space").fontWeight(.semibold).foregroundStyle(Theme.accent)
                        Text("from anywhere to add a task.")
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.bottom, 22)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 14, weight: .semibold))
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                        .glassEffect(.regular.tint(Theme.primary.opacity(0.18)), in: .capsule)
                        .padding(.bottom, 40)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast)
            }

            if state.showNetwork {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(spring) { state.showNetwork = false } }
                    .transition(.opacity)
                networkSheet
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }

            if state.showSettings {
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .onTapGesture { withAnimation(spring) { state.showSettings = false } }
                    .transition(.opacity)
                GeometryReader { geo in
                    ZStack {
                        // Clicking the dimmed area around the card closes it.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { withAnimation(spring) { state.showSettings = false } }
                        SettingsView(store: store,
                                     onClose: { withAnimation(spring) { state.showSettings = false } },
                                     available: geo.size)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                }
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .coordinateSpace(.named(FXCenter.space))
        .overlay { FXLayer(fx: fx).ignoresSafeArea() }
        .environment(fx)
        .preferredColorScheme(.dark)
        .tint(Theme.primary)
        .animation(spring, value: state.showSettings)
        .animation(spring, value: state.showNetwork)
        .onChange(of: store.ignitionToken) { showToast(Messages.pick(Messages.ignitedCheers, key: "ignited")) }
        .animation(.spring(response: 0.4, dampingFraction: 0.72), value: toast)
        .onReceive(state.$focusToken) { _ in
            placeholder = Messages.pick(Messages.placeholders, key: "placeholder")
            emptyTitle = Messages.pick(Messages.emptyTitles, key: "emptyTitle")
            emptyHint = Messages.pick(Messages.emptyHints, key: "emptyHint")
            appeared = false
            withAnimation(.spring(response: 0.7, dampingFraction: 0.75).delay(0.1)) { appeared = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { fieldFocused = true }
        }
    }

    private var networkSheet: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return VStack(alignment: .trailing, spacing: 0) {
            Button {
                withAnimation(spring) { state.showNetwork = false }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 30, height: 30)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .jelly(Circle(), .pill)
            .keyboardShortcut(.cancelAction)
            NetworkCard(store: store, large: true)
        }
        .padding(28)
        .frame(width: 640)
        .background { CinematicBackdrop().opacity(0.7).clipShape(shape) }
        .glassEffect(.regular.tint(Theme.ink.opacity(0.3)), in: shape)
        .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 14) {
            AppLogo().frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("SPARK")
                        .font(.system(size: 20, weight: .heavy))
                        .tracking(7)
                        .foregroundStyle(Theme.primaryGradient)
                        .shadow(color: Theme.primary.opacity(0.45), radius: 12)
                        .fixedSize()
                    // Tagline: shown beside the title when there's room, hidden on narrow windows.
                    ViewThatFits(in: .horizontal) {
                        tagline
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
                Text(summary)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer()
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    stat("flame.fill", Theme.primary, "\(store.streak)", "day streak")
                        .pop(on: store.stats.totalStarts)
                    stat("bolt.fill", Theme.accent, "\(store.sparksToday)", "sparks today")
                    Button {
                        state.showNetwork = true
                    } label: {
                        BrainMeter(finished: store.finishedToday, size: 16)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .padding(.horizontal, 14)
                            .frame(height: 40)
                            .glassEffect(.regular.interactive(), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .jelly(Capsule(), .pill)
                    .help("Brain meter: \(store.finishedToday) of \(RewardEngine.config.meterGoal) finished today. Click to see your network.")
                    Button {
                        state.showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(width: 40, height: 40)
                            .glassEffect(.regular.interactive(), in: .circle)
                    }
                    .buttonStyle(.plain)
                    .jelly(Circle(), .pill)
                    .help("Settings")
                }
            }
        }
    }

    private var tagline: some View {
        HStack(spacing: 4) {
            Text("Starting is the hard part.")
                .foregroundStyle(.secondary)
            Text("We made it the fun part.")
                .foregroundStyle(Theme.primaryGradient)
        }
        .font(.system(size: 14, weight: .medium))
        .italic()
        .lineLimit(1)
        .fixedSize()
    }

    private var summary: String {
        let open = store.openTasks
        let overdue = open.filter { $0.isOverdue(at: store.now) }.count
        let started = open.filter(\.isStarted).count
        var parts = ["\(open.count) open"]
        if started > 0 { parts.append("\(started) in progress") }
        if overdue > 0 { parts.append("\(overdue) overdue") }
        return parts.joined(separator: " · ")
    }

    private func stat(_ symbol: String, _ tint: Color, _ value: String, _ label: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(value).monospacedDigit().contentTransition(.numericText())
            Text(label).foregroundStyle(.secondary).fontWeight(.medium)
        }
        .font(.system(size: 13, weight: .semibold, design: .rounded))
        .padding(.horizontal, 14)
        .frame(height: 40)
        .glassEffect(.regular.interactive(), in: .capsule)
        .jelly(Capsule(), .pill)
    }

    // MARK: Input

    private var inputField: some View {
        let typing = !text.trimmingCharacters(in: .whitespaces).isEmpty
        let preview = typing ? TaskParser.parse(text) : nil
        return HStack(spacing: 10) {
            Image(systemName: "plus")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($fieldFocused)
                .onSubmit(submit)
            if let preview {
                HStack(spacing: 6) {
                    if let rank = preview.priority { PriorityBadge(rank: rank) }
                    if let due = preview.due {
                        Label(DueFormatter.string(for: due, now: store.now), systemImage: "calendar")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    CategoryBadge(category: preview.category)
                        .font(.system(size: 12, weight: .medium))
                }
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 54)
        .frame(maxWidth: 760)
        .glassEffect(.regular, in: .capsule)
        .overlay(SiriGlow(shape: Capsule(), intensity: typing ? 1 : (fieldFocused ? 0.3 : 0)))
        .animation(.easeInOut(duration: 0.4), value: typing)
        .animation(spring, value: preview?.category)
        .jelly(Capsule(), .field)
    }

    private func submit() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        withAnimation(spring) { _ = store.add(text) }
        text = ""
        showToast(Messages.pick(Messages.addAcks, key: "add"))
        placeholder = Messages.pick(Messages.placeholders, key: "placeholder")
    }

    // MARK: Board

    private var board: some View {
        ScrollView(.vertical) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 320, maximum: 520), spacing: 22, alignment: .top)],
                      alignment: .leading, spacing: 22) {
                ForEach(Array(columns.enumerated()), id: \.element.0) { index, column in
                    CategoryColumn(category: column.0, tasks: column.1, now: store.now,
                                   onStart: { task in
                                       let reward = store.start(task.id)
                                       if let reward { showToast(Messages.startFlash(reward, for: task)) }
                                       return reward
                                   },
                                   onDone: { task in
                                       withAnimation(spring) { store.complete(task.id) }
                                       showToast(Messages.pick(Messages.doneCheers, key: "done"))
                                   },
                                   onPriority: { task, rank in
                                       withAnimation(spring) { store.setPriority(task.id, to: rank) }
                                   },
                                   onCategory: { task, c in
                                       withAnimation(spring) { store.setCategory(task.id, to: c) }
                                   },
                                   onDelete: { task in
                                       withAnimation(spring) { store.delete(task.id) }
                                   },
                                   onSnooze: { task, date in
                                       withAnimation(spring) { store.snooze(task.id, until: date) }
                                   })
                        .offset(y: appeared ? 0 : 30)
                        .opacity(appeared ? 1 : 0)
                        .animation(.spring(response: 0.6, dampingFraction: 0.72).delay(0.15 + Double(index) * 0.06),
                                   value: appeared)
                        .transition(.scale(scale: 0.95).combined(with: .opacity))
                }
            }
            .padding(.bottom, 100)
            .padding(.horizontal, 4)
            .padding(.top, 4)
        }
        .scrollIndicators(.never)
        .animation(spring, value: columns.map(\.0))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "sparkles")
                .font(.system(size: 54, weight: .ultraLight))
                .foregroundStyle(Theme.duoGradient)
                .symbolEffect(.pulse, options: .repeating.speed(0.4), isActive: windowActive)
            Text(emptyTitle).font(.system(size: 22, weight: .semibold))
            Text(emptyHint).font(.system(size: 14)).foregroundStyle(.secondary)
            Spacer()
            Spacer()
        }
    }

    private func showToast(_ message: String) {
        toastToken &+= 1
        let token = toastToken
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if token == toastToken { toast = nil }
        }
    }
}

/// One glass column for a category.
struct CategoryColumn: View {
    let category: TaskCategory
    let tasks: [SparkTask]
    let now: Date
    let onStart: (SparkTask) -> StartReward?
    let onDone: (SparkTask) -> Void
    let onPriority: (SparkTask, Int?) -> Void
    let onCategory: (SparkTask, TaskCategory) -> Void
    let onDelete: (SparkTask) -> Void
    var onSnooze: ((SparkTask, Date) -> Void)? = nil

    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                CategoryBadge(category: category, compact: true)
                    .scaleEffect(1.25)
                Text(category.title)
                    .font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(tasks.count)")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(category.color.opacity(0.18)))
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)

            VStack(spacing: 2) {
                ForEach(tasks) { task in
                    TaskRow(task: task, now: now,
                            onStart: { onStart(task) },
                            onDone: { onDone(task) },
                            onCategory: { onCategory(task, $0) },
                            onPriority: { onPriority(task, $0) },
                            onDelete: { onDelete(task) },
                            onSnooze: { date in onSnooze?(task, date) })
                        .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                                removal: .scale(scale: 0.94).combined(with: .opacity)))
                }
            }
        }
        .padding(12)
        .background {
            // A wash of the category color at the top of the card.
            LinearGradient(colors: [category.color.opacity(0.16), .clear], startPoint: .top, endPoint: .center)
                .clipShape(shape)
        }
        .glassEffect(.regular.tint(Theme.ink.opacity(0.25)), in: shape)
        .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), category.color.opacity(0.25), .white.opacity(0.04)],
                                                   startPoint: .topLeading, endPoint: .bottomTrailing),
                                    lineWidth: 1))
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: tasks.map(\.id))
        .animation(.spring(response: 0.42, dampingFraction: 0.82), value: tasks.map(\.isStarted))
    }
}
