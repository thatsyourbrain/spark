import AppKit
import SwiftUI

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
