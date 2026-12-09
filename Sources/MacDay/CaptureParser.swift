
import Foundation

/// What one typed line means: the task itself plus the metadata embedded in it.
/// Pure data — no EventKit, no SwiftUI — so the parser below can be tested.
struct ParsedCapture: Equatable {
    var title: String
    var due: Date?
    var hasTime: Bool
    var tags: [String]
    var priority: TaskPriority

    /// Whether the line carried anything beyond a title, for the preview line.
    var carriesMetadata: Bool { due != nil || !tags.isEmpty || priority != .none }
}

/// Turns "call mom tomorrow 9am #family !!" into a task, a due date, a tag and a
/// priority. Deliberately small and explainable: no model, no guessing. The only
/// non-obvious part is the order of operations — time is taken out before the day,
/// because "5 dec 3pm" must not read "3pm" as part of the date.
enum CaptureParser {

    // MARK: - Public

    static func parse(_ raw: String,
                      now: Date = Date(),
                      calendar: Calendar = .current) -> ParsedCapture {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var tags: [String] = []
        var priority: TaskPriority = .none
        var time: (hour: Int, minute: Int)?
        var day: Date?
        var tonight = false

        guard !text.isEmpty else {
            return ParsedCapture(title: "", due: nil, hasTime: false, tags: [], priority: .none)
        }

        // 1. Tags. A "#" followed by a letter is a tag; "#42" stays in the title,
        //    because "issue #42" is an issue, not a label.
        if let pattern = regex("(?<!\\S)#([A-Za-z][A-Za-z0-9_/-]*)") {
            for match in pattern.matches(in: text, range: fullRange(text)) {
                var name = (text as NSString).substring(with: match.range(at: 1)).lowercased()
                while name.hasSuffix("/") { name.removeLast() }
                if !name.isEmpty, !tags.contains(name) { tags.append(name) }
            }
            text = removing(pattern, from: text)
        }

        // 2. Priority. Bangs are counted, not guessed: ! low, !! medium, !!! high.
        if let pattern = regex("(?<!\\S)(!{1,3})(?!\\S)") {
            for match in pattern.matches(in: text, range: fullRange(text)) {
                let bangs = (text as NSString).substring(with: match.range(at: 1)).count
                let level: TaskPriority = bangs >= 3 ? .high : (bangs == 2 ? .medium : .low)
                if level.rawValue < priority.rawValue || priority == .none { priority = level }
            }
            text = removing(pattern, from: text)
        }

        // 3. A clock time.
        if let parsed = takeTime(&text) { time = parsed }

        // 4. A day.
        if let parsed = takeDay(&text, now: now, calendar: calendar, hadTime: time != nil) {
            day = parsed.date
            tonight = parsed.tonight
        }

        // 5. Anything left that still smells like a date: "12/20/2026", "Fri, Dec 11".
        if day == nil, let detected = detectWithFoundation(in: text, now: now, calendar: calendar) {
            day = detected.date
            text = removing(detected.range, from: text)
        }

        // 6. Assemble.
        var due: Date?
        var hasTime = false
        if let day {
            if let time {
                var comps = calendar.dateComponents([.year, .month, .day], from: day)
                comps.hour = time.hour
                comps.minute = time.minute
                due = calendar.date(from: comps)
                hasTime = true
            } else {
                due = calendar.startOfDay(for: day)
            }
            if tonight, time == nil {
                var comps = calendar.dateComponents([.year, .month, .day], from: day)
                comps.hour = 19
                comps.minute = 0
                due = calendar.date(from: comps)
                hasTime = true
            }
        } else if let time {
            // A bare time means the next occurrence of that clock time.
            var comps = calendar.dateComponents([.year, .month, .day], from: now)
            comps.hour = time.hour
            comps.minute = time.minute
            var candidate = calendar.date(from: comps)
            if let value = candidate, value <= now {
                candidate = calendar.date(byAdding: .day, value: 1, to: value)
            }
            due = candidate
            hasTime = true
        }

        // A clock time that has already passed today moves to tomorrow, so "9am"
        // typed at 11am is never a reminder that fired two hours ago.
        if hasTime, let value = due, value <= now,
           day == nil || calendar.isDate(value, inSameDayAs: now),
           let bumped = calendar.date(byAdding: .day, value: 1, to: value) {
            due = bumped
        }

        let title = tidy(text)
        return ParsedCapture(title: title,
                             due: due,
                             hasTime: hasTime,
                             tags: tags,
                             priority: priority)
    }

    // MARK: - Time

