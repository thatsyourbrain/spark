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
    /// For a time block ("2–4pm"): when it ends. `due` is when it begins.
    var endsAt: Date?
    /// How many times it's been snoozed (shown honestly, never as guilt).
    var snoozeCount = 0
    /// The Apple Reminders item this came from, so importing twice doesn't duplicate it.
    var sourceID: String?

    init(title: String, due: Date?, category: TaskCategory = .personal, priority: Int? = nil, endsAt: Date? = nil) {
        self.title = title
        self.due = due
        self.category = category
        self.priority = priority
        if let due, let endsAt, endsAt > due { self.endsAt = endsAt }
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
        endsAt = try? c.decodeIfPresent(Date.self, forKey: .endsAt)
        snoozeCount = (try? c.decodeIfPresent(Int.self, forKey: .snoozeCount)).flatMap { $0 } ?? 0
        sourceID = try? c.decodeIfPresent(String.self, forKey: .sourceID)
    }

    var isStarted: Bool { startedAt != nil }
    var isDone: Bool { completedAt != nil }

    /// A task with a start and an end time ("gym 5–6pm"). It runs by itself at the start time.
    var isBlock: Bool { due != nil && endsAt != nil }

    /// Inside its time block and not checked off yet.
    func isRunning(at now: Date) -> Bool {
        guard let due, let endsAt, !isDone else { return false }
        return due <= now && now < endsAt
    }

    /// A time block that began running at its start time (rather than by pressing Start).
    var ranByItself: Bool { isBlock && startedAt != nil && startedAt == due }

    /// Its block is over but it hasn't been checked off.
    func hasEnded(at now: Date) -> Bool {
        guard let endsAt, !isDone else { return false }
        return now >= endsAt
    }

    /// Repeating nudges keep firing until the task is started or done.
    /// Time blocks get a "starting now" and a "time's up" notice instead.
    var needsReminders: Bool { due != nil && !isStarted && !isDone && !isBlock }

    /// The moment the reminder cadence is anchored to.
    var reminderAnchor: Date? { snoozedUntil ?? due }

    func isOverdue(at now: Date) -> Bool {
        if isBlock { return hasEnded(at: now) }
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
        "\(day(date, now: now, calendar: calendar)) \(time(date))"
    }

    /// "Today 2:00–4:00 PM" (the AM/PM is said once when both ends share it).
    static func range(from start: Date, to end: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let a = time(start), b = time(end)
        guard calendar.isDate(start, inSameDayAs: end) else {
            return "\(string(for: start, now: now, calendar: calendar)) – \(string(for: end, now: now, calendar: calendar))"
        }
        var first = a
        if let ra = a.range(of: #"\s[^\d\s:.]+$"#, options: .regularExpression),
           let rb = b.range(of: #"\s[^\d\s:.]+$"#, options: .regularExpression),
           a[ra] == b[rb] {
            first = String(a[..<ra.lowerBound])
        }
        return "\(day(start, now: now, calendar: calendar)) \(first)–\(b)"
    }

    static func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// "1h 20m", "45m", "under a minute".
    static func remaining(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded(.up))
        if minutes < 1 { return "under a minute" }
        if minutes < 60 { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    private static func day(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 99
        if days > 0 && days < 7 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())),"
    }
}
