import Foundation
import Combine

@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [SparkTask] = []
    @Published private(set) var stats = StartStats()
    @Published private(set) var rewards = RewardState()
    /// Ticks every minute so relative due labels and overdue colors stay fresh.
    @Published private(set) var now = Date()
    /// Bumps when a started task "ignites" (its 2-minute ring fills).
    @Published private(set) var ignitionToken = 0

    /// Called after any change so reminders can be rescheduled.
    var onTasksChanged: (([SparkTask]) -> Void)?
    /// Called the instant a task is started (sound hook).
    var onStarted: ((SparkTask, StartReward) -> Void)?
    /// Called when a task is finished (sound hook).
    var onFinished: ((SparkTask) -> Void)?
    /// Called when a started task's ignition ring completes.
    var onIgnited: ((SparkTask) -> Void)?
    /// Called when a task no longer needs reminders (started/done).
    var onRemindersCleared: ((UUID) -> Void)?

    private let storage: JSONStorage<SparkData>
    private var timer: Timer?
    private var ticks = 0
    private var ignitions: [UUID: DispatchWorkItem] = [:]
    /// Fires at the next moment a time block starts or ends.
    private var boundary: DispatchWorkItem?

    init(storage: JSONStorage<SparkData> = JSONStorage(filename: "tasks.json"), ticking: Bool = true) {
        self.storage = storage
        let data = storage.load() ?? SparkData()
        tasks = data.tasks
        stats = data.stats
        rewards = data.rewards
        RewardEngine.rollOver(&rewards, now: Date())
        // Tasks started in the last two minutes (before a relaunch) still get to ignite.
        for task in tasks where !task.isDone && !task.ranByItself {
            if let started = task.startedAt { scheduleIgnition(task.id, startedAt: started) }
        }
        runBlocks(at: Date(), save: true)
        if ticking {
            timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.tick() }
            }
        }
    }

    var openTasks: [SparkTask] {
        tasks.filter { !$0.isDone }.sorted { a, b in
            // Ranked tasks first (#1 at the top), then by due date.
            let ra = a.priority ?? 6, rb = b.priority ?? 6
            if ra != rb { return ra < rb }
            switch (a.due, b.due) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.createdAt < b.createdAt
            }
        }
    }

    // MARK: Stats

    /// Days in a row with at least one Start (one rest day a week allowed).
    var streak: Int { RewardEngine.streak(days: rewards.startDays, now: now) }
    var bestStreak: Int { max(rewards.bestStreak, streak) }
    var sparksToday: Int { rewards.log.filter { Calendar.current.isDate($0.date, inSameDayAs: now) }.count }
    var finishedToday: Int { rewards.finishes.filter { Calendar.current.isDate($0, inSameDayAs: now) }.count }

    /// The weekly recap notification's date and text.
    func recap() -> (date: Date, title: String, body: String)? {
        guard let date = RewardEngine.nextRecapDate(after: Date()) else { return nil }
        let text = RewardEngine.recap(log: rewards.log, endingAt: date, now: Date())
        return (date, text.title, text.body)
    }

    // MARK: Changes

    @discardableResult
    func add(_ text: String) -> SparkTask? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = TaskParser.parse(trimmed)
        let task = SparkTask(title: parsed.title, due: parsed.due, category: parsed.category,
                             priority: parsed.priority, endsAt: parsed.endsAt)
        tasks.append(task)
        commit()
        runBlocks(at: Date(), save: true)
        return tasks.first { $0.id == task.id } ?? task
    }

    /// Starts a task and decides its reward. Returns nil if it was already started or done.
    @discardableResult
    func start(_ id: UUID, at date: Date = Date()) -> StartReward? {
        guard let i = tasks.firstIndex(where: { $0.id == id }), !tasks[i].isStarted, !tasks[i].isDone else { return nil }
        RewardEngine.rollOver(&rewards, now: date)
        var rng = SystemRandomNumberGenerator()
        let avoided = RewardEngine.isAvoided(tasks[i], now: date)
        let tier = RewardEngine.rollTier(avoided: avoided, using: &rng)
        let step = RewardEngine.momentumStep(previous: rewards.log.map(\.date), now: date)

        tasks[i].startedAt = date
        stats.recordStart(at: date)
        rewards.log.append(StartEvent(date: date, taskID: id, tier: tier, avoided: avoided))
        let day = RewardEngine.dayKey(date)
        if !rewards.startDays.contains(day) { rewards.startDays.append(day); rewards.startDays.sort() }
        if tier == .rare { rewards.rareSparks += 1 }
        RewardEngine.addNeuron(to: &rewards.network, category: tasks[i].category, taskID: id, now: date, using: &rng)
        now = date
        rewards.bestStreak = max(rewards.bestStreak, streak)

        let reward = StartReward(tier: tier, avoided: avoided, momentumStep: step, rareCount: rewards.rareSparks)
        onRemindersCleared?(id)
        onStarted?(tasks[i], reward)
        scheduleIgnition(id, startedAt: date)
        commit()
        return reward
    }

    func complete(_ id: UUID, at date: Date = Date()) {
        guard let i = tasks.firstIndex(where: { $0.id == id }), !tasks[i].isDone else { return }
        RewardEngine.rollOver(&rewards, now: date)
        tasks[i].completedAt = date
        rewards.finishes.append(date)
        RewardEngine.addSynapse(to: &rewards.network, taskID: id, now: date)
        cancelIgnition(id)
        onRemindersCleared?(id)
        onFinished?(tasks[i])
        commit()
    }

    func snooze(_ id: UUID, for interval: TimeInterval = 3600) {
        snooze(id, until: Date().addingTimeInterval(interval))
    }

    /// Reminders pause until a real moment ("after lunch", "tomorrow 9 AM"), and the snooze is counted.
    func snooze(_ id: UUID, until date: Date) {
        guard let i = tasks.firstIndex(where: { $0.id == id }), !tasks[i].isDone else { return }
        tasks[i].snoozedUntil = date
        tasks[i].snoozeCount += 1
        onRemindersCleared?(id)
        commit()
    }

    /// Gives a time block more time ("+30 min" from its time's-up notice).
    func extend(_ id: UUID, by interval: TimeInterval, now: Date = Date()) {
        guard let i = tasks.firstIndex(where: { $0.id == id }), let end = tasks[i].endsAt, !tasks[i].isDone else { return }
        tasks[i].endsAt = max(end, now).addingTimeInterval(interval)
        onRemindersCleared?(id)
        self.now = now
        commit()
    }

    /// Adds tasks brought in from elsewhere (Apple Reminders), skipping any already imported.
    /// Returns how many were new.
    @discardableResult
    func importTasks(_ incoming: [SparkTask]) -> Int {
        var seen = Set(tasks.compactMap(\.sourceID))
        var added = 0
        for task in incoming {
            if let source = task.sourceID {
                guard !seen.contains(source) else { continue }
                seen.insert(source)
            }
            tasks.append(task)
            added += 1
        }
        if added > 0 {
            commit()
            runBlocks(at: Date(), save: true)
        }
        return added
    }

    // MARK: Time blocks

    /// Time blocks whose start time has arrived begin running by themselves.
    /// (No spark: the reward is for pressing Start, which you can still do early.)
    func runBlocks(at date: Date, save: Bool) {
        var changed = false
        for i in tasks.indices where tasks[i].isBlock && !tasks[i].isStarted && !tasks[i].isDone {
            if let due = tasks[i].due, due <= date {
                tasks[i].startedAt = due
                onRemindersCleared?(tasks[i].id)
                changed = true
            }
        }
        now = date
        if changed && save { commit() }
        scheduleBoundary()
    }

    /// Wakes up exactly when the next block starts or ends, so rows flip on time (not at the next minute tick).
    private func scheduleBoundary() {
        boundary?.cancel()
        let current = Date()
        let next = tasks.filter { $0.isBlock && !$0.isDone }
            .flatMap { [$0.due, $0.endsAt].compactMap { $0 } }
            .filter { $0 > current }
            .min()
        guard let next else { return }
        let work = DispatchWorkItem { [weak self] in self?.runBlocks(at: Date(), save: true) }
        boundary = work
        DispatchQueue.main.asyncAfter(deadline: .now() + next.timeIntervalSince(current) + 0.5, execute: work)
    }

    func setCategory(_ id: UUID, to category: TaskCategory) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].category = category
        commit()
    }

    /// 1 (most important) to 5 (least), or nil to unrank.
    func setPriority(_ id: UUID, to priority: Int?) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].priority = priority.flatMap { (1...5).contains($0) ? $0 : nil }
        commit()
    }

    func delete(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        cancelIgnition(id)
        onRemindersCleared?(id)
        commit()
    }

    func clearCompleted() {
        tasks.removeAll { $0.isDone }
        commit()
    }

    /// Resets streaks and counters. The network and its gallery are kept.
    func resetStats() {
        stats = StartStats()
        rewards.log = []
        rewards.finishes = []
        rewards.startDays = []
        rewards.rareSparks = 0
        rewards.bestStreak = 0
        commit()
    }

    /// Re-announce current state (used at launch to schedule reminders).
    func refreshReminders() { onTasksChanged?(tasks) }

    // MARK: Ignition

    private func scheduleIgnition(_ id: UUID, startedAt: Date) {
        let remaining = startedAt.addingTimeInterval(RewardEngine.config.ignitionDuration).timeIntervalSinceNow
        guard remaining > 0 else { return }
        cancelIgnition(id)
        let work = DispatchWorkItem { [weak self] in
            guard let self, let task = self.tasks.first(where: { $0.id == id }), !task.isDone else { return }
            self.ignitions[id] = nil
            self.now = Date()
            self.ignitionToken &+= 1
            self.onIgnited?(task)
        }
        ignitions[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining, execute: work)
    }

    private func cancelIgnition(_ id: UUID) {
        ignitions.removeValue(forKey: id)?.cancel()
    }

    // MARK: Housekeeping

    private func tick() {
        now = Date()
        ticks += 1
        runBlocks(at: now, save: true)
        if RewardEngine.weekStart(of: now) != rewards.network.weekStart {
            RewardEngine.rollOver(&rewards, now: now)
            commit()
            return
        }
        // Only a limited window of reminders is queued; top it up regularly.
        if ticks % 10 == 0 { onTasksChanged?(tasks) }
    }

    private func commit() {
        trimHistory()
        storage.save(SparkData(tasks: tasks, stats: stats, rewards: rewards))
        onTasksChanged?(tasks)
    }

    private func trimHistory() {
        let cutoff = Date().addingTimeInterval(-Double(RewardEngine.config.logRetentionDays) * 24 * 3600)
        if let first = rewards.log.first, first.date < cutoff { rewards.log.removeAll { $0.date < cutoff } }
        if let first = rewards.finishes.first, first < cutoff { rewards.finishes.removeAll { $0 < cutoff } }
    }
}
