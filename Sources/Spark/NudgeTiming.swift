import AppKit
import EventKit

/// Picks *when* a nudge lands: not in the middle of a meeting, not to an empty room.
@MainActor
final class NudgeTiming {
    static let shared = NudgeTiming()

    /// Idle this long and you're "away".
    nonisolated static let awayAfter: TimeInterval = 5 * 60

    private let events = EKEventStore()
    private var changeObserver: NSObjectProtocol?
    /// Called when the calendar changes (so reminders can be re-timed around new meetings).
    var onCalendarChanged: (() -> Void)?

    var calendarAccess: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }
    var canReadCalendar: Bool { calendarAccess == .fullAccess }

    /// Asks once for calendar access (only while "Hold during meetings" is on).
    func requestCalendarAccessIfNeeded(completion: (@MainActor (Bool) -> Void)? = nil) {
        guard calendarAccess == .notDetermined else {
            completion?(canReadCalendar)
            return
        }
        events.requestFullAccessToEvents { granted, _ in
            Task { @MainActor in
                if granted { self.watchCalendar() }
                completion?(granted)
            }
        }
    }

    func watchCalendar() {
        guard changeObserver == nil, canReadCalendar else { return }
        changeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: events, queue: .main) { _ in
            Task { @MainActor in self.onCalendarChanged?() }
        }
    }

    /// Times you're in a meeting: timed (not all-day) events you haven't declined and that show you as busy.
    func busyIntervals(from start: Date, to end: Date) -> [DateInterval] {
        guard canReadCalendar, end > start else { return [] }
        let predicate = events.predicateForEvents(withStart: start, end: end, calendars: nil)
        return events.events(matching: predicate).compactMap { event in
            guard !event.isAllDay, event.availability != .free, event.status != .canceled,
                  event.endDate > event.startDate else { return nil }
            let declined = event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } ?? false
            return declined ? nil : DateInterval(start: event.startDate, end: event.endDate)
        }
    }

    /// Seconds since the last keyboard, mouse or trackpad input (locked or asleep counts as idle).
    nonisolated static func idleSeconds() -> TimeInterval {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    /// Moves a moment that falls inside a meeting to just after it ends (and past any meeting right after).
    nonisolated static func shift(_ date: Date, outOf busy: [DateInterval]) -> Date {
        var result = date
        var moved = true
        var guardCount = 0
        while moved && guardCount < 50 {
            moved = false
            guardCount += 1
            for interval in busy where interval.start <= result && result < interval.end {
                result = interval.end.addingTimeInterval(60)
                moved = true
            }
        }
        return result
    }
}
