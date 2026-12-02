import Foundation

/// Every bit of personality text in Spark. Add lines to any pool and they'll show up in rotation.
/// `{task}` is replaced with the task title (first letter lowercased).
@MainActor
enum Messages {

    // MARK: Notifications — first reminder, by category

    static let due: [TaskCategory: [String]] = [
        .work: [
            "Time to {task}. Open the file — that's step one.",
            "{Task} is up. Ten focused minutes. Go.",
            "Your inbox can wait. {Task} can't.",
            "Clock in on this one: {task}.",
            "Future-you's performance review says: start now.",
        ],
        .school: [
            "Time to {task}. Open the doc, write one ugly sentence.",
            "Brain on: {task} is due.",
            "Your GPA called. It's about {task}.",
            "Grab a pen. {Task} starts now.",
            "Just the first paragraph. That's all. Promise.",
        ],
        .personal: [
            "This one's for you: {task}.",
            "A little something for future-you: {task}.",
            "{Task} — you said you wanted to. Now's good.",
            "Me-time, scheduled: {task}.",
        ],
        .health: [
            "Body check: time to {task}.",
            "Future-you's knees say thanks in advance. {Task}.",
            "Shoes on. That's the whole first step.",
            "Your health is the project. {Task} now.",
            "Five minutes of {task} beats zero.",
        ],
        .home: [
            "Home quest unlocked: {task}.",
            "Put on a song and {task} before it ends.",
            "Your space, your peace. {Task} time.",
            "{Task}. Tiny chore, big relief.",
        ],
        .errands: [
            "Errand o'clock: {task}.",
            "Keys, wallet, go. {Task}.",
            "Knock out {task} and the rest of the day is yours.",
            "Quick one: {task}.",
        ],
        .money: [
            "Money moment: {task}.",
            "Late fees are not a vibe. {Task}.",
            "Two minutes now saves a headache later: {task}.",
            "Your wallet will thank you. {Task}.",
        ],
        .social: [
            "Someone would love to hear from you: {task}.",
            "Relationships are built in tiny moments. {Task}.",
            "{Task} — it'll make their day.",
            "Quick one for your people: {task}.",
        ],
    ]

    // MARK: Notifications — follow-ups, escalating

    /// Reminders 1–2: still friendly.
    static let nagGentle = [
        "Still on your plate: {task}. Just start.",
        "Hey, {task} is still waiting. Two minutes counts.",
        "Gentle nudge: {task}.",
        "No pressure. (Some pressure.) {Task}.",
        "The hardest part is the first click. {Task}.",
    ]
    /// Reminders 3–5: firmer.
    static let nagFirm = [
        "Okay, real talk: {task}. Start it. Right now.",
        "This is reminder #{n}. {Task} isn't going anywhere.",
        "{Task} has been waiting {wait}. Your move.",
        "Starting badly beats not starting. {Task}.",
        "Snooze is a lie. Start {task}.",
    ]
    /// Reminder 6+: dramatic.
    static let nagDramatic = [
        "{Task} has been waiting {wait}. It's starting to take it personally.",
        "Reminder #{n}. At this point {task} is basically a roommate.",
        "Legend says if you start {task}, the notifications stop.",
        "I'll keep going all day. {Task}. Start. It.",
        "Your streak is watching. {Task}.",
    ]
    /// Extra category flavor mixed into follow-ups.
    static let nagCategory: [TaskCategory: [String]] = [
        .work: ["Your manager won't see this. But they'll see {task}.", "Calendar's still blocked for {task}."],
        .school: ["The deadline is closer than it was 30 minutes ago. {Task}.", "Open the doc. Just open it."],
        .personal: ["You deserve this. {Task}.", "Self-care counts as a task too: {task}."],
        .health: ["Your body's still waiting on {task}.", "Even a little {task} counts."],
        .home: ["The chore isn't getting smaller. {Task}.", "One song. That's all {task} needs."],
        .errands: ["{Task} — in and out, twenty minutes.", "The store's still open. {Task}."],
        .money: ["Future-you's bank account is pleading: {task}.", "Money stuff only gets scarier when ignored. {Task}."],
        .social: ["They'd be happy to hear from you. {Task}.", "It's not awkward. Just {task}."],
    ]

    static let categoryEmoji: [TaskCategory: String] = [
        .work: "💼", .school: "📚", .personal: "✨", .health: "💪",
        .home: "🏠", .errands: "🛒", .money: "💸", .social: "💬",
    ]

    // MARK: In-app

    static let placeholders = [
        "What are you putting off?",
        "What's the thing you keep avoiding?",
        "What's living rent-free in your head?",
        "Name the dragon.",
        "Brain-dump it here…",
        "What would future-you thank you for?",
        "What's been nagging at you?",
    ]

    static let emptyTitles = [
        "Nothing waiting on you.",
        "Clean slate.",
        "All clear. Suspiciously clear.",
        "Inbox zero, life edition.",
        "Nothing here. Go touch grass.",
        "You're all caught up.",
    ]

    static let emptyHints = [
        "Try “essay due friday 3pm”",
        "Try “call mom tomorrow #social”",
        "Try “pay rent on the 1st”",
        "Try “gym tomorrow 7am”",
        "Try “buy groceries this weekend”",
        "Try “email prof tomorrow at noon”",
        "Add #work, #home, #health… to pick a category",
    ]

    static let allClear = ["All clear", "Nothing pending", "Free as a bird", "Zero to-dos"]

