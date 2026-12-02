import SwiftUI

/// Glass settings sheet shown over the full-screen board.
struct SettingsView: View {
    @ObservedObject var store: TaskStore
    @ObservedObject var settings = AppSettings.shared
    let onClose: () -> Void

    @State private var confirmClear = false
    @State private var confirmReset = false
    @State private var importStatus: String?
    @State private var importing = false
    @State private var calendarAccess = NudgeTiming.shared.calendarAccess

    private let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)

    /// Space the sheet can use (the board window's size).
    let available: CGSize

    /// Two columns when the window is wide enough.
    private var isWide: Bool { available.width >= 1000 }
    private var cardWidth: CGFloat {
        isWide ? min(960, available.width - 96) : min(520, max(300, available.width - 40))
    }
    private var maxCardHeight: CGFloat { max(280, available.height - 64) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header
            // Show everything if it fits, otherwise scroll.
            ViewThatFits(in: .vertical) {
                sections
                ScrollView(.vertical) { sections.padding(.bottom, 6) }
                    .scrollIndicators(.automatic)
            }
        }
        .padding(isWide ? 32 : 24)
        .frame(width: cardWidth)
        .frame(maxHeight: maxCardHeight)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: isWide)
        .background { CinematicBackdrop().opacity(0.7).clipShape(shape) }
        .glassEffect(.regular.tint(Theme.ink.opacity(0.3)), in: shape)
        .overlay(LiquidRim(shape: shape, cursor: nil, size: .zero).id(settings.themeID))
        .shadow(color: .black.opacity(0.6), radius: 40, y: 20)
        .confirmationDialog("Delete all completed tasks?", isPresented: $confirmClear) {
            Button("Clear Completed", role: .destructive) { store.clearCompleted() }
        } message: { Text("This can’t be undone.") }
        .confirmationDialog("Reset your streaks, sparks and counters to zero?", isPresented: $confirmReset) {
            Button("Reset Stats", role: .destructive) { store.resetStats() }
        } message: { Text("This can’t be undone.") }
    }

    @ViewBuilder
    private var sections: some View {
        if isWide {
            HStack(alignment: .top, spacing: 24) {
                VStack(alignment: .leading, spacing: 22) { appearance; general; feel }
                VStack(alignment: .leading, spacing: 22) { reminders; sound; data }
            }
        } else {
            VStack(alignment: .leading, spacing: 22) { appearance; general; reminders; sound; feel; data }
        }
    }
    private var header: some View {
        HStack {
            Text("Settings")
                .font(.system(size: 22, weight: .bold))
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 30, height: 30)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .jelly(Circle(), .pill)
            .keyboardShortcut(.cancelAction)
        }
    }

    private var appearance: some View {
        section("Appearance", symbol: "paintpalette.fill") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 10)], spacing: 10) {
                ForEach(ThemePalette.all) { palette in
                    ThemeSwatch(palette: palette, selected: settings.themeID == palette.id) {
                        guard settings.themeID != palette.id else { return }
                        withAnimation(.easeInOut(duration: 0.35)) { settings.themeID = palette.id }
                    }
                }
            }
            .padding(.vertical, 10)
        }
    }

    private var general: some View {
        section("General", symbol: "macwindow") {
            row("Open at login", detail: "Start Spark automatically when you log in") {
                Toggle("", isOn: $settings.launchAtLogin).toggleStyle(.switch).labelsHidden()
            }
            row("Welcome tour", detail: "What Spark is for, how to use it, and themes") {
                Button("Show again") {
                    onClose()
                    NotificationCenter.default.post(name: .sparkShowWelcome, object: nil)
                }
                .buttonStyle(.glass)
            }
            row("Apple Reminders", detail: importStatus ?? "Copy your open reminders into Spark (Reminders isn’t changed)") {
                Button(importing ? "Importing…" : "Import") { importReminders() }
                    .buttonStyle(.glass)
                    .disabled(importing)
            }
        }
    }

    private func importReminders() {
        importing = true
        Task { @MainActor in
            defer { importing = false }
            do {
                let items = try await RemindersImport.fetch()
                let tasks = items.map { RemindersImport.task(from: $0, defaultHour: settings.defaultHour) }
                let added = store.importTasks(tasks)
                let skipped = tasks.count - added
                importStatus = items.isEmpty ? "No open reminders found"
                    : "Imported \(added) reminder\(added == 1 ? "" : "s")" + (skipped > 0 ? " · \(skipped) already here" : "")
            } catch {
                importStatus = "Spark needs access: System Settings → Privacy & Security → Reminders"
            }
        }
    }

    private var meetingDetail: String {
        guard settings.holdDuringMeetings else { return "Nudges that land in a meeting wait until it ends" }
        switch calendarAccess {
        case .fullAccess: return "Nudges that land in a meeting wait until it ends"
        case .notDetermined: return "Spark will ask to read your calendar"
        default: return "Needs Calendar access: System Settings → Privacy & Security → Calendars"
        }
    }

    private var reminders: some View {
        section("Reminders", symbol: "bell.badge.fill") {
            row("Notifications") {
                Toggle("", isOn: $settings.notificationsEnabled).toggleStyle(.switch).labelsHidden()
            }
            row("Remind again every") {
                Picker("", selection: $settings.repeatMinutes) {
                    ForEach(AppSettings.repeatOptions, id: \.self) { Text(AppSettings.durationLabel($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            .disabled(!settings.notificationsEnabled)
            row("Snooze for") {
                Picker("", selection: $settings.snoozeMinutes) {
                    ForEach(AppSettings.snoozeOptions, id: \.self) { Text(AppSettings.durationLabel($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
            .disabled(!settings.notificationsEnabled)
            row("Hold during meetings", detail: meetingDetail) {
                Toggle("", isOn: $settings.holdDuringMeetings).toggleStyle(.switch).labelsHidden()
                    .onChange(of: settings.holdDuringMeetings) { _, on in
                        guard on else { return }
                        NudgeTiming.shared.requestCalendarAccessIfNeeded { _ in
                            calendarAccess = NudgeTiming.shared.calendarAccess
                            store.refreshReminders()
                        }
                    }
            }
            .disabled(!settings.notificationsEnabled)
            row("Wait until I’m back", detail: "No nudges to an empty room: one when you return to your Mac") {
                Toggle("", isOn: $settings.waitWhenAway).toggleStyle(.switch).labelsHidden()
            }
            .disabled(!settings.notificationsEnabled)
            row("Preview") {
                Button("Send test notification") { NotificationManager.shared.sendTest() }
                    .buttonStyle(.glass)
            }
            .disabled(!settings.notificationsEnabled)
            row("Default time for a day", detail: "Used when you say “tomorrow” without a time") {
                Picker("", selection: $settings.defaultHour) {
                    ForEach(5..<22, id: \.self) { Text(AppSettings.hourLabel($0)).tag($0) }
                }
                .labelsHidden().fixedSize()
            }
        }
    }

    private var sound: some View {
        section("Sound", symbol: "speaker.wave.2.fill") {
            row("Sounds", detail: "Start, finish and ignition sounds") {
                Toggle("", isOn: $settings.soundEnabled).toggleStyle(.switch).labelsHidden()
            }
            row("Volume") {
                HStack(spacing: 8) {
                    Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                    Slider(value: $settings.volume, in: 0...1) { editing in
                        if !editing { RewardSounds.play(.spark, force: true) }
                    }
                    .frame(width: 160)
                    Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                }
            }
            .disabled(!settings.soundEnabled)
        }
    }

    private var feel: some View {
        section("Feel", symbol: "hand.tap.fill") {
            row("Trackpad haptics") {
                Toggle("", isOn: $settings.hapticsEnabled).toggleStyle(.switch).labelsHidden()
            }
            row("Playful motion", detail: "Bouncy, cursor-reactive glass") {
                Toggle("", isOn: $settings.playfulMotion).toggleStyle(.switch).labelsHidden()
            }
            row("Reduce motion", detail: "Calmer rewards: glows instead of flying particles. Follows your Mac until changed.") {
                Toggle("", isOn: Binding(get: { settings.reduceMotion }, set: { settings.setReduceMotion($0) }))
                    .toggleStyle(.switch).labelsHidden()
            }
        }
    }

    private var data: some View {
        section("Data", symbol: "externaldrive.fill") {
            HStack(spacing: 10) {
                Button("Clear completed tasks") { confirmClear = true }
                    .buttonStyle(.glass)
                Button("Reset stats") { confirmReset = true }
                    .buttonStyle(.glass)
                Spacer()
            }
        }
    }

    private func section<Content: View>(_ title: String, symbol: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title.uppercased(), systemImage: symbol)
                .font(.system(size: 11, weight: .bold))
                .tracking(1.5)
                .foregroundStyle(Theme.accent.opacity(0.85))
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white.opacity(0.05)))
        }
    }

    private func row<Control: View>(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13))
                if let detail {
                    Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 16)
            control()
        }
        .padding(.vertical, 8)
    }
}


/// A tappable preview of a theme: its light over its ink.
struct ThemeSwatch: View {
    let palette: ThemePalette
    let selected: Bool
    let action: () -> Void

    private let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    LinearGradient(colors: [palette.ink, palette.inkDeep], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [palette.primary.opacity(0.55), .clear], center: .topTrailing,
                                   startRadius: 0, endRadius: 70)
                    RadialGradient(colors: [palette.accent.opacity(0.4), .clear], center: .bottomLeading,
                                   startRadius: 0, endRadius: 70)
                    HStack(spacing: -6) {
                        Circle().fill(palette.primary.gradient).frame(width: 18, height: 18)
                        Circle().fill(palette.accent.gradient).frame(width: 18, height: 18)
                        Circle().fill(palette.tertiary.gradient).frame(width: 18, height: 18)
                    }
                    .shadow(color: palette.primary.opacity(0.5), radius: 6)
                }
                .frame(height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 4) {
                        Text(palette.name).font(.system(size: 12, weight: .semibold))
                        if selected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(palette.primary)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    Text(palette.tagline).font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 2)
            }
            .padding(7)
            .background(shape.fill(.white.opacity(selected ? 0.08 : 0.03)))
            .overlay(shape.strokeBorder(selected ? AnyShapeStyle(LinearGradient(colors: [palette.primary, palette.accent],
                                                                               startPoint: .topLeading, endPoint: .bottomTrailing))
                                                 : AnyShapeStyle(Color.white.opacity(0.08)),
                                        lineWidth: selected ? 1.5 : 1))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .jelly(shape, .pill)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: selected)
        .help(palette.name)
    }
}