    private static func takeTime(_ text: inout String) -> (hour: Int, minute: Int)? {
        // "9am", "9 am", "at 9.30 pm", "14:30", "at 14:30"
        if let pattern = regex("(?:\\bat\\s+|\\bby\\s+)?\\b(\\d{1,2})(?::(\\d{2}))?\\s*([ap]m)\\b") {
            if let match = pattern.firstMatch(in: text, range: fullRange(text)) {
                let ns = text as NSString
                var hour = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let minute = match.range(at: 2).location == NSNotFound
                    ? 0 : Int(ns.substring(with: match.range(at: 2))) ?? 0
                let meridian = ns.substring(with: match.range(at: 3)).lowercased()
                if hour == 12 { hour = 0 }
                if meridian == "pm" { hour += 12 }
                guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
                text = removing(pattern, from: text)
                return (hour, minute)
            }
        }
        if let pattern = regex("(?:\\bat\\s+|\\bby\\s+)?\\b(\\d{1,2}):(\\d{2})\\b") {
            if let match = pattern.firstMatch(in: text, range: fullRange(text)) {
                let ns = text as NSString
                let hour = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let minute = Int(ns.substring(with: match.range(at: 2))) ?? 0
                guard (0...23).contains(hour), (0...59).contains(minute) else { return nil }
                text = removing(pattern, from: text)
                return (hour, minute)
            }
        }
        return nil
    }

    // MARK: - Day

    private static func takeDay(_ text: inout String,
                                now: Date,
                                calendar: Calendar,
                                hadTime: Bool) -> (date: Date, tonight: Bool)? {
        let lower = text.lowercased()

        // tonight — date is today, and the clock is implied.
        if lower.range(of: "\\btonight\\b", options: .regularExpression) != nil {
            if let pattern = regex("(?:\\bon\\s+)?\\btonight\\b") {
                text = removing(pattern, from: text)
            }
            return (calendar.startOfDay(for: now), true)
        }

        // today / tomorrow / day after tomorrow
        for (word, offset) in [("day after tomorrow", 2), ("tomorrow", 1), ("today", 0)] {
            guard let pattern = regex("(?:\\bon\\s+|\\bby\\s+)?\\b" + word + "\\b"),
                  pattern.firstMatch(in: text, range: fullRange(text)) != nil else { continue }
            text = removing(pattern, from: text)
            let date = calendar.date(byAdding: .day, value: offset, to: now) ?? now
            return (calendar.startOfDay(for: date), false)
        }

        // in 3 days / in 2 weeks
        if let pattern = regex("(?:\\bin\\s+)(\\d{1,3})\\s+(day|days|week|weeks)\\b") {
            if let match = pattern.firstMatch(in: text, range: fullRange(text)) {
                let ns = text as NSString
                let count = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let unit = ns.substring(with: match.range(at: 2)).lowercased()
                text = removing(pattern, from: text)
                let days = unit.hasPrefix("week") ? count * 7 : count
                let date = calendar.date(byAdding: .day, value: days, to: now) ?? now
                return (calendar.startOfDay(for: date), false)
            }
        }

        // next week / next month
        if let pattern = regex("(?:\\bnext\\s+)(week|month)\\b") {
            if let match = pattern.firstMatch(in: text, range: fullRange(text)) {
                let unit = (text as NSString).substring(with: match.range(at: 1)).lowercased()
                text = removing(pattern, from: text)
                let component: Calendar.Component = unit == "week" ? .day : .month
                let value = unit == "week" ? 7 : 1
                let date = calendar.date(byAdding: component, value: value, to: now) ?? now
                return (calendar.startOfDay(for: date), false)
            }
        }

        // A weekday, with or without "next".
        if let pattern = regex("(?:\\bnext\\s+|\\bon\\s+)?\\b(sunday|sun|monday|mon|tuesday|tues|tue|wednesday|wed|thursday|thurs|thur|thu|friday|fri|saturday|sat)\\b") {
            if let match = pattern.firstMatch(in: text, range: fullRange(text)) {
                let word = (text as NSString).substring(with: match.range(at: 1)).lowercased()
                if let target = weekdayNumber(word) {
                    text = removing(pattern, from: text)
                    let today = calendar.component(.weekday, from: now)
                    var delta = (target - today + 7) % 7
                    if delta == 0 { delta = 7 }
                    let date = calendar.date(byAdding: .day, value: delta, to: now) ?? now
                    return (calendar.startOfDay(for: date), false)
                }
            }
        }

        // "5 dec", "5th december 2027", "dec 5", "december 5th"
        let months = "january|jan|february|feb|march|mar|april|apr|may|june|jun|july|jul|august|aug|september|sept|sep|october|oct|november|nov|december|dec"
        if let pattern = regex("(?:\\bon\\s+|\\bby\\s+)?\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+(" + months + ")\\b(?:\\s*,?\\s*(\\d{4}))?") {
            if let match = pattern.firstMatch(in: text, range: fullRange(text)) {
                let ns = text as NSString
                let dayOfMonth = Int(ns.substring(with: match.range(at: 1))) ?? 0
                let monthName = ns.substring(with: match.range(at: 2))
                let year = match.range(at: 3).location == NSNotFound
                    ? nil : Int(ns.substring(with: match.range(at: 3)))
                if let resolved = resolve(day: dayOfMonth, month: monthName, year: year, now: now, calendar: calendar) {
                    text = removing(pattern, from: text)
                    return (resolved, false)
                }
            }
        }
        if let pattern = regex("(?:\\bon\\s+|\\bby\\s+)?\\b(" + months + ")\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b(?:\\s*,?\\s*(\\d{4}))?") {
            if let match = pattern.firstMatch(in: text, range: fullRange(text)) {
                let ns = text as NSString
                let monthName = ns.substring(with: match.range(at: 1))
                let dayOfMonth = Int(ns.substring(with: match.range(at: 2))) ?? 0
                let year = match.range(at: 3).location == NSNotFound
                    ? nil : Int(ns.substring(with: match.range(at: 3)))
                if let resolved = resolve(day: dayOfMonth, month: monthName, year: year, now: now, calendar: calendar) {
                    text = removing(pattern, from: text)
                    return (resolved, false)
                }
            }
        }

        return nil
    }

