import SwiftUI
import AppKit
import EventKit

// MARK: - Columns

enum Column: String, CaseIterable, Identifiable {
    case today, tomorrow, upcoming, someday

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .tomorrow: return "Tomorrow"
        case .upcoming: return "Upcoming"
        case .someday: return "Someday"
        }
    }

    /// Soft pastel background for the column (matches the mockup, adapts to dark mode).
    var background: Color {
        switch self {
        case .today:    return .dynamic(light: 0xFDEEE6, dark: 0x3A2C27)
        case .tomorrow: return .dynamic(light: 0xE9F2EA, dark: 0x26332A)
        case .upcoming: return .dynamic(light: 0xE6EEF8, dark: 0x25303D)
        case .someday:  return .dynamic(light: 0xEEEAF7, dark: 0x2F2B3D)
        }
    }

    /// Stronger accent used for drop highlight and the add button.
    var accent: Color {
        switch self {
        case .today:    return .dynamic(light: 0xE07A52, dark: 0xF0A07F)
        case .tomorrow: return .dynamic(light: 0x4E9A63, dark: 0x7CC291)
        case .upcoming: return .dynamic(light: 0x4C7FC4, dark: 0x82AEE8)
        case .someday:  return .dynamic(light: 0x7E68C2, dark: 0xA996E6)
        }
    }

    var emptyText: String {
        switch self {
        case .today: return "Nothing left today."
        case .tomorrow: return "Tomorrow is wide open."
        case .upcoming: return "Nothing scheduled this week."
        case .someday: return "No undated ideas yet."
        }
    }
}

// MARK: - Priority

/// Maps onto Apple's own reminder priority scale, so it round-trips into the
/// Reminders app instead of living in a private side-channel:
/// 1–4 = high, 5 = medium, 6–9 = low, 0 = none.
enum TaskPriority: Int, CaseIterable, Identifiable {
    case high = 1
    case medium = 5
    case low = 9
    case none = 0

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .high: return "High"
        case .medium: return "Medium"
        case .low: return "Low"
        case .none: return "None"
        }
    }

    /// Highest first when sorting inside a column.
    var sortRank: Int {
        switch self {
        case .high: return 0
        case .medium: return 1
        case .low: return 2
        case .none: return 3
        }
    }

    var color: Color {
        switch self {
        case .high: return .dynamic(light: 0xD14B3F, dark: 0xF07063)
        case .medium: return .dynamic(light: 0xD98820, dark: 0xE8A94C)
        case .low: return .dynamic(light: 0x8A8A8E, dark: 0xA8A8AE)
        case .none: return .clear
        }
    }

    var badge: String? {
        switch self {
        case .high: return "!!"
        case .medium: return "!"
        case .low: return nil
        case .none: return nil
        }
    }

    /// Reminders stores 1–9 with ranges; collapse anything a user set by hand.
    static func from(raw: Int) -> TaskPriority {
        switch raw {
        case 1...4: return .high
        case 5...8: return .medium
        case 9...: return .low
        default: return .none
        }
    }
}

// MARK: - App-private metadata (flag + tags)

/// EventKit has no flag or tag field, so both are kept in a single marked line
/// at the end of the reminder's notes. It survives iCloud sync, stays readable
/// in the Reminders app, and is stripped before anything is shown or edited.
struct TaskMeta: Equatable {
    var flagged: Bool = false
    var tags: [String] = []

    static let marker = "[[macday]]"

    /// Splits a notes string into the user's own text and our metadata.
    static func split(_ notes: String?) -> (body: String, meta: TaskMeta) {
        guard let notes, !notes.isEmpty else { return ("", TaskMeta()) }

        var body: [String] = []
        var meta = TaskMeta()

        for line in notes.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix(marker) else {
                body.append(line)
                continue
            }
            let payload = trimmed.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            for token in payload.split(separator: " ") {
                let pair = token.split(separator: "=", maxSplits: 1).map(String.init)
                guard pair.count == 2 else { continue }
                switch pair[0] {
                case "flag":
                    meta.flagged = (pair[1] == "1")
                case "tags":
                    meta.tags = pair[1]
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                        .filter { !$0.isEmpty }
                default:
                    break
                }
            }
        }

