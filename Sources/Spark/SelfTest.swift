import AppKit
import SwiftUI
import UserNotifications

private let UNNotificationDefaultActionIdentifierText = UNNotificationDefaultActionIdentifier

/// `Spark --self-test`: checks reward logic, event handling, sounds, haptics, and real clicks in
/// real Spark windows, then exits with 0 (all passed) or 1. Uses a throwaway task list, so it
/// never touches the user's tasks.
@MainActor
final class SelfTest: NSObject, NSApplicationDelegate {
    static let shared = SelfTest()

    private var passed = 0
    private var failed: [String] = []
    private var windows: [NSWindow] = []
    private var eventNumber = 1

    private var step = "starting"

    func applicationDidFinishLaunching(_ notification: Notification) {
        setvbuf(stdout, nil, _IOLBF, 0)
        // Never hang: if a step stalls, say which one and fail.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) {
            print("\nTIMED OUT during: \(self.step)")
            fflush(stdout)
            exit(2)
        }
        Task { @MainActor in
            await run()
            print("\n\(passed) passed, \(failed.count) failed")
            for f in failed { print("  FAILED: \(f)") }
            fflush(stdout)
            exit(failed.isEmpty ? 0 : 1)
        }
    }

    private func section(_ name: String) { step = name; print(name) }

    private func check(_ ok: Bool, _ name: String) {
        if ok { passed += 1; print("  ✓ \(name)") } else { failed.append(name); print("  ✗ \(name)") }
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private func run() async {
        section("Reward logic"); rewardLogic()
        section("Event handling"); eventHandling()
        section("Sounds"); sounds()
        section("Haptics"); haptics()
        section("Clicks in the menu bar panel"); await clicks(board: false)
        section("Clicks on the board"); await clicks(board: true)
        section("Welcome tour"); await welcome()
        section("Time blocks"); timeBlocks()
        section("Honest snoozes"); snoozes()
        section("Smart nudge timing"); nudgeTiming()
        section("Apple Reminders import"); remindersImport()
        section("Old notifications and one Spark at a time"); staleNotifications()
        section("Panel shadow and layout"); panelShadow()
        rowSnapshot()
    }

    // MARK: Reward logic

    private func rewardLogic() {
        var rng = RewardRandom(seed: 42)
        var counts: [RewardTier: Int] = [:]
        let rolls = 200_000
        for _ in 0..<rolls { counts[RewardEngine.rollTier(avoided: false, using: &rng), default: 0] += 1 }
        let rare = Double(counts[.rare, default: 0]) / Double(rolls)
        let surge = Double(counts[.surge, default: 0]) / Double(rolls)
        check(abs(rare - 0.05) < 0.005, String(format: "rare sparks ≈ 5%% (got %.2f%%)", rare * 100))
        check(abs(surge - 0.20) < 0.01, String(format: "surges ≈ 20%% (got %.2f%%)", surge * 100))
        let avoidedNormal = (0..<20_000).contains { _ in RewardEngine.rollTier(avoided: true, using: &rng) == .normal }
        check(!avoidedNormal, "avoided tasks always get at least a Surge")

        let now = Date()
        let overdue = SparkTask(title: "x", due: now.addingTimeInterval(-60))
        var old = SparkTask(title: "x", due: nil)
        old.createdAt = now.addingTimeInterval(-3 * 86_400)
        let fresh = SparkTask(title: "x", due: now.addingTimeInterval(3600))
        check(RewardEngine.isAvoided(overdue, now: now), "overdue counts as avoided")
        check(RewardEngine.isAvoided(old, now: now), "sitting 2+ days counts as avoided")
        check(!RewardEngine.isAvoided(fresh, now: now), "a fresh task isn't avoided")

        let m = { (minutes: [Double]) in RewardEngine.momentumStep(previous: minutes.map { now.addingTimeInterval(-$0 * 60) }, now: now) }
        check(m([]) == 0, "a lone start has no momentum")
        check(m([10, 20]) == 2, "two recent starts give momentum 2")
        check(m([10, 50]) == 1, "a gap over 30 min breaks momentum")
        check(m([5, 10, 15, 20, 25, 30, 35, 40]) == 5, "momentum caps at 5 steps")
        check(RewardEngine.semitones(forStep: 5) > RewardEngine.semitones(forStep: 1), "momentum raises pitch")

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let wed = cal.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 12))!   // a Wednesday
        func day(_ offset: Int) -> String { RewardEngine.dayKey(cal.date(byAdding: .day, value: offset, to: wed)!, calendar: cal) }
        check(RewardEngine.streak(days: [day(-2), day(-1), day(0)], now: wed, calendar: cal) == 3, "three days in a row = streak 3")
        check(RewardEngine.streak(days: [day(-2), day(-1)], now: wed, calendar: cal) == 2, "no start yet today doesn't break it")
        check(RewardEngine.streak(days: [day(-2), day(0)], now: wed, calendar: cal) == 2, "one missed day is a rest day")
        check(RewardEngine.streak(days: [day(-7), day(-6), day(-5), day(-4), day(-3), day(-2), day(0)], now: wed, calendar: cal) == 7,
              "a rest day doesn't break a long run")
        check(RewardEngine.streak(days: [day(-3), day(0)], now: wed, calendar: cal) == 1, "two missed days in a week end it")

        var state = RewardState()
        state.network = NeuralNet(weekStart: RewardEngine.weekStart(of: now.addingTimeInterval(-8 * 86_400)))
        RewardEngine.addNeuron(to: &state.network, category: .work, taskID: nil, now: now, using: &rng)
        RewardEngine.rollOver(&state, now: now)
        check(state.gallery.count == 1 && state.network.neurons.isEmpty, "a new week starts a new network and keeps the old one")

        var net = NeuralNet(weekStart: now)
        let ids = (0..<3).map { _ in UUID() }
        for id in ids { RewardEngine.addNeuron(to: &net, category: .school, taskID: id, now: now, using: &rng) }
        let minGap = net.neurons.indices.flatMap { i in net.neurons.indices.filter { $0 > i }.map { j in
            hypot(net.neurons[i].x - net.neurons[j].x, net.neurons[i].y - net.neurons[j].y) } }.min() ?? 0
        check(minGap > 0.05, "neurons are spread out")
        let links = (0..<4).map { _ in RewardEngine.addSynapse(to: &net, taskID: ids[0], now: now) }
        check(links == [true, true, true, false] && net.synapses.count == 3, "finishes wire neurons until all are connected")

        let log = [StartEvent(date: now.addingTimeInterval(-3600), taskID: UUID(), tier: .normal, avoided: true),
                   StartEvent(date: now.addingTimeInterval(-7200), taskID: UUID(), tier: .surge, avoided: false),
                   StartEvent(date: now.addingTimeInterval(-10 * 86_400), taskID: UUID(), tier: .normal, avoided: true)]
        let recap = RewardEngine.recap(log: log, endingAt: now.addingTimeInterval(3600), now: now)
        check(recap.body == "You started 2 things this week. 1 was one you’d been avoiding.", "weekly recap: \(recap.body)")
        if let next = RewardEngine.nextRecapDate(after: now) {
            let c = Calendar.current.dateComponents([.weekday, .hour], from: next)
            check(c.weekday == 1 && c.hour == 19 && next > now, "recap is scheduled for Sunday 7 pm")
        } else { check(false, "recap is scheduled for Sunday 7 pm") }

        // Priority tags: "#1" most important … "#5" least.
        let ranked = TaskParser.parse("finish essay #2 #school by friday")
        check(ranked.priority == 2 && ranked.category == .school && ranked.title == "Finish essay",
              "“#2” sets the rank without touching the title or #tag (got “\(ranked.title)”)")
        check(TaskParser.parse("call mom #1").priority == 1, "“#1” is most important")
        check(TaskParser.parse("read chapter #6").priority == nil && TaskParser.parse("fix issue#3").priority == nil,
              "only #1–#5 as their own word count as a rank")
        check(TaskParser.parse("buy milk").priority == nil, "rank is optional")
        let rankStore = TaskStore(storage: JSONStorage(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("spark-rank-\(UUID().uuidString).json")), ticking: false)
        _ = rankStore.add("plain one tomorrow #work")
        _ = rankStore.add("least #5 #work")
        _ = rankStore.add("most #1 #work")
        _ = rankStore.add("middle #3 #work")
        check(rankStore.openTasks.map(\.priority) == [1, 3, 5, nil], "tasks under a tag are ordered #1 → #5, then unranked")
        if let id = rankStore.openTasks.last?.id {
            rankStore.setPriority(id, to: 2)
            check(rankStore.openTasks.map(\.priority) == [1, 2, 3, 5], "changing a rank re-sorts the tag")
        }

        // A file from before the reward system must still load, with its history rebuilt.
        let legacy = """
        {"stats":{"lastStartDay":"2026-12-01T10:00:00Z","streakDays":2,"totalStarts":3},
         "tasks":[{"id":"2583AF9A-3C9F-4011-9BA6-9CB62024F1C0","title":"Old","createdAt":"2026-11-30T09:00:00Z",
                   "startedAt":"2026-12-01T10:00:00Z","completedAt":"2026-12-01T11:00:00Z","category":"work"},
                  {"id":"5FFA4332-8827-47AB-B228-081E130E8115","title":"Open","createdAt":"2026-12-01T09:00:00Z"}],
         "version":1}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? decoder.decode(SparkData.self, from: Data(legacy.utf8)) {
            check(data.tasks.count == 2 && data.rewards.log.count == 1 && data.rewards.finishes.count == 1
                  && data.rewards.startDays.count == 2, "old task files load and keep their history")
        } else {
            check(false, "old task files load and keep their history")
        }
    }

    // MARK: Event handling

    private func eventHandling() {
        // Reading an event field that its type doesn't have throws an exception and drops the
        // click (the bug that once froze every button). If any of these did that, this test crashes.
        let types: [NSEvent.EventType] = [.leftMouseDown, .leftMouseUp, .mouseMoved, .leftMouseDragged, .rightMouseDown]
        for type in types {
            let event = NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                           context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            let info = PressEventInfo(event)
            check(info.type == type && info.stage == 0, "reads a mouse event (type \(type.rawValue)) safely")
        }
        if let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                      context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0) {
            check(PressEventInfo(key).type == .keyDown, "reads a key event safely")
        }
        // A real force-press event can't be faked safely, so feed its values to the handler directly.
        let press = PressEventInfo(type: .pressure, timestamp: 2, stage: 2)
        check(!PressActions.shared.shouldConsume(press), "force-press pressure passes through when Spark isn't handling a press")

        // With nothing hovered, clicks must pass straight through to SwiftUI.
        let actions = PressActions.shared
        let down = PressEventInfo(type: .leftMouseDown, timestamp: 1, windowNumber: 1, location: CGPoint(x: 5, y: 5))
        check(!actions.shouldConsume(down), "unclaimed clicks pass through to the app")
        check(!actions.shouldConsume(PressEventInfo(type: .leftMouseUp, timestamp: 1.1)), "their release passes through too")
    }

    // MARK: Sounds and haptics

    private func sounds() {
        for kind in RewardSounds.Kind.allCases {
            if let d = RewardSounds.duration(kind) {
                check(d < 0.5, String(format: "%@ sound loads and is under 0.5 s (%.2f s)", kind.rawValue, d))
            } else {
                check(false, "\(kind.rawValue) sound loads")
            }
        }
        let ready = (0...RewardEngine.config.momentumMaxSteps).allSatisfy { RewardSounds.isReady(.spark, step: $0) }
        check(ready, "start sound is ready at every momentum pitch")
    }

    private func haptics() {
        if Haptics.actuatorAvailable {
            check(Haptics.test(.faint), "Force Touch actuator accepts a click")
        } else {
            print("  – no Force Touch trackpad found: Spark falls back to macOS's standard haptics")
        }
        check(Haptics.start(for: .rare).count > Haptics.start(for: .surge).count
              && Haptics.start(for: .surge).count > Haptics.start(for: .normal).count, "bigger rewards have longer rhythms")
        check(Haptics.start(for: .rare).last!.at <= RewardEngine.config.effectDuration, "every rhythm fits in 1.2 s")
    }

    // MARK: Real clicks

    private func clicks(board: Bool) async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spark-selftest-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = TaskStore(storage: JSONStorage(url: url), ticking: false)
        guard let a = store.add("Alpha test task"), let b = store.add("Bravo test task"),
              let c = store.add("Charlie test task") else { check(false, "test tasks created"); return }

        let root: AnyView = board
            ? AnyView(DashboardView(store: store, state: DashboardState()))
            : AnyView(ContentView(store: store, focus: PopoverFocus(), onClose: {}))
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: board ? 1100 : 380, height: board ? 720 : 560),
                              styleMask: board ? [.titled, .closable, .resizable, .fullSizeContentView] : [.borderless],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        window.contentView = host
        windows.append(window)
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        await wait(1.5)     // let it lay out and finish its opening animation

        let actions = PressActions.shared
        func target(_ key: String) -> PressActions.Target? { actions.targets[key] }
        check(target("start-\(a.id)")?.window === window && !(target("start-\(a.id)")?.frame.isNull ?? true),
              "Start button is registered with its window and frame")
        check(target("done-\(b.id)")?.window === window && !(target("done-\(b.id)")?.frame.isNull ?? true),
              "Done circle is registered with its window and frame")

        // 1. Start fires on press: the task must be started before the mouse comes back up.
        if let start = target("start-\(a.id)") {
            actions.hover("start-\(a.id)", inside: true)
            post(.leftMouseDown, at: start.frame, in: window)
            await wait(0.35)
            check(store.tasks.first { $0.id == a.id }?.isStarted == true, "Start fires on press (before release)")
            check(store.rewards.log.count == 1 && store.rewards.network.neurons.count == 1,
                  "Start records a spark and lights a neuron")
            post(.leftMouseUp, at: start.frame, in: window)
            await wait(0.3)
            check(store.rewards.log.count == 1, "one press is one start (release doesn't fire again)")
        }

        // 2. Done fires on press too.
        if let done = target("done-\(b.id)") {
            actions.hover("done-\(b.id)", inside: true)
            post(.leftMouseDown, at: done.frame, in: window)
            await wait(0.8)
            check(store.tasks.first { $0.id == b.id }?.isDone == true, "Done fires on press (before release)")
            post(.leftMouseUp, at: done.frame, in: window)
            await wait(0.3)
            check(store.rewards.finishes.count == 1, "Done counts toward the brain meter once")
        }

        // 3. A hover left over from somewhere else must not fire on a click elsewhere.
        actions.hover("start-\(c.id)", inside: true)
        post(.leftMouseDown, at: CGRect(x: 4, y: 4, width: 2, height: 2), in: window)
        post(.leftMouseUp, at: CGRect(x: 4, y: 4, width: 2, height: 2), in: window)
        await wait(0.3)
        check(store.tasks.first { $0.id == c.id }?.isStarted == false, "a stale hover can't start the wrong task")
        actions.hover("start-\(c.id)", inside: false)

        // 4. Without Spark's press handling, SwiftUI's own button still gets the click.
        if let done = target("done-\(c.id)") {
            post(.leftMouseDown, at: done.frame, in: window)
            await wait(0.05)
            post(.leftMouseUp, at: done.frame, in: window)
            await wait(0.8)
            check(store.tasks.first { $0.id == c.id }?.isDone == true, "plain clicks reach SwiftUI buttons")
        }

        window.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    private func welcome() async {
        // Set SPARK_SNAPSHOT_DIR to also save a picture of each page.
        let dir = ProcessInfo.processInfo.environment["SPARK_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
        for page in 0..<WelcomeView.pageCount {
            let window = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 640, height: 560),
                                  styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.appearance = NSAppearance(named: .darkAqua)
            let host = NSHostingView(rootView: WelcomeView(startPage: page) {})
            host.sizingOptions = []          // same as the app: the window keeps its size
            window.contentView = host
            windows.append(window)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            await wait(1.5)
            let size = window.contentLayoutRect.size
            let full = host.bounds.size
            check(abs(full.width - 640) < 1 && abs(full.height - 560) < 1,
                  "welcome page \(page + 1) fills a 640×560 window (got \(Int(full.width))×\(Int(full.height)), \(Int(size.height)) below the title bar)")
            if let dir {
                // Draws the view tree itself (window capture needs Screen Recording; glass shows as plain).
                let renderer = ImageRenderer(content: WelcomeView(startPage: page) {}.environment(\.colorScheme, .dark))
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff) {
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: dir.appendingPathComponent("welcome-\(page + 1).png"))
                }
            }
            window.orderOut(nil)
        }
        NSApp.setActivationPolicy(.accessory)
    }

    /// Posts a real mouse event at the center of a SwiftUI frame, through the normal event queue
    /// (so it passes through Spark's event monitor exactly like a trackpad click).
    private func post(_ type: NSEvent.EventType, at frame: CGRect, in window: NSWindow) {
        guard let content = window.contentView else { return }
        let point = content.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
        eventNumber += 1
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                             timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil,
                                             eventNumber: eventNumber, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        else { return }
        NSApp.postEvent(event, atStart: false)
    }
}

// MARK: - Time blocks, snoozes, timing, import

extension SelfTest {
    /// A fixed Wednesday at 10:00 local time, so parsing doesn't depend on when the test runs.
    private var morning: Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 2, hour: 10, minute: 0))!
    }

    private func at(_ hour: Int, _ minute: Int = 0, dayOffset: Int = 0) -> Date {
        let cal = Calendar.current
        let day = cal.date(byAdding: .day, value: dayOffset, to: morning)!
        return cal.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
    }

    private func tempStore(_ name: String) -> TaskStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spark-selftest-\(name)-\(UUID().uuidString).json")
        return TaskStore(storage: JSONStorage(url: url), ticking: false)
    }

    fileprivate func timeBlocks() {
        func block(_ text: String) -> ParsedTask { TaskParser.parse(text, now: morning) }
        func expect(_ text: String, _ start: Date, _ end: Date, title: String? = nil, category: TaskCategory? = nil) {
            let p = block(text)
            var ok = p.due == start && p.endsAt == end
            if let title { ok = ok && p.title == title }
            if let category { ok = ok && p.category == category }
            check(ok, "“\(text)” → \(title ?? p.title), \(DueFormatter.range(from: start, to: end, now: morning))"
                  + (ok ? "" : " (got \(p.title): \(String(describing: p.due)) – \(String(describing: p.endsAt)))"))
        }
        expect("gym 2-4pm", at(14), at(16), title: "Gym")
        expect("study 2pm to 4:30pm #school", at(14), at(16, 30), title: "Study", category: .school)
        expect("meeting tomorrow 11-1pm", at(11, dayOffset: 1), at(13, dayOffset: 1), title: "Meeting")
        expect("work from 9 to 5", at(9), at(17), title: "Work")                              // still on today: it's running
        expect("call mom between 1 and 3pm", at(13), at(15), title: "Call mom")
        expect("14:00–16:00 deep work", at(14), at(16), title: "Deep work")
        expect("walk 8-9am", at(8, dayOffset: 1), at(9, dayOffset: 1), title: "Walk")       // already over today → tomorrow
        expect("10am-2 lab", at(10), at(14), title: "Lab")
        check(block("read chapters 1-2").endsAt == nil, "“read chapters 1-2” is not a time block")
        let plain = block("email prof tomorrow 3pm")
        check(plain.endsAt == nil && plain.due == at(15, dayOffset: 1), "“email prof tomorrow 3pm” is still a plain due time")

        // Running, ended, and how it shows.
        var gym = SparkTask(title: "Gym", due: at(14), endsAt: at(16))
        check(gym.isBlock && !gym.needsReminders, "a time block doesn't get repeating nudges")
        check(!gym.isRunning(at: at(13)) && gym.isRunning(at: at(15)) && !gym.isRunning(at: at(16)),
              "a block runs from its start until its end")
        check(!gym.isOverdue(at: at(15)) && gym.isOverdue(at: at(16, 1)), "a block is only overdue once it has ended")
        gym.completedAt = at(16, 5)
        check(!gym.hasEnded(at: at(17)), "a checked-off block isn't waiting any more")
        let label = DueFormatter.range(from: at(14), to: at(16), now: morning)
        let meridiems = label.components(separatedBy: "PM").count - 1
        check(label.hasPrefix("Today") && label.contains("2:00") && label.contains("4:00") && meridiems == 1,
              "range reads naturally (\(label))")
        check(DueFormatter.remaining(80 * 60) == "1h 20m" && DueFormatter.remaining(45 * 60) == "45m",
              "time left reads as 1h 20m / 45m")

        // The store starts a block by itself, with no spark.
        let store = tempStore("blocks")
        let now = Date()
        let running = SparkTask(title: "Focus", due: now.addingTimeInterval(-600), endsAt: now.addingTimeInterval(3000))
        let later = SparkTask(title: "Later", due: now.addingTimeInterval(7200), endsAt: now.addingTimeInterval(9000))
        let sparksBefore = store.rewards.log.count
        store.importTasks([running, later])
        let r = store.tasks.first { $0.id == running.id }
        check(r?.isStarted == true && r?.startedAt == running.due, "a block whose start time has come is running")
        check(r?.ranByItself == true && store.rewards.log.count == sparksBefore, "running by itself gives no spark (Start does)")
        check(store.tasks.first { $0.id == later.id }?.isStarted == false, "a later block waits for its start time")
        store.runBlocks(at: now.addingTimeInterval(7300), save: false)
        check(store.tasks.first { $0.id == later.id }?.isStarted == true, "it starts when its time arrives")
        let ended = SparkTask(title: "Ended", due: now.addingTimeInterval(-7200), endsAt: now.addingTimeInterval(-60))
        store.importTasks([ended])
        store.extend(ended.id, by: 1800, now: now)
        let extended = store.tasks.first { $0.id == ended.id }?.endsAt ?? .distantPast
        check(abs(extended.timeIntervalSince(now.addingTimeInterval(1800))) < 1, "“Need 30 more min” moves the end to 30 min from now")
        store.complete(ended.id)
        check(store.tasks.first { $0.id == ended.id }?.isDone == true, "a block can be checked off")
        check(store.add("standup 9:00-9:15am")?.endsAt != nil, "typing a range creates a time block")
    }

    fileprivate func snoozes() {
        let nine = at(9), three = at(15), eight = at(20)
        let at9 = SnoozeChoice.offered(at: nine, shortMinutes: 60)
        let at3 = SnoozeChoice.offered(at: three, shortMinutes: 60)
        let at8 = SnoozeChoice.offered(at: eight, shortMinutes: 60)
        check(at9.contains(.afterLunch) && at9.contains(.evening), "in the morning: after lunch and this evening are offered")
        check(!at3.contains(.afterLunch) && at3.contains(.evening), "in the afternoon: no “after lunch”")
        check(!at8.contains(.afterLunch) && !at8.contains(.evening) && at8.contains(.tomorrowMorning),
              "at night: only short snoozes and tomorrow morning")
        check(!SnoozeChoice.offered(at: nine, shortMinutes: 120).contains(.twoHours), "no duplicate “2 hours” when Snooze for is 2 hours")
        check(SnoozeChoice.afterLunch.date(from: nine, shortMinutes: 60) == at(13), "after lunch = 1 PM today")
        check(SnoozeChoice.evening.date(from: nine, shortMinutes: 60) == at(19), "this evening = 7 PM today")
        check(SnoozeChoice.tomorrowMorning.date(from: eight, shortMinutes: 60, morningHour: 8) == at(8, dayOffset: 1),
              "tomorrow morning follows your default hour")
        check(NotificationManager.snoozeCategory(for: nine, shortMinutes: 60) != NotificationManager.snoozeCategory(for: eight, shortMinutes: 60),
              "notifications offer different snoozes morning vs night")

        let store = tempStore("snooze")
        let task = SparkTask(title: "Essay", due: Date().addingTimeInterval(-60))
        store.importTasks([task])
        store.snooze(task.id, until: Date().addingTimeInterval(3600))
        store.snooze(task.id, until: Date().addingTimeInterval(7200))
        let snoozed = store.tasks.first { $0.id == task.id }
        check(snoozed?.snoozeCount == 2, "snoozes are counted (2×)")
        check(snoozed.map { Messages.notificationSubtitle(for: $0).contains("snoozed 2×") } == true,
              "the notification says how many times (honest, not guilt)")
        var many = task; many.snoozeCount = 4
        check(Messages.notificationSubtitle(for: many).contains("2 minutes"), "after a few snoozes it suggests a smaller start")
        let data = try? JSONEncoder().encode(snoozed)
        let back = data.flatMap { try? JSONDecoder().decode(SparkTask.self, from: $0) }
        check(back?.snoozeCount == 2, "the count survives saving")
    }

    fileprivate func nudgeTiming() {
        let now = morning
        let essay = SparkTask(title: "Essay", due: now.addingTimeInterval(10 * 60))
        let half = TimeInterval(30 * 60)
        let plain = NotificationManager.plan([essay], now: now, interval: half, perTask: 4)
        check(plain.count == 4 && plain.first?.date == essay.due, "without meetings: 4 nudges from the due time")

        let meeting = DateInterval(start: now.addingTimeInterval(5 * 60), end: now.addingTimeInterval(60 * 60))
        let held = NotificationManager.plan([essay], now: now, interval: half, perTask: 4, busy: [meeting])
        check(held.first?.date == meeting.end.addingTimeInterval(60), "a nudge during a meeting waits until a minute after it ends")
        check(held.count == 3 && !held.contains { meeting.contains($0.date) },
              "nudges inside the meeting collapse into one (\(held.count) left)")
        let backToBack = [meeting, DateInterval(start: meeting.end, end: meeting.end.addingTimeInterval(1800))]
        check(NudgeTiming.shift(now.addingTimeInterval(600), outOf: backToBack) == meeting.end.addingTimeInterval(1860),
              "back-to-back meetings: it waits for both")

        let away = NotificationManager.plan([essay], now: now, interval: half, perTask: 4, away: true)
        check(away.isEmpty, "while you're away, no nudges are queued")
        let quiet = NotificationManager.plan([essay], now: now, interval: half, perTask: 4, quietUntil: now.addingTimeInterval(20 * 60))
        check(quiet.count == 3 && quiet.first!.date > now.addingTimeInterval(20 * 60), "after a welcome-back nudge, the next one waits")

        let gym = SparkTask(title: "Gym", due: now.addingTimeInterval(3600), endsAt: now.addingTimeInterval(7200))
        let blocks = NotificationManager.plan([gym], now: now, interval: half, perTask: 4, busy: [meeting], away: true)
        check(blocks.map(\.kind) == [.blockStart, .blockEnd] && blocks.first?.date == gym.due,
              "a block gets “starting now” and “time's up” notices, exactly on time")

        var urgent = SparkTask(title: "Pay rent", due: now.addingTimeInterval(-3600)); urgent.priority = 1
        let casual = SparkTask(title: "Tidy desk", due: now.addingTimeInterval(-7200))
        let future = SparkTask(title: "Later", due: now.addingTimeInterval(3600))
        check(NotificationManager.welcomeBackTask([casual, urgent, future], now: now)?.id == urgent.id,
              "welcome back brings up the most important waiting task")
        check(NotificationManager.welcomeBackTask([future], now: now) == nil, "nothing waiting → no welcome-back nudge")
        check(NudgeTiming.idleSeconds() >= 0, "idle time can be read (\(Int(NudgeTiming.idleSeconds())) s)")
    }

    fileprivate func remindersImport() {
        check(RemindersImport.priority(fromEventKit: 1) == 1 && RemindersImport.priority(fromEventKit: 5) == 3
              && RemindersImport.priority(fromEventKit: 9) == 5 && RemindersImport.priority(fromEventKit: 0) == nil,
              "Reminders priority → #1 / #3 / #5 / none")
        check(RemindersImport.category(list: "School", title: "Lab report") == .school, "list “School” → School")
        check(RemindersImport.category(list: "Work Stuff", title: "Slides") == .work, "list “Work Stuff” → Work")
        check(RemindersImport.category(list: "Reminders", title: "Pay the electricity bill")
              == CategoryClassifier.classify("Pay the electricity bill"), "a generic list falls back to the title")

        let dayOnly = ImportedReminder(id: "r1", title: " Renew passport ",
                                       due: DateComponents(year: 2026, month: 12, day: 3), priority: 5, listName: "Personal")
        let timed = ImportedReminder(id: "r2", title: "Call dentist",
                                     due: DateComponents(year: 2026, month: 12, day: 3, hour: 15, minute: 30), priority: 0, listName: "Health")
        let undated = ImportedReminder(id: "r3", title: "Read book", due: nil, priority: 0, listName: "Personal")
        let a = RemindersImport.task(from: dayOnly, defaultHour: 9)
        let b = RemindersImport.task(from: timed)
        let c = RemindersImport.task(from: undated)
        check(a.title == "Renew passport" && a.due == at(9, dayOffset: 1) && a.priority == 3 && a.sourceID == "r1",
              "a reminder with only a day lands at your default hour")
        check(b.due == at(15, 30, dayOffset: 1) && b.category == .health, "a timed reminder keeps its time")
        check(c.due == nil, "an undated reminder stays undated")

        let store = tempStore("import")
        check(store.importTasks([a, b, c]) == 3, "importing adds the reminders")
        check(store.importTasks([a, b, c]) == 0 && store.tasks.count == 3, "importing again doesn't duplicate them")
    }

    fileprivate func staleNotifications() {
        let now = morning
        var done = SparkTask(title: "Email Psychpharm for Pres tomm", due: now.addingTimeInterval(-3600))
        done.completedAt = now.addingTimeInterval(-7200)
        let open = SparkTask(title: "Quantif check", due: now.addingTimeInterval(-600))
        let tasks = [done, open]
        func route(_ action: String, _ id: UUID?) -> NotificationManager.Route {
            NotificationManager.route(action: action, taskID: id, tasks: tasks, now: now, shortMinutes: 60, morningHour: 9)
        }
        let start = NotificationManager.Action.start.rawValue
        check(route(start, done.id) == .alreadyDone, "Start on an old notification for a finished task says “already done”")
        check(route(UNNotificationDefaultActionIdentifierText, done.id) == .alreadyDone, "tapping an old notification says “already done” too")
        check(route(start, UUID()) == .gone, "Start for a deleted task says it was deleted")
        check(route(start, open.id) == .start(open.id), "Start on a current notification starts the task")
        check(route(NotificationManager.snoozePrefix + "afterLunch", open.id) == .snooze(open.id, at(13)),
              "“After lunch” from a notification snoozes until 1 PM")
        check(route(NotificationManager.Action.snooze.rawValue, open.id) == .snooze(open.id, now.addingTimeInterval(3600)),
              "notifications from the old version still snooze")
        check(route(UNNotificationDefaultActionIdentifierText, open.id) == .open, "tapping a current notification opens Spark")

        let recap = (id: "recap", taskID: UUID?.none)
        let stale = NotificationManager.staleDelivered([(id: "a", taskID: done.id), (id: "b", taskID: open.id),
                                                        (id: "c", taskID: UUID()), recap],
                                                       openTaskIDs: [open.id])
        check(stale.sorted() == ["a", "c"], "old notifications for finished or deleted tasks are cleared; others stay")

        // The bug itself: two copies with their own lists. Copy B never hears that A finished the task.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spark-selftest-twin-\(UUID().uuidString).json")
        let a = TaskStore(storage: JSONStorage(url: url), ticking: false)
        a.importTasks([SparkTask(title: "Shared", due: Date().addingTimeInterval(3600))])
        let b = TaskStore(storage: JSONStorage(url: url), ticking: false)
        let shared = a.tasks[0].id
        a.complete(shared)
        check(b.tasks.first { $0.id == shared }?.isDone == false,
              "(why one copy matters) a second copy still thinks a finished task is open")
        let mine = ProcessInfo.processInfo.processIdentifier
        check(!SingleInstance.otherInstances().contains { $0.processIdentifier == mine },
              "Spark never counts itself as another copy")
        let installed = NSRunningApplication.runningApplications(withBundleIdentifier: "com.thatsyourbrain.spark")
            .filter { $0.processIdentifier != mine }
        check(Set(SingleInstance.otherInstances().map(\.processIdentifier)) == Set(installed.map(\.processIdentifier)),
              "a running copy of Spark is found (\(installed.count) running besides this test)")
    }

    fileprivate func panelShadow() {
        // Render just the shadow, card-sized, inside the window's margins, and read its alpha.
        let card = CGSize(width: 360, height: 420)
        let m = GlassPanelRoot.margins
        let shape = RoundedRectangle(cornerRadius: GlassPanelRoot.cornerRadius, style: .continuous)
        let view = CardShadow(shape: shape).frame(width: card.width, height: card.height).padding(m)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        guard let cg = renderer.cgImage,
              let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            check(false, "shadow renders"); return
        }
        let w = cg.width, h = cg.height, bpr = cg.bytesPerRow, bpp = cg.bitsPerPixel / 8
        let alphaIndex = (cg.alphaInfo == .premultipliedFirst || cg.alphaInfo == .first) ? 0 : 3
        func alpha(_ x: Int, _ y: Int) -> Double { Double(bytes[y * bpr + x * bpp + alphaIndex]) / 255 }
        var edge = 0.0
        for x in 0..<w { edge = max(edge, alpha(x, 0), alpha(x, h - 1)) }
        for y in 0..<h { edge = max(edge, alpha(0, y), alpha(w - 1, y)) }
        check(edge < 0.02, String(format: "the shadow fades out before every window edge (max %.3f at the edge)", edge))
        let midY = Int(m.top + card.height / 2)
        let left = alpha(Int(m.leading) - 6, midY), right = alpha(w - Int(m.trailing) + 5, midY)
        check(abs(left - right) < 0.02 && left > 0.03, String(format: "it's even on both sides (%.2f vs %.2f)", left, right))
        let below = alpha(w / 2, Int(m.top + card.height) + 6)
        let above = alpha(w / 2, max(Int(m.top) - 3, 0))
        check(below > above, String(format: "it falls softly downward (%.2f below, %.2f above)", below, above))
        let inside = alpha(w / 2, Int(m.top + card.height / 2))
        check(inside < 0.01, "none of it shows through the glass card")

        // The panel with a two-digit spark count: nothing wraps or gets cut off.
        let store = tempStore("panel")
        store.importTasks((0..<12).map { SparkTask(title: "Task \($0)", due: nil) })
        for task in store.tasks.prefix(10) { store.start(task.id) }
        check(store.sparksToday == 10, "10 sparks today")
        let state = PanelState(); state.isOpen = true
        let root = GlassPanelRoot(state: state, store: store, focus: PopoverFocus(), onClose: {}, onExpand: { _ in }, onSize: { _ in })
        let host = NSHostingView(rootView: root)
        let size = host.fittingSize
        check(abs(size.width - (360 + m.leading + m.trailing)) < 1, "the panel keeps its 360-pt width (\(Int(size.width - m.leading - m.trailing)))")
        if let dir = ProcessInfo.processInfo.environment["SPARK_SNAPSHOT_DIR"] {
            let r = ImageRenderer(content: root.environment(\.colorScheme, .dark).frame(width: size.width, height: size.height))
            r.scale = 2
            if let tiff = r.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: dir).appendingPathComponent("panel.png"))
            }
        }
    }

    /// Set SPARK_SNAPSHOT_DIR to save a picture of rows in each new state.
    fileprivate func rowSnapshot() {
        guard let dir = ProcessInfo.processInfo.environment["SPARK_SNAPSHOT_DIR"] else { return }
        let now = Date()
        let upcoming = SparkTask(title: "Gym", due: now.addingTimeInterval(3600), category: .health, endsAt: now.addingTimeInterval(7200))
        var running = SparkTask(title: "Deep work on the essay", due: now.addingTimeInterval(-1800), category: .school, priority: 1,
                                endsAt: now.addingTimeInterval(2700))
        running.startedAt = running.due
        var ended = SparkTask(title: "Team sync", due: now.addingTimeInterval(-5400), category: .work, endsAt: now.addingTimeInterval(-300))
        ended.startedAt = ended.due
        var snoozed = SparkTask(title: "Email professor", due: now.addingTimeInterval(-600), category: .school)
        snoozed.snoozeCount = 3
        let rows = VStack(spacing: 4) {
            ForEach([upcoming, running, ended, snoozed]) { task in
                TaskRow(task: task, now: now, onStart: { nil }, onDone: {}, onCategory: { _ in },
                        onPriority: { _ in }, onDelete: {})
            }
        }
        .padding(14)
        .frame(width: 400)
        .background(Theme.ink)
        .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: rows)
        renderer.scale = 2
        if let tiff = renderer.nsImage?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("rows.png"))
        }
    }
}
