import Foundation

struct ParsedTask: Equatable {
    var title: String
    var due: Date?
    var category: TaskCategory = .personal
    var priority: Int?
    /// Set for a time block ("2–4pm"); `due` is then its start.
    var endsAt: Date?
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

    /// "2-4pm", "2pm to 4:30pm", "from 9 to 5", "between 1 and 3pm", "14:00–16:00".
    private static let timeRange = try! NSRegularExpression(
        pattern: #"(?:\b(from|between|at)\s+)?\b(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?\s*(?:-|–|—|\bto\b|\buntil\b|\btill\b|\band\b)\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm|a\.m\.|p\.m\.)?(?![\w:])"#,
        options: [.caseInsensitive])

    /// Finds a start–end time range. Returns minutes after midnight (the end may pass midnight)
    /// and the text with the range taken out.
    static func extractTimeRange(from text: String) -> (start: Int, end: Int, remaining: String)? {
        let ns = text as NSString
        for m in timeRange.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r).lowercased()
            }
            guard let h1 = group(2).flatMap(Int.init), let h2 = group(5).flatMap(Int.init) else { continue }
            let m1 = group(3).flatMap(Int.init) ?? 0, m2 = group(6).flatMap(Int.init) ?? 0
            let ap1 = group(4).map { $0.hasPrefix("p") }, ap2 = group(7).map { $0.hasPrefix("p") }
            let lead = group(1)
            // Bare numbers ("chapters 1-2") are only a time with am/pm, minutes, or "from"/"between".
            guard ap1 != nil || ap2 != nil || group(3) != nil || group(6) != nil
                    || lead == "from" || lead == "between" else { continue }
            guard (0...23).contains(h1), (0...23).contains(h2), m1 < 60, m2 < 60 else { continue }
            if lead == nil, group(0).map({ $0.contains(" and ") }) == true { continue }

            func to24(_ h: Int, pm: Bool) -> Int { h == 12 ? (pm ? 12 : 0) : (pm ? h + 12 : h) }
            /// No am/pm: 24-hour if it's above 12, otherwise the usual waking hours (8–11 am, 12–7 pm).
            func guess(_ h: Int) -> Int { h > 12 || h == 0 ? h : (h < 8 ? h + 12 : h) }

            var start: Int, end: Int
            switch (ap1, ap2) {
            case let (p1?, p2?):
                start = to24(h1, pm: p1) * 60 + m1; end = to24(h2, pm: p2) * 60 + m2
            case let (nil, p2?):
                end = to24(h2, pm: p2) * 60 + m2
                start = to24(h1, pm: p2) * 60 + m1
                if start >= end, h1 <= 12 { start = to24(h1, pm: !p2) * 60 + m1 }     // "11-1pm" → 11am
            case let (p1?, nil):
                start = to24(h1, pm: p1) * 60 + m1
                end = to24(h2, pm: p1) * 60 + m2
                if end <= start, h2 <= 12 { end = to24(h2, pm: !p1) * 60 + m2 }       // "10am-2" → 2pm
            case (nil, nil):
                start = guess(h1) * 60 + m1
                end = guess(h2) * 60 + m2
                if end <= start, h2 < 12 { end += 12 * 60 }
            }
            if end <= start { end += 24 * 60 }                                        // "10pm-1am"
            guard end - start <= 16 * 60 else { continue }
            return (start, end, ns.replacingCharacters(in: m.range, with: " "))
        }
        return nil
    }

    static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> ParsedTask {
        let (priority, unranked) = extractPriority(from: raw)
        let (taggedCategory, untagged) = CategoryClassifier.extractTag(from: unranked)
        let original = untagged.trimmingCharacters(in: .whitespacesAndNewlines)
        let block = extractTimeRange(from: original)
        let text = block.map { cleanSpaces($0.remaining) } ?? original
        let ns = text as NSString
        var due: Date?
        var endsAt: Date?
        var day: Date?
        var title = text

        if let (range, date) = findDate(in: text, now: now, calendar: calendar) {
            let matched = ns.substring(with: range)
            day = date
            due = hasExplicitTime(matched) ? date : atDefaultHour(date, now: now, calendar: calendar)

            var before = ns.substring(to: range.location)
            var after = ns.substring(from: range.location + range.length)
            before = strip(trailingConnector, from: before, repeatedly: true)
            after = strip(leadingConnector, from: after, repeatedly: false)
            title = "\(before) \(after)"
        }

        if let block {
            // The block's times win; any day named ("tomorrow") picks the date. With no day it's
            // today, or tomorrow if today's block is already over.
            let base = calendar.startOfDay(for: day ?? now)
            var start = base.addingTimeInterval(TimeInterval(block.start * 60))
            var end = base.addingTimeInterval(TimeInterval(block.end * 60))
            if day == nil, end <= now {
                start = calendar.date(byAdding: .day, value: 1, to: start) ?? start
                end = calendar.date(byAdding: .day, value: 1, to: end) ?? end
            }
            due = start
            endsAt = end
        }

        title = strip(leadingFiller, from: title, repeatedly: false)
        title = cleanup(title)
        if title.isEmpty { title = cleanup(text) }
        let category = taggedCategory ?? CategoryClassifier.classify(text)
        return ParsedTask(title: title, due: due, category: category, priority: priority, endsAt: endsAt)
    }

    private static func cleanSpaces(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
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
