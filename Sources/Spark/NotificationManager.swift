import Foundation
import UserNotifications

/// Schedules "it's due" reminders that repeat every 30 minutes until a task is started or done.
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    enum Action: String {
        case start = "SPARK_START"
        /// Old single snooze (still answers notifications delivered before the update).
        case snooze = "SPARK_SNOOZE"
        case done = "SPARK_DONE"
        case extend = "SPARK_EXTEND"
    }

    nonisolated static let snoozePrefix = "SPARK_SNOOZE_"
    static let category = "SPARK_TASK"
    static let blockStartCategory = "SPARK_BLOCK_START"
    static let blockEndCategory = "SPARK_BLOCK_END"
    /// "+30 min" on a time block's time's-up notice.
    static let extendBy: TimeInterval = 30 * 60

    var repeatInterval: TimeInterval { TimeInterval(AppSettings.shared.repeatMinutes * 60) }
    /// macOS keeps at most 64 pending requests per app; leave some headroom.
    private let maxPending = 60
    private let remindersPerTask = 8

    private let center = UNUserNotificationCenter.current()

    /// (actionIdentifier, taskID). Default taps arrive with UNNotificationDefaultActionIdentifier.
    var onResponse: ((String, UUID?) -> Void)?
    /// The Sunday-evening recap (date, title, body), rebuilt whenever the queue is.
    var recapProvider: (() -> (date: Date, title: String, body: String)?)?
    static let recapID = "spark-weekly-recap"

    /// The latest tasks (so the queue can be rebuilt when you come back or the calendar changes).
    private var lastTasks: [SparkTask] = []
    /// True while you're away from the Mac (and "Wait until I'm back" is on).
    private(set) var isAway = false
    /// After a welcome-back nudge, the next regular one waits a full interval.
    private var quietUntil: Date?
    private var awayTimer: Timer?

    func configure() {
        center.delegate = self
        registerCategories()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error { NSLog("Spark: notification authorization error: \(error)") }
            if !granted { NSLog("Spark: notifications not authorized") }
            Task { @MainActor in
                // Ask for the calendar only after notifications, so the two prompts don't stack.
                if AppSettings.shared.holdDuringMeetings {
                    NudgeTiming.shared.requestCalendarAccessIfNeeded { _ in self.reschedule(self.lastTasks) }
                }
            }
        }
        NudgeTiming.shared.watchCalendar()
        NudgeTiming.shared.onCalendarChanged = { [weak self] in
            guard let self else { return }
            self.reschedule(self.lastTasks)
        }
        awayTimer?.invalidate()
        awayTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkAway(idle: NudgeTiming.idleSeconds()) }
        }
    }

    // MARK: Categories

    /// The snooze choices that make sense for a notice landing at `date`.
    static func snoozeCategory(for date: Date, shortMinutes: Int) -> String {
        "SPARK_NUDGE_" + SnoozeChoice.offered(at: date, shortMinutes: shortMinutes).map(\.rawValue).joined(separator: "_")
    }

    /// (Re)registers every action set; snooze labels follow settings.
    func registerCategories() {
        let settings = AppSettings.shared
        let short = settings.snoozeMinutes
        let start = UNNotificationAction(identifier: Action.start.rawValue, title: "Start", options: [])
        func snooze(_ choice: SnoozeChoice) -> UNNotificationAction {
            UNNotificationAction(identifier: Self.snoozePrefix + choice.rawValue,
                                 title: "Snooze: " + choice.title(shortMinutes: short, morningHour: settings.defaultHour),
                                 options: [])
        }
        var categories: Set<UNNotificationCategory> = []
        // One category per distinct set of snooze choices across the day.
        var seen: Set<String> = []
        let today = Calendar.current.startOfDay(for: Date())
        for hour in 0..<24 {
            let date = today.addingTimeInterval(TimeInterval(hour * 3600))
            let id = Self.snoozeCategory(for: date, shortMinutes: short)
            guard seen.insert(id).inserted else { continue }
            let choices = SnoozeChoice.offered(at: date, shortMinutes: short)
            categories.insert(UNNotificationCategory(identifier: id, actions: [start] + choices.map(snooze),
                                                     intentIdentifiers: [], options: []))
        }
        categories.insert(UNNotificationCategory(identifier: Self.category, actions: [start, snooze(.short), snooze(.tomorrowMorning)],
                                                 intentIdentifiers: [], options: []))
        let done = UNNotificationAction(identifier: Action.done.rawValue, title: "Mark Done", options: [])
        let more = UNNotificationAction(identifier: Action.extend.rawValue, title: "Need 30 more min", options: [])
        categories.insert(UNNotificationCategory(identifier: Self.blockEndCategory, actions: [done, more],
                                                 intentIdentifiers: [], options: []))
        categories.insert(UNNotificationCategory(identifier: Self.blockStartCategory, actions: [done],
                                                 intentIdentifiers: [], options: []))
        center.setNotificationCategories(categories)
    }

    // MARK: Planning

    struct Planned: Equatable {
        enum Kind: Equatable { case nudge, blockStart, blockEnd }
        let taskID: UUID
        let date: Date
        /// 0 = the first "it's due" nudge, 1+ = follow-ups.
        let index: Int
        let kind: Kind
    }

    /// Decides every upcoming notice. Pure, so the self-test can check it.
    /// - Nudges repeat every `interval` from the due (or snooze) time until the task is started.
    /// - A nudge that lands in a meeting moves to just after it; several collapse into one.
    /// - While you're away there are no nudges (you get one when you're back).
    /// - Time blocks get "starting now" and "time's up" notices instead.
    nonisolated static func plan(_ tasks: [SparkTask], now: Date, interval: TimeInterval, perTask: Int,
                                 busy: [DateInterval] = [], away: Bool = false, quietUntil: Date? = nil) -> [Planned] {
        var out: [Planned] = []
        for task in tasks where !task.isDone {
            if task.isBlock, let due = task.due, let end = task.endsAt {
                if !task.isStarted, due > now { out.append(Planned(taskID: task.id, date: due, index: 0, kind: .blockStart)) }
                if end > now { out.append(Planned(taskID: task.id, date: end, index: 0, kind: .blockEnd)) }
                continue
            }
            guard task.needsReminders, !away, let anchor = task.reminderAnchor else { continue }
            var next = anchor
            if next <= now {
                let steps = (now.timeIntervalSince(anchor) / interval).rounded(.up)
                next = anchor.addingTimeInterval(steps * interval)
                if next <= now { next = next.addingTimeInterval(interval) }
            }
            var used: Set<Int> = []
            for i in 0..<perTask {
                let planned = next.addingTimeInterval(Double(i) * interval)
                let index = Int((planned.timeIntervalSince(anchor) / interval).rounded())
                let date = NudgeTiming.shift(planned, outOf: busy)
                if let quietUntil, date < quietUntil { continue }
                guard used.insert(Int(date.timeIntervalSince1970 / 60)).inserted else { continue }
                out.append(Planned(taskID: task.id, date: date, index: index, kind: .nudge))
            }
        }
        return out.sorted { $0.date < $1.date }
    }

    /// Replaces the whole queue with the soonest upcoming notices across all tasks.
    func reschedule(_ tasks: [SparkTask]) {
        lastTasks = tasks
        sweepDelivered(openTaskIDs: Set(tasks.filter { !$0.isDone }.map(\.id)))
        guard AppSettings.shared.notificationsEnabled else {
            center.removeAllPendingNotificationRequests()
            return
        }
        let now = Date()
        if let q = quietUntil, q <= now { quietUntil = nil }
        let interval = repeatInterval
        var plan = Self.plan(tasks, now: now, interval: interval, perTask: remindersPerTask,
                             away: isAway, quietUntil: quietUntil)
        if AppSettings.shared.holdDuringMeetings, NudgeTiming.shared.canReadCalendar,
           let last = plan.last?.date {
            let horizon = min(last, now.addingTimeInterval(14 * 24 * 3600)).addingTimeInterval(6 * 3600)
            let busy = NudgeTiming.shared.busyIntervals(from: now.addingTimeInterval(-12 * 3600), to: horizon)
            if !busy.isEmpty {
                plan = Self.plan(tasks, now: now, interval: interval, perTask: remindersPerTask,
                                 busy: busy, away: isAway, quietUntil: quietUntil)
            }
        }
        center.removeAllPendingNotificationRequests()
        scheduleRecap()

        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for item in plan.prefix(maxPending - 1) {
            guard let task = byID[item.taskID] else { continue }
            let content = UNMutableNotificationContent()
            content.title = task.title
            content.subtitle = Messages.notificationSubtitle(for: task)
            switch item.kind {
            case .nudge:
                content.body = item.index == 0
                    ? Messages.dueBody(for: task)
                    : Messages.nagBody(for: task, repeatIndex: item.index,
                                       waited: item.date.timeIntervalSince(task.due ?? item.date))
                content.categoryIdentifier = Self.snoozeCategory(for: item.date, shortMinutes: AppSettings.shared.snoozeMinutes)
            case .blockStart:
                content.body = Messages.blockStartBody(for: task)
                content.categoryIdentifier = Self.blockStartCategory
            case .blockEnd:
                content.body = Messages.blockEndBody(for: task)
                content.categoryIdentifier = Self.blockEndCategory
            }
            content.sound = .default
            content.threadIdentifier = task.id.uuidString
            content.userInfo = ["taskID": task.id.uuidString]

            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let id = "\(task.id.uuidString)-\(item.kind)-\(Int(item.date.timeIntervalSince1970))"
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                if let error { NSLog("Spark: failed to schedule reminder: \(error)") }
            }
        }
    }

    // MARK: Responses

    /// What a tap on a notification (or one of its buttons) should do.
    enum Route: Equatable {
        case start(UUID), done(UUID), extend(UUID), snooze(UUID, Date)
        case open
        /// The task was already checked off (e.g. an old notification): say so, don't act.
        case alreadyDone
        /// The task no longer exists.
        case gone
    }

    nonisolated static func route(action: String, taskID: UUID?, tasks: [SparkTask], now: Date,
                                  shortMinutes: Int, morningHour: Int) -> Route {
        let acts = action.hasPrefix(snoozePrefix)
            || [Action.start.rawValue, Action.done.rawValue, Action.extend.rawValue, Action.snooze.rawValue].contains(action)
        guard let taskID else { return .open }
        guard let task = tasks.first(where: { $0.id == taskID }) else { return .gone }
        if task.isDone { return .alreadyDone }
        guard acts else { return .open }
        switch action {
        case Action.start.rawValue: return .start(taskID)
        case Action.done.rawValue: return .done(taskID)
        case Action.extend.rawValue: return .extend(taskID)
        case Action.snooze.rawValue: return .snooze(taskID, now.addingTimeInterval(TimeInterval(shortMinutes * 60)))
        default:
            let raw = String(action.dropFirst(snoozePrefix.count))
            guard let choice = SnoozeChoice(rawValue: raw) else { return .open }
            return .snooze(taskID, choice.date(from: now, shortMinutes: shortMinutes, morningHour: morningHour))
        }
    }

    /// Delivered notifications that are now stale: their task is done or deleted.
    nonisolated static func staleDelivered(_ delivered: [(id: String, taskID: UUID?)], openTaskIDs: Set<UUID>) -> [String] {
        delivered.compactMap { item in
            guard let taskID = item.taskID else { return nil }   // the weekly recap etc.
            return openTaskIDs.contains(taskID) ? nil : item.id
        }
    }

    /// Removes notifications for finished or deleted tasks from Notification Center.
    func sweepDelivered(openTaskIDs: Set<UUID>) {
        center.getDeliveredNotifications { delivered in
            let items = delivered.map { n in
                (id: n.request.identifier,
                 taskID: (n.request.content.userInfo["taskID"] as? String).flatMap(UUID.init(uuidString:)))
            }
            let stale = NotificationManager.staleDelivered(items, openTaskIDs: openTaskIDs)
            if !stale.isEmpty { UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: stale) }
        }
    }

    // MARK: Away from the Mac

    /// The task to bring up when you come back: the most important one that's waiting.
    nonisolated static func welcomeBackTask(_ tasks: [SparkTask], now: Date) -> SparkTask? {
        tasks.filter { $0.needsReminders && ($0.reminderAnchor ?? now) <= now }
            .min { a, b in
                let ra = a.priority ?? 6, rb = b.priority ?? 6
                return ra != rb ? ra < rb : (a.due ?? now) < (b.due ?? now)
            }
    }

    /// Goes "away" after 5 idle minutes (nudges pause). On return, one nudge for what's waiting.
    func checkAway(idle: TimeInterval, now: Date = Date()) {
        let away = AppSettings.shared.waitWhenAway && idle >= NudgeTiming.awayAfter
        guard away != isAway else { return }
        isAway = away
        if !away, AppSettings.shared.notificationsEnabled, let task = Self.welcomeBackTask(lastTasks, now: now) {
            let content = UNMutableNotificationContent()
            content.title = task.title
            content.subtitle = Messages.notificationSubtitle(for: task)
            content.body = Messages.welcomeBackBody(for: task)
            content.sound = .default
            content.categoryIdentifier = Self.snoozeCategory(for: now, shortMinutes: AppSettings.shared.snoozeMinutes)
            content.threadIdentifier = task.id.uuidString
            content.userInfo = ["taskID": task.id.uuidString]
            center.add(UNNotificationRequest(identifier: "spark-back-\(UUID().uuidString)", content: content, trigger: nil))
            quietUntil = now.addingTimeInterval(repeatInterval)
        }
        reschedule(lastTasks)
    }

    private func scheduleRecap() {
        guard let recap = recapProvider?() else { return }
        let content = UNMutableNotificationContent()
        content.title = recap.title
        content.body = recap.body
        content.sound = .default
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: recap.date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        center.add(UNNotificationRequest(identifier: Self.recapID, content: content, trigger: trigger)) { error in
            if let error { NSLog("Spark: failed to schedule recap: \(error)") }
        }
    }

    /// Fires a sample reminder in two seconds (from Settings).
    func sendTest() {
        let sample = SparkTask(title: "Try Spark's reminders", due: Date(), category: TaskCategory.allCases.randomElement() ?? .personal)
        let content = UNMutableNotificationContent()
        content.title = sample.title
        content.subtitle = Messages.notificationSubtitle(for: sample)
        content.body = Messages.dueBody(for: sample)
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        center.add(UNNotificationRequest(identifier: "spark-test-\(UUID().uuidString)", content: content, trigger: trigger))
    }

    /// Clears reminders for a task that's already sitting in Notification Center.
    func clearDelivered(for taskID: UUID) {
        let key = taskID.uuidString
        center.getDeliveredNotifications { delivered in
            let ids = delivered
                .filter { ($0.request.content.userInfo["taskID"] as? String) == key }
                .map { $0.request.identifier }
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let id = (response.notification.request.content.userInfo["taskID"] as? String).flatMap(UUID.init(uuidString:))
        Task { @MainActor in
            self.onResponse?(action, id)
            completionHandler()
        }
    }
}
