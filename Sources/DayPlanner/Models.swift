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

// MARK: - Cards

struct TaskCard: Identifiable, Equatable {
    let id: String          // EKReminder.calendarItemIdentifier
    let title: String
    let due: Date?
    let hasTime: Bool
    let listColor: Color
    let listName: String
    let created: Date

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
        created = reminder.creationDate ?? .distantPast
    }
}

struct EventCard: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color

    init(event: EKEvent) {
        id = (event.eventIdentifier ?? UUID().uuidString) + "@\(event.startDate.timeIntervalSince1970)"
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

    init(now: Date = Date(), calendar: Calendar = .current) {
        startToday = calendar.startOfDay(for: now)
        startTomorrow = calendar.date(byAdding: .day, value: 1, to: startToday)!
        startDayAfter = calendar.date(byAdding: .day, value: 2, to: startToday)!
    }

    /// Overdue reminders land in Today; anything after tomorrow lands in Upcoming.
    func column(for due: Date?) -> Column {
        guard let due else { return .someday }
        if due < startTomorrow { return .today }
        if due < startDayAfter { return .tomorrow }
        return .upcoming
    }

    /// The date a card gets when dropped into a column.
    func targetDate(for column: Column) -> Date? {
        switch column {
        case .today: return startToday
        case .tomorrow: return startTomorrow
        case .upcoming: return startDayAfter
        case .someday: return nil
        }
    }
}
