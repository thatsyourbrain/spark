import Foundation
import UserNotifications

/// Schedules "it's due" reminders that repeat every 30 minutes until a task is started or done.
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    enum Action: String {
        case start = "SPARK_START"
        case snooze = "SPARK_SNOOZE"
    }

    static let category = "SPARK_TASK"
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

    func configure() {
        center.delegate = self
        registerCategories()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error { NSLog("Spark: notification authorization error: \(error)") }
            if !granted { NSLog("Spark: notifications not authorized") }
        }
    }

    /// (Re)registers the Start / Snooze actions; the snooze label follows settings.
    func registerCategories() {
        let start = UNNotificationAction(identifier: Action.start.rawValue, title: "Start", options: [])
        let label = AppSettings.durationLabel(AppSettings.shared.snoozeMinutes)
        let snooze = UNNotificationAction(identifier: Action.snooze.rawValue, title: "Snooze \(label)", options: [])
        let category = UNNotificationCategory(identifier: Self.category, actions: [start, snooze],
                                              intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
    }

    /// Replaces the whole queue with the soonest upcoming reminders across all tasks.
    func reschedule(_ tasks: [SparkTask]) {
        guard AppSettings.shared.notificationsEnabled else {
            center.removeAllPendingNotificationRequests()
            return
        }
        let now = Date()
        var upcoming: [(task: SparkTask, date: Date, index: Int)] = []

        for task in tasks where task.needsReminders {
            guard let anchor = task.reminderAnchor else { continue }
            var next = anchor
            if next <= now {
                let steps = (now.timeIntervalSince(anchor) / repeatInterval).rounded(.up)
                next = anchor.addingTimeInterval(steps * repeatInterval)
                if next <= now { next = next.addingTimeInterval(repeatInterval) }
            }
            for i in 0..<remindersPerTask {
                let date = next.addingTimeInterval(Double(i) * repeatInterval)
                let index = Int((date.timeIntervalSince(anchor) / repeatInterval).rounded())
                upcoming.append((task, date, index))
            }
        }

        upcoming.sort { $0.date < $1.date }
        center.removeAllPendingNotificationRequests()

        scheduleRecap()
        for item in upcoming.prefix(maxPending - 1) {
            let content = UNMutableNotificationContent()
            content.title = item.task.title
            content.subtitle = Messages.notificationSubtitle(for: item.task)
            content.body = item.index == 0
                ? Messages.dueBody(for: item.task)
                : Messages.nagBody(for: item.task, repeatIndex: item.index,
                                   waited: item.date.timeIntervalSince(item.task.due ?? item.date))
            content.sound = .default
            content.categoryIdentifier = Self.category
            content.threadIdentifier = item.task.id.uuidString
            content.userInfo = ["taskID": item.task.id.uuidString]

            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: item.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let id = "\(item.task.id.uuidString)-\(Int(item.date.timeIntervalSince1970))"
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger)) { error in
                if let error { NSLog("Spark: failed to schedule reminder: \(error)") }
            }
        }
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