    private static func weekdayNumber(_ word: String) -> Int? {
        switch word.prefix(3) {
        case "sun": return 1
        case "mon": return 2
        case "tue": return 3
        case "wed": return 4
        case "thu": return 5
        case "fri": return 6
        case "sat": return 7
        default: return nil
        }
    }

    private static func resolve(day: Int,
                                month name: String,
                                year: Int?,
                                now: Date,
                                calendar: Calendar) -> Date? {
        guard let month = monthNumber(name), (1...31).contains(day) else { return nil }
        let currentYear = calendar.component(.year, from: now)
        var comps = DateComponents()
        comps.year = year ?? currentYear
        comps.month = month
        comps.day = day
        guard let candidate = calendar.date(from: comps) else { return nil }
        // A bare day/month that has already passed means next year, not a task
        // due last week: "5 dec" typed on 9 dec is 5 dec next year.
        if year == nil, candidate < calendar.startOfDay(for: now) {
            comps.year = currentYear + 1
            return calendar.date(from: comps)
        }
        return candidate
    }

    private static func monthNumber(_ name: String) -> Int? {
        let word = name.lowercased().prefix(3)
        let order = ["jan", "feb", "mar", "apr", "may", "jun",
                     "jul", "aug", "sep", "oct", "nov", "dec"]
        return order.firstIndex(of: String(word)).map { $0 + 1 }
    }

    // MARK: - Foundation fallback

    /// Only for shapes the patterns above do not know: "12/20/2026", "Fri, Dec 11".
    private static func detectWithFoundation(in text: String,
                                             now: Date,
                                             calendar: Calendar) -> (date: Date, range: NSRange)? {
        #if canImport(ObjectiveC)
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue) else {
            return nil
        }
        let matches = detector.matches(in: text, range: fullRange(text))
        guard let match = matches.first, let date = match.date else { return nil }

        // The detector is greedy: for "dinner 12/20/2026" it matches "dinner" too,
        // so the removal is narrowed to start at the first digit.
        let matched = (text as NSString).substring(with: match.range)
        var lead = 0
        if let digit = matched.range(of: "[0-9]", options: .regularExpression) {
            lead = matched.distance(from: matched.startIndex, to: digit.lowerBound)
        }
        let narrowed = NSRange(location: match.range.location + lead,
                               length: match.range.length - lead)
        return (calendar.startOfDay(for: date), narrowed)
        #else
        return nil
        #endif
    }

    // MARK: - Text helpers

    private static func fullRange(_ text: String) -> NSRange {
        NSRange(location: 0, length: (text as NSString).length)
    }

    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }

    private static func removing(_ pattern: NSRegularExpression, from text: String) -> String {
        removing(pattern.matches(in: text, range: fullRange(text)).map { $0.range }, from: text)
    }

    private static func removing(_ ranges: [NSRange], from text: String) -> String {
        let mutable = NSMutableString(string: text)
        for range in ranges.reversed() {
            mutable.replaceCharacters(in: range, with: "")
        }
        return mutable as String
    }

    private static func removing(_ range: NSRange, from text: String) -> String {
        removing([range], from: text)
    }

    /// Collapses the gaps the removals leave, then trims fluff and dangling
    /// prepositions from both ends.
    private static func tidy(_ text: String) -> String {
        var value = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let fluff = CharacterSet(charactersIn: " ,;:-–—")
        value = value.trimmingCharacters(in: fluff)
        for filler in ["at", "on", "by", "due"] {
            if value.lowercased().hasSuffix(" " + filler) {
                value = String(value.dropLast(filler.count + 1)).trimmingCharacters(in: fluff)
            }
            if value.lowercased() == filler { value = "" }
        }
        return value
    }
}
