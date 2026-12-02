import Foundation

struct ParsedTask: Equatable {
    var title: String
    var due: Date?
    var category: TaskCategory = .personal
    var priority: Int?
}

/// Turns "remember to email Kelly by tomorrow" into ("Email Kelly", tomorrow 9:00).
enum TaskParser {
    /// Hour used when the text names a day but no time.
    static var defaultHour = 9

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue)

    private static let leadingFiller = try! NSRegularExpression(
        pattern: #"^\s*(please\s+)?(remember\s+to|remind\s+me\s+to|don'?t\s+forget\s+to|i\s+need\s+to|i\s+have\s+to|i\s+should|i\s+must|need\s+to|have\s+to|gotta|must|todo:?|to\s*do:?)\s+"#,
        options: [.caseInsensitive])

    private static let trailingConnector = try! NSRegularExpression(
        pattern: #"\s*\b(by|on|at|before|due|until|till|for|from|in|this|next|the)\s*[,.;:-]*\s*$"#,
        options: [.caseInsensitive])

    private static let leadingConnector = try! NSRegularExpression(
        pattern: #"^\s*[,.;:-]*\s*\b(by|on|at|before|due|until|till)\b\s*"#,
        options: [.caseInsensitive])

    /// Signals that the matched date text mentions a specific time of day.
    private static let timeHint = try! NSRegularExpression(
        pattern: #"\d{1,2}\s*(:\d{2})?\s*(am|pm|a\.m\.|p\.m\.)|\d{1,2}:\d{2}|\b(noon|midday|midnight|morning|afternoon|evening|tonight|night|lunch|hour|hours|minute|minutes|mins?)\b|\bat\s+\d"#,
        options: [.caseInsensitive])

    /// "#1" (most important) to "#5" (least), as its own word.
    private static let priorityTag = try! NSRegularExpression(pattern: #"(?<![\w#])#([1-5])(?![\w])"#)

    /// Pulls a "#1"–"#5" rank out of the text.
    static func extractPriority(from text: String) -> (Int?, String) {
        let ns = text as NSString
        guard let match = priorityTag.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return (nil, text)
        }
        return (Int(ns.substring(with: match.range(at: 1))), ns.replacingCharacters(in: match.range, with: " "))
    }

    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> ParsedTask {
        let (priority, unranked) = extractPriority(from: raw)
        let (taggedCategory, untagged) = CategoryClassifier.extractTag(from: unranked)
        let text = untagged.trimmingCharacters(in: .whitespacesAndNewlines)
        let ns = text as NSString
        var due: Date?
        var title = text

        if let (range, date) = findDate(in: text, now: now, calendar: calendar) {
            let matched = ns.substring(with: range)
            due = hasExplicitTime(matched) ? date : atDefaultHour(date, now: now, calendar: calendar)

            var before = ns.substring(to: range.location)
            var after = ns.substring(from: range.location + range.length)
            before = strip(trailingConnector, from: before, repeatedly: true)
            after = strip(leadingConnector, from: after, repeatedly: false)
            title = "\(before) \(after)"
        }

        title = strip(leadingFiller, from: title, repeatedly: false)
        title = cleanup(title)
        if title.isEmpty { title = cleanup(text) }
        let category = taggedCategory ?? CategoryClassifier.classify(text)
        return ParsedTask(title: title, due: due, category: category, priority: priority)
    }

    /// NSDataDetector first, then a few common phrases it doesn't understand.
    private static func findDate(in text: String, now: Date, calendar: Calendar) -> (NSRange, Date)? {
        let full = NSRange(location: 0, length: (text as NSString).length)
        if let match = detector?.firstMatch(in: text, options: [], range: full), let date = match.date {
            // "due friday at 3pm" comes back as a range starting now; the deadline is its end.
            let end = match.duration > 0 ? date.addingTimeInterval(match.duration) : date
            return (match.range, end)
        }
        for (regex, resolve) in fallbacks {
            if let m = regex.firstMatch(in: text, range: full),
               let date = resolve((text as NSString).substring(with: m.range).lowercased(), now, calendar) {
                return (m.range, date)
            }
        }
        return nil
    }

    private typealias Resolver = (String, Date, Calendar) -> Date?

    private static let fallbacks: [(NSRegularExpression, Resolver)] = [
        (try! NSRegularExpression(pattern: #"\bnext\s+week\b"#, options: .caseInsensitive), { _, now, cal in
            cal.nextDate(after: now, matching: DateComponents(weekday: 2), matchingPolicy: .nextTime)
        }),
        (try! NSRegularExpression(pattern: #"\b(this\s+)?weekend\b"#, options: .caseInsensitive), { _, now, cal in
            cal.isDateInWeekend(now) ? now : cal.nextDate(after: now, matching: DateComponents(weekday: 7), matchingPolicy: .nextTime)
        }),
        (try! NSRegularExpression(pattern: #"\bend\s+of\s+(the\s+)?week\b"#, options: .caseInsensitive), { _, now, cal in
            cal.weekday(6, onOrAfter: now)
        }),
        (try! NSRegularExpression(pattern: #"\bend\s+of\s+(the\s+)?month\b"#, options: .caseInsensitive), { _, now, cal in
            guard let month = cal.dateInterval(of: .month, for: now) else { return nil }
            return month.end.addingTimeInterval(-1)
        }),
        (try! NSRegularExpression(pattern: #"\bthe\s+\d{1,2}(st|nd|rd|th)\b"#, options: .caseInsensitive), { s, now, cal in
            guard let day = Int(s.filter(\.isNumber)), (1...31).contains(day) else { return nil }
            return cal.nextDate(after: cal.startOfDay(for: now).addingTimeInterval(-1),
                                matching: DateComponents(day: day), matchingPolicy: .previousTimePreservingSmallerComponents)
        }),
    ]

    private static func hasExplicitTime(_ s: String) -> Bool {
        timeHint.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }

    private static func atDefaultHour(_ date: Date, now: Date, calendar: Calendar) -> Date {
        var c = calendar.dateComponents([.year, .month, .day], from: date)
        c.hour = defaultHour
        c.minute = 0
        let result = calendar.date(from: c) ?? date
        // "today" after 9am shouldn't be instantly overdue: use the next whole hour.
        if result < now && calendar.isDate(result, inSameDayAs: now) {
            let next = calendar.dateInterval(of: .hour, for: now)?.end ?? now.addingTimeInterval(3600)
            return next
        }
        return result
    }

    private static func strip(_ regex: NSRegularExpression, from s: String, repeatedly: Bool) -> String {
        var current = s
        while true {
            let range = NSRange(location: 0, length: (current as NSString).length)
            let next = regex.stringByReplacingMatches(in: current, range: range, withTemplate: "")
            if next == current || !repeatedly { return next }
            current = next
        }
    }

    private static func cleanup(_ s: String) -> String {
        var out = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        out = out.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:-–—")))
        if let first = out.first, first.isLowercase {
            out = first.uppercased() + out.dropFirst()
        }
        return out
    }
}

private extension Calendar {
    /// The given weekday (1 = Sunday) today or later.
    func weekday(_ weekday: Int, onOrAfter date: Date) -> Date? {
        if component(.weekday, from: date) == weekday { return date }
        return nextDate(after: date, matching: DateComponents(weekday: weekday), matchingPolicy: .nextTime)
    }
}
