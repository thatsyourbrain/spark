import EventKit
import Foundation

/// One open item from Apple Reminders, copied out of EventKit.
struct ImportedReminder: Sendable {
    var id: String
    var title: String
    var due: DateComponents?
    /// EventKit's priority: 0 none, 1–4 high, 5 medium, 6–9 low.
    var priority: Int
    var listName: String
}

/// Brings open Apple Reminders into Spark. It's a one-way copy: Reminders isn't changed,
/// and importing again only adds what's new.
enum RemindersImport {
    enum Failure: Error { case denied }

    /// Turns a reminder into a Spark task: the list name picks the category when it matches one
    /// ("School", "Work", "Groceries" → Errands…), and the priority becomes #1 / #3 / #5.
    static func task(from reminder: ImportedReminder, defaultHour: Int = 9, calendar: Calendar = .current) -> SparkTask {
        var task = SparkTask(title: reminder.title.trimmingCharacters(in: .whitespacesAndNewlines),
                             due: dueDate(reminder.due, defaultHour: defaultHour, calendar: calendar),
                             category: category(list: reminder.listName, title: reminder.title),
                             priority: priority(fromEventKit: reminder.priority))
        task.sourceID = reminder.id
        return task
    }

    static func priority(fromEventKit value: Int) -> Int? {
        switch value {
        case 1...4: return 1
        case 5: return 3
        case 6...9: return 5
        default: return nil
        }
    }

    static func category(list: String, title: String) -> TaskCategory {
        let words = list.lowercased().split { !$0.isLetter }.map(String.init)
        for word in words {
            if let tagged = CategoryClassifier.tags[word] { return tagged }
        }
        let fromList = CategoryClassifier.classify(list)
        return fromList != .personal ? fromList : CategoryClassifier.classify(title)
    }

    /// A due day without a time lands at the default hour (like typing "tomorrow").
    static func dueDate(_ components: DateComponents?, defaultHour: Int, calendar: Calendar) -> Date? {
        guard var c = components, c.year != nil, c.month != nil, c.day != nil else { return nil }
        if c.hour == nil { c.hour = defaultHour; c.minute = 0 }
        c.calendar = c.calendar ?? calendar
        return calendar.date(from: c)
    }

    /// Asks for Reminders access (the first time) and reads every open reminder.
    static func fetch() async throws -> [ImportedReminder] {
        let store = EKEventStore()
        let granted = try await store.requestFullAccessToReminders()
        guard granted else { throw Failure.denied }
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let items = (reminders ?? []).compactMap { r -> ImportedReminder? in
                    guard let title = r.title, !title.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                    return ImportedReminder(id: r.calendarItemIdentifier, title: title, due: r.dueDateComponents,
                                            priority: r.priority, listName: r.calendar?.title ?? "")
                }
                continuation.resume(returning: items)
            }
        }
    }
}
