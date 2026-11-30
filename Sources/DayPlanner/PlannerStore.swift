import SwiftUI
import AppKit
import EventKit

/// Owns the EventKit store and the board's state.
/// All @Published mutations happen on the main thread.
final class PlannerStore: ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published var reminderAccess: Access = .unknown
    @Published var calendarAccess: Access = .unknown
    @Published private(set) var tasks: [Column: [TaskCard]] = [:]
    @Published private(set) var events: [Column: [EventCard]] = [:]
    @Published private(set) var bounds = DayBounds()
    @Published var searchText = ""
    @Published var focusColumn: Column?
    @Published var errorMessage: String?

    let eventStore = EKEventStore()
    private var observers: [NSObjectProtocol] = []
    private var reloadGeneration = 0

    init() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .EKEventStoreChanged, object: eventStore, queue: .main) { [weak self] _ in
            self?.reload()
        })
        observers.append(nc.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        })
        observers.append(nc.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.reload()
        })
        refreshAccess()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    // MARK: - Access

    func refreshAccess() {
        Task {
            let reminders = await self.requestAccess(to: .reminder)
            let calendars = await self.requestAccess(to: .event)
            DispatchQueue.main.async {
                let newlyGranted = (reminders == .granted && self.reminderAccess != .granted)
                    || (calendars == .granted && self.calendarAccess != .granted)
                if newlyGranted { self.eventStore.reset() }
                self.reminderAccess = reminders
                self.calendarAccess = calendars
                self.reload()
            }
        }
    }

    private func requestAccess(to type: EKEntityType) async -> Access {
        let status = EKEventStore.authorizationStatus(for: type)
        if #available(macOS 14.0, *) {
            if status == .fullAccess { return .granted }
        } else if status == .authorized {
            return .granted
        }
        if status == .denied || status == .restricted { return .denied }

        do {
            let granted: Bool
            if #available(macOS 14.0, *) {
                if type == .reminder {
                    granted = try await eventStore.requestFullAccessToReminders()
                } else {
                    granted = try await eventStore.requestFullAccessToEvents()
                }
            } else {
                granted = try await eventStore.requestAccess(to: type)
            }
            return granted ? .granted : .denied
        } catch {
            return .denied
        }
    }

    func openPrivacySettings(for type: EKEntityType) {
        let anchor = type == .reminder ? "Privacy_Reminders" : "Privacy_Calendars"
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Loading

    /// Call on the main thread.
    func reload() {
        let b = DayBounds()
        bounds = b

        if calendarAccess == .granted {
            loadEvents(bounds: b)
        } else {
            events = [:]
        }

        guard reminderAccess == .granted else {
            tasks = [:]
            return
        }
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: nil)
        reloadGeneration += 1
        let generation = reloadGeneration
        eventStore.fetchReminders(matching: predicate) { [weak self] reminders in
            let cards = (reminders ?? []).map(TaskCard.init(reminder:))
            DispatchQueue.main.async {
                guard let self, generation == self.reloadGeneration else { return }
                self.apply(cards, bounds: b)
            }
        }
    }

    private func loadEvents(bounds b: DayBounds) {
        let predicate = eventStore.predicateForEvents(
            withStart: b.startToday, end: b.startDayAfter, calendars: nil)
        let all = eventStore.events(matching: predicate)
            .filter { $0.status != .canceled }
            .map(EventCard.init(event:))
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                return lhs.start < rhs.start
            }
        var result: [Column: [EventCard]] = [:]
        result[.today] = all.filter { $0.start < b.startTomorrow && $0.end > b.startToday }
        result[.tomorrow] = all.filter { $0.start < b.startDayAfter && $0.end > b.startTomorrow }
        events = result
    }

    private func apply(_ cards: [TaskCard], bounds b: DayBounds) {
        var grouped: [Column: [TaskCard]] = [:]
        for card in cards {
            grouped[b.column(for: card.due), default: []].append(card)
        }
        for column in Column.allCases {
            grouped[column] = (grouped[column] ?? []).sorted { lhs, rhs in
                switch (lhs.due, rhs.due) {
                case let (l?, r?):
                    let cal = Calendar.current
                    let lDay = cal.startOfDay(for: l), rDay = cal.startOfDay(for: r)
                    if lDay != rDay { return lDay < rDay }
                    // Same day: timed items first (by time), then untimed ones.
                    if lhs.hasTime != rhs.hasTime { return lhs.hasTime }
                    if l != r { return l < r }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                case (nil, nil):
                    return lhs.created > rhs.created   // Someday: newest first
                default:
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                }
            }
        }
        tasks = grouped
    }

    // MARK: - Queries for the UI

    func visibleTasks(in column: Column) -> [TaskCard] {
        let list = tasks[column] ?? []
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    func visibleEvents(in column: Column) -> [EventCard] {
        let list = events[column] ?? []
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    func isOverdue(_ task: TaskCard) -> Bool {
        guard let due = task.due else { return false }
        return due < bounds.startToday
    }

    // MARK: - Writes

    private func reminder(_ id: String) -> EKReminder? {
        eventStore.calendarItem(withIdentifier: id) as? EKReminder
    }

    private func save(_ reminder: EKReminder) {
        do {
            try eventStore.save(reminder, commit: true)
        } catch {
            errorMessage = "Couldn't save “\(reminder.title ?? "reminder")”: \(error.localizedDescription)"
        }
        reload()
    }

    func addTask(title: String, to column: Column) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard let list = eventStore.defaultCalendarForNewReminders() else {
            errorMessage = "No default Reminders list found. Open Reminders and create a list first."
            return
        }
        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = trimmed
        reminder.calendar = list
        if let date = bounds.targetDate(for: column) {
            reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day], from: date)
        }
        save(reminder)
    }

    func move(_ id: String, to column: Column) {
        guard let reminder = reminder(id) else { return }
        let card = TaskCard(reminder: reminder)
        // Same column is a no-op, except dragging an overdue card onto Today reschedules it.
        if bounds.column(for: card.due) == column && !(column == .today && isOverdue(card)) { return }

        let cal = Calendar.current
        let oldComps = reminder.dueDateComponents

        // Drop the old absolute-time alarm; we re-add one if the reminder keeps a time.
        let hadAbsoluteAlarm = (reminder.alarms ?? []).contains { $0.absoluteDate != nil }
        for alarm in reminder.alarms ?? [] where alarm.absoluteDate != nil {
            reminder.removeAlarm(alarm)
        }

        if let target = bounds.targetDate(for: column) {
            var comps = cal.dateComponents([.year, .month, .day], from: target)
            if let hour = oldComps?.hour {
                comps.hour = hour
                comps.minute = oldComps?.minute ?? 0
            }
            reminder.dueDateComponents = comps
            if hadAbsoluteAlarm, comps.hour != nil, let date = cal.date(from: comps) {
                reminder.addAlarm(EKAlarm(absoluteDate: date))
            }
        } else {
            reminder.dueDateComponents = nil
        }
        save(reminder)
    }

    func complete(_ id: String) {
        guard let reminder = reminder(id) else { return }
        reminder.isCompleted = true
        save(reminder)
    }

    func rename(_ id: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let reminder = reminder(id), reminder.title != trimmed else { return }
        reminder.title = trimmed
        save(reminder)
    }

    func delete(_ id: String) {
        guard let reminder = reminder(id) else { return }
        do {
            try eventStore.remove(reminder, commit: true)
        } catch {
            errorMessage = "Couldn't delete: \(error.localizedDescription)"
        }
        reload()
    }
}
