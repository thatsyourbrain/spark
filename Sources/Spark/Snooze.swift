import Foundation

/// Honest snoozing: instead of a vague "later", you pick a real moment you'll actually be free.
/// Spark only offers the moments that still make sense at that time of day.
enum SnoozeChoice: String, CaseIterable, Identifiable {
    /// The "Snooze for" length from Settings (1 hour by default).
    case short
    case twoHours
    case afterLunch
    case evening
    case tomorrowMorning

    var id: String { rawValue }

    static let lunchHour = 13
    static let eveningHour = 19

    /// When reminders pick up again.
    func date(from now: Date, shortMinutes: Int, morningHour: Int = 9, calendar: Calendar = .current) -> Date {
        switch self {
        case .short: return now.addingTimeInterval(TimeInterval(shortMinutes * 60))
        case .twoHours: return now.addingTimeInterval(2 * 3600)
        case .afterLunch: return at(Self.lunchHour, on: now, calendar: calendar)
        case .evening: return at(Self.eveningHour, on: now, calendar: calendar)
        case .tomorrowMorning:
            let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
            return at(morningHour, on: tomorrow, calendar: calendar)
        }
    }

    /// Whether it's offered at `now`: no "after lunch" in the afternoon, no "this evening" at night.
    func isOffered(at now: Date, shortMinutes: Int, calendar: Calendar = .current) -> Bool {
        let hour = calendar.component(.hour, from: now)
        switch self {
        case .short: return true
        case .twoHours: return shortMinutes < 120 && hour < 21
        case .afterLunch: return hour < Self.lunchHour - 1
        case .evening: return hour < Self.eveningHour - 1
        case .tomorrowMorning: return true
        }
    }

    func title(shortMinutes: Int, morningHour: Int = 9) -> String {
        switch self {
        case .short: return "In \(AppSettings.durationLabel(shortMinutes))"
        case .twoHours: return "In 2 hours"
        case .afterLunch: return "After lunch (1 PM)"
        case .evening: return "This evening (7 PM)"
        case .tomorrowMorning: return "Tomorrow morning (\(Self.hourLabel(morningHour)))"
        }
    }

    var symbol: String {
        switch self {
        case .short: return "clock"
        case .twoHours: return "clock.arrow.circlepath"
        case .afterLunch: return "fork.knife"
        case .evening: return "moon.stars"
        case .tomorrowMorning: return "sunrise"
        }
    }

    static func offered(at now: Date, shortMinutes: Int, calendar: Calendar = .current) -> [SnoozeChoice] {
        allCases.filter { $0.isOffered(at: now, shortMinutes: shortMinutes, calendar: calendar) }
    }

    static func hourLabel(_ hour: Int) -> String {
        let h = hour % 12 == 0 ? 12 : hour % 12
        return "\(h) \(hour < 12 ? "AM" : "PM")"
    }

    private func at(_ hour: Int, on day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day) ?? day
    }
}
