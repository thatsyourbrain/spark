import SwiftUI

struct ContentView: View {
    @ObservedObject var store: TaskStore
    @ObservedObject var focus: PopoverFocus
    var onClose: @MainActor () -> Void
    /// Opens the full-screen board (`true` = straight to settings).
    var onExpand: @MainActor (Bool) -> Void = { _ in }

    @State private var text = ""
    @Environment(\.appearsActive) private var windowActive
    @State private var filter: TaskCategory?
    @FocusState private var fieldFocused: Bool
    @Namespace private var glass
    @State private var appeared = false
    @State private var fieldBounce = false
    @State private var fx = FXCenter()
    @State private var showNetwork = false

    // Rotating copy, re-rolled each time the panel opens.
    @State private var placeholder = Messages.placeholders[0]
    @State private var emptyTitle = Messages.emptyTitles[0]
    @State private var emptyHint = Messages.emptyHints[0]
    @State private var allClear = Messages.allClear[0]
    /// A short cheer that briefly replaces the header subtitle.
    @State private var flash: String?
    @State private var flashToken = 0

    private var glowIntensity: Double {
        if !text.trimmingCharacters(in: .whitespaces).isEmpty { return 1 }
        return fieldFocused ? 0.3 : 0
    }

    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    private var preview: ParsedTask? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : TaskParser.parse(trimmed)
    }

    private var visibleTasks: [SparkTask] {
        let open = store.openTasks
        guard let filter else { return open }
        return open.filter { $0.category == filter }
    }

    /// Categories that currently have open tasks, in a stable order.
    private var activeCategories: [TaskCategory] {
        let used = Set(store.openTasks.map(\.category))
        return TaskCategory.allCases.filter(used.contains)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            inputField
            if let preview {
                previewLine(preview)
                    .transition(.blurReplace.combined(with: .opacity))
            }
            if showNetwork {
                NetworkCard(store: store)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                if activeCategories.count > 1 {
                    filterBar
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
                taskList
            }
            footer
        }
        .padding(16)
        .frame(width: 360)
        .coordinateSpace(.named(FXCenter.space))
        .overlay { FXLayer(fx: fx) }
        .environment(fx)
        .cursorLight()
        .tint(Theme.primary)
        // Animate only when the preview line or its date appears/disappears — not on every keystroke.
        .animation(spring, value: preview == nil)
        .animation(spring, value: preview?.due == nil)
        .animation(spring, value: preview?.category)
        .animation(spring, value: activeCategories)
        .animation(spring, value: filter)
        .animation(spring, value: showNetwork)
        .onChange(of: store.ignitionToken) { showFlash(Messages.pick(Messages.ignitedCheers, key: "ignited")) }
        .onChange(of: activeCategories) {
            if let filter, !activeCategories.contains(filter) { self.filter = nil }
        }
        .onReceive(focus.$notice) { notice in
            guard let notice else { return }
            showFlash(notice)
            DispatchQueue.main.async { focus.notice = nil }
        }
        .onReceive(focus.$token) { _ in
            var reset = Transaction()
            reset.disablesAnimations = true
            withTransaction(reset) { appeared = false; showNetwork = false }
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.6)) { appeared = true }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { fieldFocused = true }
            rollCopy()
        }
        .onExitCommand { onClose() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center) {
            AppLogo()
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("SPARK")
                    .font(.system(size: 15, weight: .heavy))
                    .tracking(5)
                    .foregroundStyle(Theme.primaryGradient)
                    .shadow(color: Theme.primary.opacity(0.45), radius: 10)
                ZStack(alignment: .leading) {
                    if let flash {
                        Text(flash)
                            .foregroundStyle(.primary)
                            .fontWeight(.medium)
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                    removal: .move(edge: .top).combined(with: .opacity)))
                            .id(flash)
                    } else {
                        Text(subtitle)
                            .foregroundStyle(.secondary)
                            .contentTransition(.numericText())
                            .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                    removal: .move(edge: .top).combined(with: .opacity)))
                    }
                }
                .font(.system(size: 11))
                .lineLimit(1)
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: flash)
            }
            .layoutPriority(-1)              // the subtitle gives way before the stats do
            Spacer(minLength: 6)
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    statPill(symbol: "flame.fill", tint: Theme.primary, value: store.streak,
                             help: "Day streak: consecutive days you started something")
                        .pop(on: store.stats.totalStarts)
                    statPill(symbol: "bolt.fill", tint: Theme.accent, value: store.sparksToday,
                             help: "Sparks today: tasks you started today")
                    brainMeterButton
                }
            }
        }
    }

    /// Fills as you finish tasks today; click it to see your network.
    private var brainMeterButton: some View {
        Button {
            showNetwork.toggle()
        } label: {
            BrainMeter(finished: store.finishedToday)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassEffect(showNetwork ? .regular.tint(Theme.gold.opacity(0.3)).interactive() : .regular.interactive(),
                             in: .capsule)
        }
        .buttonStyle(.plain)
        .jelly(Capsule(), .pill)
        .help("Brain meter: \(store.finishedToday) of \(RewardEngine.config.meterGoal) finished today. Click to see your network.")
    }

    private var subtitle: String {
        let count = store.openTasks.count
        let overdue = store.openTasks.filter { $0.isOverdue(at: store.now) }.count
        if count == 0 { return allClear }
        if overdue > 0 { return "\(count) open · \(overdue) overdue" }
        return "\(count) open"
    }

    private func statPill(symbol: String, tint: Color, value: Int, help: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text("\(value)")
                .monospacedDigit()
                .contentTransition(.numericText(value: Double(value)))
        }
        .lineLimit(1)
        .fixedSize()                     // "10" must never break onto two lines
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .jelly(Capsule(), .pill)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: value)
        .help(help)
    }

    // MARK: Input

    private var inputField: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($fieldFocused)
                .onSubmit(submit)
            if let preview {
                CategoryBadge(category: preview.category, compact: true)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .capsule)
        .overlay(SiriGlow(shape: Capsule(), intensity: glowIntensity))
        .animation(.easeInOut(duration: 0.4), value: glowIntensity)
        .scaleEffect(fieldBounce ? 1.035 : 1)
        .animation(.spring(response: 0.28, dampingFraction: 0.42), value: fieldBounce)
        .jelly(Capsule(), .field)
    }

    private func previewLine(_ p: ParsedTask) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "return")
            if let rank = p.priority { PriorityBadge(rank: rank) }
            Text(p.title).lineLimit(1)
            if let due = p.due, let end = p.endsAt {
                Text("·")
                Image(systemName: "calendar.badge.clock")
                Text(DueFormatter.range(from: due, to: end, now: store.now))
            } else if let due = p.due {
                Text("·")
                Image(systemName: "calendar")
                Text(DueFormatter.string(for: due, now: store.now))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
    }

    // MARK: Filters

    private var filterBar: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    filterChip(nil)
                    ForEach(activeCategories) { filterChip($0) }
                }
                .padding(.vertical, 2)
                .padding(.horizontal, 1)
            }
        }
        .scrollIndicators(.hidden)
    }

    private func filterChip(_ category: TaskCategory?) -> some View {
        let selected = filter == category
        let count = category.map { c in store.openTasks.filter { $0.category == c }.count } ?? store.openTasks.count
        let tint = category?.color ?? Theme.primary
        return Button {
            filter = category
        } label: {
            HStack(spacing: 5) {
                if let category {
                    Circle().fill(category.color).frame(width: 7, height: 7)
                    Text(category.title)
                } else {
                    Text("All")
                }
                Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
            }
            .font(.system(size: 11, weight: selected ? .semibold : .medium))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(selected ? .regular.tint(tint.opacity(0.35)).interactive() : .regular.interactive(),
                         in: .capsule)
        }
        .buttonStyle(.plain)
        .jelly(Capsule(), .pill)
    }

    // MARK: List

    @ViewBuilder
    private var taskList: some View {
        let tasks = visibleTasks
        Group {
            if tasks.isEmpty {
                emptyState.transition(.opacity)
            } else if tasks.count <= 5 {
                rows(tasks)
            } else {
                ScrollView(.vertical) {
                    rows(tasks).padding(.vertical, 2)
                }
                .scrollIndicators(.never)
                .frame(height: 340)
                .mask(
                    LinearGradient(stops: [.init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                )
            }
        }
        .animation(spring, value: tasks.map(\.id))
        .animation(spring, value: tasks.map(\.isStarted))
        .animation(spring, value: tasks.map(\.category))
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "sparkles")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Theme.duoGradient)
                .symbolEffect(.pulse, options: .repeating.speed(0.4), isActive: windowActive)
            Text(emptyTitle)
                .font(.system(size: 13, weight: .medium))
            Text(emptyHint)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
    }

    private func rows(_ tasks: [SparkTask]) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(tasks.enumerated()), id: \.element.id) { index, task in
                TaskRow(task: task, now: store.now,
                        onStart: {
                            let reward = store.start(task.id)
                            if let reward { showFlash(Messages.startFlash(reward, for: task)) }
                            return reward
                        },
                        onDone: {
                            withAnimation(spring) { store.complete(task.id) }
                            showFlash(Messages.pick(Messages.doneCheers, key: "done"))
                        },
                        onCategory: { c in
                            withAnimation(spring) { store.setCategory(task.id, to: c) }
                        },
                        onPriority: { rank in
                            withAnimation(spring) { store.setPriority(task.id, to: rank) }
                        },
                        onDelete: {
                            withAnimation(spring) { store.delete(task.id) }
                        },
                        onSnooze: { date in
                            withAnimation(spring) { store.snooze(task.id, until: date) }
                        })
                    // Rows cascade in after the panel lands.
                    .offset(y: appeared ? 0 : CGFloat(10 + index * 7))
                    .opacity(appeared ? 1 : 0)
                    .animation(.spring(response: 0.5, dampingFraction: 0.66).delay(0.05 + Double(index) * 0.04),
                               value: appeared)
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .scale(scale: 0.94).combined(with: .opacity)))
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            // Show as many hints as fit, whole: never a cut-off "⌥ Sp…".
            ViewThatFits(in: .horizontal) {
                hints([.open, .add, .tag, .rank])
                hints([.open, .tag, .rank])
                hints([.tag, .rank])
                hints([.rank])
            }
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                footerIcon("arrow.up.left.and.arrow.down.right", help: "Open full screen") { onExpand(false) }
                footerIcon("gearshape", help: "Settings") { onExpand(true) }
                footerIcon("power", help: "Quit Spark") { NSApp.terminate(nil) }
            }
        }
        .lineLimit(1)
        .font(.system(size: 10))
        .foregroundStyle(.tertiary)
    }

    private enum Hint { case open, add, tag, rank }

    private func hints(_ list: [Hint]) -> some View {
        HStack(spacing: 8) {
            ForEach(list, id: \.self) { hint in
                switch hint {
                case .open: shortcut("⌥ Space", "open").help("Press Option + Space anywhere to open Spark")
                case .add: shortcut("↩", "add").help("Press Return to add the task")
                case .tag: shortcut("#tag", "group").help("Add #school, #work, #health… to pick a category")
                case .rank: shortcut("#1–5", "rank").help("Add #1 (most important) to #5 (least) to rank it within its category")
                }
            }
        }
        .fixedSize()
    }

    private func footerIcon(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
                .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
        .jelly(Circle(), .pill)
        .help(help)
    }

    private func shortcut(_ key: String, _ label: String) -> some View {
        HStack(spacing: 2) {
            Text(key).fontWeight(.semibold).foregroundStyle(Theme.accent.opacity(0.7))
            Text(label)
        }
    }

    private func rollCopy() {
        placeholder = Messages.pick(Messages.placeholders, key: "placeholder")
        emptyTitle = Messages.pick(Messages.emptyTitles, key: "emptyTitle")
        emptyHint = Messages.pick(Messages.emptyHints, key: "emptyHint")
        allClear = Messages.pick(Messages.allClear, key: "allClear")
    }

    private func showFlash(_ message: String) {
        flashToken &+= 1
        let token = flashToken
        flash = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
            if token == flashToken { flash = nil }
        }
    }

    private func submit() {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        fieldBounce = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { fieldBounce = false }
        withAnimation(spring) {
            if let task = store.add(text), let filter, task.category != filter { self.filter = nil }
        }
        showFlash(Messages.pick(Messages.addAcks, key: "add"))
        placeholder = Messages.pick(Messages.placeholders, key: "placeholder")
        text = ""
        fieldFocused = true
    }
}

/// Small colored icon (and optional label) for a category.
struct CategoryBadge: View {
    let category: TaskCategory
    var compact = false

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: category.symbol)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(Circle().fill(category.color.gradient))
            if !compact {
                Text(category.title)
            }
        }
        .help(category.title)
    }
}


/// The app icon, shown in the header with a soft, steady glow.
struct AppLogo: View {
    var body: some View {
        Group {
            if let image = NSImage(named: "Logo") {
                Image(nsImage: image).resizable().interpolation(.high)
            } else {
                Image(systemName: "sparkle").resizable().scaledToFit().foregroundStyle(Theme.primary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: Theme.accent.opacity(0.35), radius: 8)
    }
}
