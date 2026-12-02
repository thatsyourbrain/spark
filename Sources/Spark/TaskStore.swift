import Foundation
import Combine

@MainActor
final class TaskStore: ObservableObject {
    @Published private(set) var tasks: [SparkTask] = []
    @Published private(set) var stats = StartStats()
    /// Ticks every minute so relative due labels and overdue colors stay fresh.
    @Published private(set) var now = Date()

    /// Called after any change so reminders can be rescheduled.
    var onTasksChanged: (([SparkTask]) -> Void)?
    /// Called when a task is freshly started (reward hook).
    var onStarted: ((SparkTask) -> Void)?
    /// Called when a task no longer needs reminders (started/done).
    var onRemindersCleared: ((UUID) -> Void)?

    private let storage = JSONStorage<SparkData>(filename: "tasks.json")
    private var timer: Timer?
    private var ticks = 0

    init() {
        let data = storage.load() ?? SparkData()
        tasks = data.tasks
        stats = data.stats
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    var openTasks: [SparkTask] {
        tasks.filter { !$0.isDone }.sorted { a, b in
            switch (a.due, b.due) {
            case let (x?, y?): return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default: return a.createdAt < b.createdAt
            }
        }
    }

    var streak: Int { stats.currentStreak(at: now) }

    @discardableResult
    func add(_ text: String) -> SparkTask? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed = TaskParser.parse(trimmed)
        let task = SparkTask(title: parsed.title, due: parsed.due, category: parsed.category)
        tasks.append(task)
        commit()
        return task
    }

    func start(_ id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }), !tasks[i].isStarted, !tasks[i].isDone else { return }
        let date = Date()
        tasks[i].startedAt = date
        stats.recordStart(at: date)
        now = date
        onRemindersCleared?(id)
        onStarted?(tasks[i])
        commit()
    }

    func complete(_ id: UUID) {
        guard let i = tasks.firstIndex(where: { $0.id == id }), !tasks[i].isDone else { return }
        tasks[i].completedAt = Date()
        onRemindersCleared?(id)
        commit()
    }

    func snooze(_ id: UUID, for interval: TimeInterval = 3600) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].snoozedUntil = Date().addingTimeInterval(interval)
        onRemindersCleared?(id)
        commit()
    }

    func setCategory(_ id: UUID, to category: TaskCategory) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[i].category = category
        commit()
    }

    func delete(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        onRemindersCleared?(id)
        commit()
    }

    func clearCompleted() {
        tasks.removeAll { $0.isDone }
        commit()
    }

    func resetStats() {
        stats = StartStats()
        commit()
    }

    /// Re-announce current state (used at launch to schedule reminders).
    func refreshReminders() { onTasksChanged?(tasks) }

    private func tick() {
        now = Date()
        ticks += 1
        // Only a limited window of reminders is queued; top it up regularly.
        if ticks % 10 == 0 { onTasksChanged?(tasks) }
    }

    private func commit() {
        storage.save(SparkData(tasks: tasks, stats: stats))
        onTasksChanged?(tasks)
    }
}