    static let addAcks = [
        "Got it.", "Captured.", "Out of your head, onto the list.", "Saved. Now breathe.",
        "Noted.", "On the list.",
    ]

    static let startCheers = [
        "Look at you go.", "That's the hardest part — done.", "Momentum unlocked.",
        "Future-you says thanks.", "Started. That's the win.", "Streak fed. 🔥",
        "You showed up. That's everything.", "Ignition. 🚀",
    ]

    static let startCheersByCategory: [TaskCategory: [String]] = [
        .work: ["Clocked in. 💼", "Deep-work mode: on."],
        .school: ["Brain: engaged. 📚", "Scholar mode activated."],
        .personal: ["Doing it for you. ✨"],
        .health: ["Body says thanks. 💪", "Moving! Love that."],
        .home: ["Nest improvement underway. 🏠"],
        .errands: ["Off you go. 🛒"],
        .money: ["Financially responsible era. 💸"],
        .social: ["Your people will love this. 💬"],
    ]

    static let doneCheers = [
        "Off the list.", "Gone. Poof.", "One less thing.", "Clean.", "Done and dusted.",
        "Crossed off. ✓",
    ]

    // MARK: Picking

    private static var lastPick: [String: String] = [:]

    /// Random line from a pool, avoiding an immediate repeat for the same key.
    static func pick(_ pool: [String], key: String) -> String {
        guard !pool.isEmpty else { return "" }
        var options = pool
        if pool.count > 1, let last = lastPick[key] { options.removeAll { $0 == last } }
        let choice = options.randomElement() ?? pool[0]
        lastPick[key] = choice
        return choice
    }

    static func fill(_ template: String, task: String, n: Int = 0, wait: String = "") -> String {
        let lowered = task.prefix(1).lowercased() + task.dropFirst()
        return template
            .replacingOccurrences(of: "{Task}", with: task)
            .replacingOccurrences(of: "{task}", with: lowered)
            .replacingOccurrences(of: "{n}", with: "\(n)")
            .replacingOccurrences(of: "{wait}", with: wait)
    }

    // MARK: Convenience

    static func dueBody(for task: SparkTask) -> String {
        fill(pick(due[task.category] ?? nagGentle, key: "due.\(task.category.rawValue)"), task: task.title)
    }

    /// `repeatIndex` 1 = the first follow-up after the due time.
    static func nagBody(for task: SparkTask, repeatIndex: Int, waited: TimeInterval) -> String {
        let tier = repeatIndex <= 2 ? nagGentle : repeatIndex <= 5 ? nagFirm : nagDramatic
        let pool = tier + (nagCategory[task.category] ?? [])
        return fill(pick(pool, key: "nag.\(task.id)"), task: task.title, n: repeatIndex + 1, wait: waitString(waited))
    }

    static func notificationSubtitle(for task: SparkTask) -> String {
        let base = "\(categoryEmoji[task.category] ?? "") \(task.category.title)"
        if let due = task.due, let end = task.endsAt {
            return "\(base) · \(DueFormatter.range(from: due, to: end))"
        }
        // Honest, not guilt: just the count, and a smaller way in once it's been put off a few times.
        switch task.snoozeCount {
        case 0: return base
        case 1, 2: return "\(base) · snoozed \(task.snoozeCount)×"
        default: return "\(base) · snoozed \(task.snoozeCount)×. Try just 2 minutes?"
        }
    }

    static func blockStartBody(for task: SparkTask) -> String {
        let end = task.endsAt.map(DueFormatter.time) ?? "the end"
        return "It's on now, until \(end). It's already running in Spark: just begin."
    }

    static func blockEndBody(for task: SparkTask) -> String {
        "Time's up. Done? Check it off. Not quite? Take 30 more minutes."
    }

    static func welcomeBackBody(for task: SparkTask) -> String {
        "Welcome back. This one's still waiting. Starting takes one click."
    }

    static func startCheer(for category: TaskCategory) -> String {
        pick(startCheers + (startCheersByCategory[category] ?? []), key: "start")
    }

    private static func waitString(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(max(minutes, 1)) min" }
        let hours = Double(minutes) / 60
        return hours < 1.5 ? "an hour" : "\(Int(hours.rounded())) hours"
    }

    // MARK: Reward tiers

    static let surgeCheers = [
        "Surge! ⚡︎ That one hit different.",
        "Surge! Your brain liked that one.",
        "⚡︎ Surge. Momentum unlocked.",
        "Big spark! Keep riding it.",
    ]

    static let avoidedCheers = [
        "The one you were dodging. Huge. ⚡︎",
        "You started the hard one. That's the whole game.",
        "Dodged no more. Massive spark. ⚡︎",
        "That one's been waiting. Not anymore.",
    ]

    static let ignitedCheers = [
        "🔥 Ignited. Two minutes in, you're rolling.",
        "🔥 Ignited. The hardest part is behind you.",
        "🔥 Ignited. Keep the fire going.",
        "🔥 Ignited. Look at you, actually doing it.",
    ]

    /// The cheer for a Start, matched to how big the reward was.
    static func startFlash(_ reward: StartReward, for task: SparkTask) -> String {
        switch reward.tier {
        case .rare:
            return "✦ Rare spark! That's \(reward.rareCount) collected."
        case .surge where reward.avoided:
            return pick(avoidedCheers, key: "avoided")
        case .surge:
            return pick(surgeCheers, key: "surge")
        case .normal:
            return startCheer(for: task.category)
        }
    }
}
