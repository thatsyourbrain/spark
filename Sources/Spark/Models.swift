import Foundation

/// A single thing the user is putting off.
struct SparkTask: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var due: Date?
    var createdAt = Date()
    var startedAt: Date?
    var completedAt: Date?
    /// When set, reminders resume from this moment instead of `due`.
    var snoozedUntil: Date?
    var category: TaskCategory = .personal
    /// Optional rank within its tag: 1 = most important … 5 = least. Set with "#1"–"#5".
    var priority: Int?

    init(title: String, due: Date?, category: TaskCategory = .personal, priority: Int? = nil) {
        self.title = title
        self.due = due
        self.category = category
        self.priority = priority
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        title = try c.decode(String.self, forKey: .title)
        due = try c.decodeIfPresent(Date.self, forKey: .due)
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        snoozedUntil = try c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        category = (try? c.decodeIfPresent(TaskCategory.self, forKey: .category)) ?? CategoryClassifier.classify(title)
        priority = (try? c.decodeIfPresent(Int.self, forKey: .priority)).flatMap { $0 }.flatMap { (1...5).contains($0) ? $0 : nil }
    }

    var isStarted: Bool { startedAt != nil }
    var isDone: Bool { completedAt != nil }

    /// Reminders keep firing until the task is started or done.
    var needsReminders: Bool { due != nil && !isStarted && !isDone }

    /// The moment the reminder cadence is anchored to.
    var reminderAnchor: Date? { snoozedUntil ?? due }

    func isOverdue(at now: Date) -> Bool {
        guard let due, !isStarted, !isDone else { return false }
        return due < now
    }
}

/// Rewards are for *starting*, so the streak counts days on which you started something.
struct StartStats: Codable, Equatable {
    var streakDays = 0
    var lastStartDay: Date?
    var totalStarts = 0

    /// Streak as it stands today: it lapses if yesterday had no start.
    func currentStreak(at now: Date, calendar: Calendar = .current) -> Int {
        guard let last = lastStartDay else { return 0 }
        let days = calendar.dateComponents([.day],
                                           from: calendar.startOfDay(for: last),
                                           to: calendar.startOfDay(for: now)).day ?? 0
        return days <= 1 ? streakDays : 0
    }

    mutating func recordStart(at now: Date, calendar: Calendar = .current) {
        if let last = lastStartDay {
            let days = calendar.dateComponents([.day],
                                               from: calendar.startOfDay(for: last),
                                               to: calendar.startOfDay(for: now)).day ?? 0
            if days == 1 { streakDays += 1 } else if days > 1 { streakDays = 1 }
            if streakDays == 0 { streakDays = 1 }
        } else {
            streakDays = 1
        }
        lastStartDay = now
        totalStarts += 1
    }
}

/// Everything persisted to disk.
struct SparkData: Codable {
    var version = 2
    var tasks: [SparkTask] = []
    var stats = StartStats()
    var rewards = RewardState()

    init(tasks: [SparkTask] = [], stats: StartStats = StartStats(), rewards: RewardState = RewardState()) {
        self.tasks = tasks
        self.stats = stats
        self.rewards = rewards
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
        tasks = try c.decodeIfPresent([SparkTask].self, forKey: .tasks) ?? []
        stats = (try? c.decodeIfPresent(StartStats.self, forKey: .stats)) ?? StartStats()
        // Files from before the reward system get their history rebuilt from the tasks.
        rewards = (try? c.decodeIfPresent(RewardState.self, forKey: .rewards))
            ?? RewardState.migrated(tasks: tasks, stats: stats)
        version = 2
    }
}

enum DueFormatter {
    static func string(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "Today \(time)" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow \(time)" }
        if calendar.isDateInYesterday(date) { return "Yesterday \(time)" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 99
        if days > 0 && days < 7 {
            return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
        }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())), \(time)"
    }
}
