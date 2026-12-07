import Foundation

/// Reminders cannot carry a recurrence rule — `EKReminder` has no repeat property,
/// and Apple keeps the real one in a private framework. So a repeating reminder is
/// MacDay's own arrangement: the rule is stored beside the reminder, and the next
/// occurrence is created when this one is completed.
///
/// Consequences, stated plainly in the UI too: the repeat is invisible in
/// Reminders.app, and each cycle adds a real reminder to the same list.
enum ReminderRepeat: String, CaseIterable, Identifiable, Codable {
    case daily, weekly, biweekly, monthly, yearly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "Every day"
        case .weekly: return "Every week"
        case .biweekly: return "Every 2 weeks"
        case .monthly: return "Every month"
        case .yearly: return "Every year"
        }
    }

    /// For the compact button in the add-task field, where a full sentence will not fit.
    var shortTitle: String {
        switch self {
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .biweekly: return "2 weeks"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        }
    }

    /// The next due date after `date`, always in the future: completing a weekly
    /// chore three weeks late must not create a reminder that is already overdue.
    func advance(_ date: Date) -> Date {
        let calendar = Calendar.current
        var candidate = date
        let today = calendar.startOfDay(for: Date())

        // A year of catch-up is far beyond anything real; the cap stops a corrupt
        // date from spinning here.
        for _ in 0..<400 {
            switch self {
            case .daily:
                candidate = calendar.date(byAdding: .day, value: 1, to: candidate) ?? candidate
            case .weekly:
                candidate = calendar.date(byAdding: .day, value: 7, to: candidate) ?? candidate
            case .biweekly:
                candidate = calendar.date(byAdding: .day, value: 14, to: candidate) ?? candidate
            case .monthly:
                candidate = calendar.date(byAdding: .month, value: 1, to: candidate) ?? candidate
            case .yearly:
                candidate = calendar.date(byAdding: .year, value: 1, to: candidate) ?? candidate
            }
            if calendar.startOfDay(for: candidate) > today { return candidate }
        }
        return candidate
    }
}