        let text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (text, meta)
    }

    /// Rebuilds the notes string, keeping the user's text intact.
    func notes(appendedTo body: String) -> String? {
        var parts: [String] = []
        if flagged { parts.append("flag=1") }
        if !tags.isEmpty { parts.append("tags=" + tags.joined(separator: ",")) }

        let trailer = parts.isEmpty ? "" : Self.marker + " " + parts.joined(separator: " ")
        if body.isEmpty { return trailer.isEmpty ? nil : trailer }
        return trailer.isEmpty ? body : body + "\n" + trailer
    }

    /// "work, home" -> ["work", "home"]
    static func normalize(_ input: String) -> [String] {
        var seen = Set<String>()
        return input
            .split(whereSeparator: { $0 == "," || $0 == "#" })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

// MARK: - Lists

struct ReminderList: Identifiable, Equatable {
    let id: String
    let title: String
    let color: Color

    init(calendar: EKCalendar) {
        id = calendar.calendarIdentifier
        title = calendar.title
        if let cg = calendar.cgColor {
            color = Color(cgColor: cg)
        } else {
            color = .gray
        }
    }
}

struct CalendarOption: Identifiable, Equatable {
    let id: String
    let title: String
    let color: Color
    /// Account the calendar belongs to ("iCloud", a Gmail address, …).
    let source: String
    let isSubscribed: Bool
    let isReadOnly: Bool

    init(calendar: EKCalendar) {
        id = calendar.calendarIdentifier
        title = calendar.title
        if let cg = calendar.cgColor {
            color = Color(cgColor: cg)
        } else {
            color = .blue
        }
        source = calendar.source?.title ?? ""
        isSubscribed = calendar.type == .subscription
        isReadOnly = !calendar.allowsContentModifications
    }
}

/// Calendars grouped by account, for the sidebar's checkbox list.
struct CalendarGroup: Identifiable {
    let id: String
    let name: String
    let calendars: [CalendarOption]
}

// MARK: - Cards

struct TaskCard: Identifiable, Equatable {
    let id: String          // EKReminder.calendarItemIdentifier
    let title: String
    let due: Date?
    let hasTime: Bool
    let listColor: Color
    let listName: String
    let listID: String
    let created: Date
    let priority: TaskPriority
    let flagged: Bool
    let tags: [String]
    let notesBody: String

    init(reminder: EKReminder) {
        id = reminder.calendarItemIdentifier
        title = (reminder.title ?? "").isEmpty ? "Untitled" : (reminder.title ?? "")
        if let comps = reminder.dueDateComponents {
            due = Calendar.current.date(from: comps)
            hasTime = comps.hour != nil
        } else {
            due = nil
            hasTime = false
        }
        if let cg = reminder.calendar?.cgColor {
            listColor = Color(cgColor: cg)
        } else {
            listColor = .gray
        }
        listName = reminder.calendar?.title ?? ""
        listID = reminder.calendar?.calendarIdentifier ?? ""
        created = reminder.creationDate ?? .distantPast
        priority = TaskPriority.from(raw: reminder.priority)

        let parsed = TaskMeta.split(reminder.notes)
        notesBody = parsed.body
        flagged = parsed.meta.flagged
        tags = parsed.meta.tags
    }
}

struct EventCard: Identifiable, Equatable {
    let id: String
    /// `EKEvent.eventIdentifier` — used to re-fetch the live event for editing.
    let eventID: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color
    let calendarID: String
    /// Calendar events are only writable when their calendar allows edits
    /// (subscribed and birthday calendars do not).
    let isEditable: Bool

    init(event: EKEvent) {
        id = (event.eventIdentifier ?? UUID().uuidString) + "@\(event.startDate.timeIntervalSince1970)"
        eventID = event.eventIdentifier ?? ""
        calendarID = event.calendar?.calendarIdentifier ?? ""
        isEditable = event.calendar?.allowsContentModifications ?? false
        title = (event.title ?? "").isEmpty ? "Busy" : (event.title ?? "")
        start = event.startDate
        end = event.endDate
        isAllDay = event.isAllDay
        if let cg = event.calendar?.cgColor {
            color = Color(cgColor: cg)
        } else {
            color = .blue
        }
    }
}

// MARK: - Helpers

extension Color {
    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

struct DayBounds {
    let startToday: Date
    let startTomorrow: Date
    let startDayAfter: Date
    /// First day that belongs in Someday: today + 15, so "within 14 days" (today
    /// through today+14) stays in Upcoming.
    let upcomingCutoff: Date
    /// Where a card lands when dropped into Upcoming: exactly one week out.
    let startNextWeek: Date

    init(now: Date = Date(), calendar: Calendar = .current) {
        startToday = calendar.startOfDay(for: now)
        startTomorrow = calendar.date(byAdding: .day, value: 1, to: startToday)!
        startDayAfter = calendar.date(byAdding: .day, value: 2, to: startToday)!
        upcomingCutoff = calendar.date(byAdding: .day, value: 15, to: startToday)!
        startNextWeek = calendar.date(byAdding: .day, value: 7, to: startToday)!
    }

    /// Overdue lands in Today, tomorrow in Tomorrow, the following 14 days in
    /// Upcoming. Anything further out — or undated — falls back to Someday.
    func column(for due: Date?) -> Column {
        guard let due else { return .someday }
        if due < startTomorrow { return .today }
        if due < startDayAfter { return .tomorrow }
        if due < upcomingCutoff { return .upcoming }
        return .someday
    }

    /// The date a card gets when dropped into a column.
    func targetDate(for column: Column) -> Date? {
        switch column {
        case .today: return startToday
        case .tomorrow: return startTomorrow
        case .upcoming: return startNextWeek
        case .someday: return nil
        }
    }
}
