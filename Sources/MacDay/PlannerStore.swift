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

    /// Reminders lists, and which one the board is filtered to (nil = all).
    @Published private(set) var lists: [ReminderList] = []
    @Published private(set) var selectedListID: String?
    @Published var flaggedOnly = false
    /// Task shown in the inspector panel (nil = panel closed).
    @Published var inspectedTaskID: String?

    /// Section visibility — both default to on.
    @Published var showReminders = true {
        didSet { UserDefaults.standard.set(showReminders, forKey: Self.showRemindersKey) }
    }
    @Published var showCalendars = true {
        didSet { UserDefaults.standard.set(showCalendars, forKey: Self.showCalendarsKey) }
    }

    /// Calendars available to show, and the one selected (nil = all).
    @Published private(set) var calendars: [CalendarOption] = []
    @Published private(set) var selectedCalendarID: String?

    let eventStore = EKEventStore()
    private var observers: [NSObjectProtocol] = []
    private var reloadGeneration = 0

    private static let selectedListKey = "selectedReminderListID"
    private static let selectedCalendarKey = "selectedEventCalendarID"
    private static let showRemindersKey = "showRemindersSection"
    private static let showCalendarsKey = "showCalendarsSection"

    init() {
        let defaults = UserDefaults.standard
        let saved = defaults.string(forKey: Self.selectedListKey)
        selectedListID = (saved?.isEmpty ?? true) ? nil : saved
        let savedCalendar = defaults.string(forKey: Self.selectedCalendarKey)
        selectedCalendarID = (savedCalendar?.isEmpty ?? true) ? nil : savedCalendar
        if defaults.object(forKey: Self.showRemindersKey) != nil {
            showReminders = defaults.bool(forKey: Self.showRemindersKey)
        }
        if defaults.object(forKey: Self.showCalendarsKey) != nil {
            showCalendars = defaults.bool(forKey: Self.showCalendarsKey)
        }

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

    // MARK: - Lists

    /// nil = every list.
    func selectList(_ id: String?) {
        guard selectedListID != id else { return }
        selectedListID = id
        UserDefaults.standard.set(id ?? "", forKey: Self.selectedListKey)
        reload()
    }

    private func loadLists() {
        let found = eventStore.calendars(for: .reminder)
            .map(ReminderList.init(calendar:))
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        lists = found

        // Drop a stale selection (list deleted or renamed away) instead of showing an empty board.
        if let id = selectedListID, !found.contains(where: { $0.id == id }) {
            selectedListID = nil
            UserDefaults.standard.set("", forKey: Self.selectedListKey)
        }
    }

    private var selectedCalendar: EKCalendar? {
        guard let id = selectedListID else { return nil }
        return eventStore.calendar(withIdentifier: id)
    }

    /// nil = every calendar.
    func selectCalendar(_ id: String?) {
        guard selectedCalendarID != id else { return }
        selectedCalendarID = id
        UserDefaults.standard.set(id ?? "", forKey: Self.selectedCalendarKey)
        reload()
    }

    private func loadCalendars() {
        let found = eventStore.calendars(for: .event)
            .map(CalendarOption.init(calendar:))
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        calendars = found

        if let id = selectedCalendarID, !found.contains(where: { $0.id == id }) {
            selectedCalendarID = nil
            UserDefaults.standard.set("", forKey: Self.selectedCalendarKey)
        }
    }

    private var eventCalendarFilter: [EKCalendar]? {
        guard let id = selectedCalendarID else { return nil }
        return eventStore.calendar(withIdentifier: id).map { [$0] }
    }

    // MARK: - Loading

    /// Call on the main thread.
    func reload() {
        let b = DayBounds()
        bounds = b

        if calendarAccess == .granted {
            loadCalendars()
            if showCalendars {
                loadEvents(bounds: b)
            } else {
                events = [:]
            }
        } else {
            calendars = []
            events = [:]
        }

        guard reminderAccess == .granted else {
            tasks = [:]
            lists = []
            return
        }

        loadLists()

        guard showReminders else {
            tasks = [:]
            return
        }

        let calendarFilter: [EKCalendar]? = selectedCalendar.map { [$0] }
        let predicate = eventStore.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: calendarFilter)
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
            withStart: b.startToday, end: b.startDayAfter, calendars: eventCalendarFilter)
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
                    // Same day: priority first, then timed items, then by time.
                    if lhs.priority != rhs.priority { return lhs.priority.sortRank < rhs.priority.sortRank }
                    if lhs.hasTime != rhs.hasTime { return lhs.hasTime }
                    if l != r { return l < r }
                    return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
                case (nil, nil):
                    // Someday: priority first, then newest.
                    if lhs.priority != rhs.priority { return lhs.priority.sortRank < rhs.priority.sortRank }
                    return lhs.created > rhs.created
                default:
                    return lhs.priority.sortRank < rhs.priority.sortRank
                }
            }
        }
        tasks = grouped
    }

    // MARK: - Queries for the UI

    private func matchesSearch(_ task: TaskCard, query: String) -> Bool {
        if task.title.localizedCaseInsensitiveContains(query) { return true }
        return task.tags.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    func visibleTasks(in column: Column) -> [TaskCard] {
        guard showReminders else { return [] }
        var list = tasks[column] ?? []
        if flaggedOnly { list = list.filter(\.flagged) }
        let q = searchText.trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !q.isEmpty else { return list }
        return list.filter { matchesSearch($0, query: q) }
    }

    func visibleEvents(in column: Column) -> [EventCard] {
        guard showCalendars else { return [] }
        let list = events[column] ?? []
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return list }
        return list.filter { $0.title.localizedCaseInsensitiveContains(q) }
    }

    func isOverdue(_ task: TaskCard) -> Bool {
        guard let due = task.due else { return false }
        return due < bounds.startToday
    }

    /// True when anything is hidden or filtered — drives the toolbar icon.
    var hasActiveFilters: Bool {
        !showReminders || !showCalendars || flaggedOnly
            || selectedListID != nil || selectedCalendarID != nil
    }

    func task(_ id: String) -> TaskCard? {
        for list in tasks.values {
            if let found = list.first(where: { $0.id == id }) { return found }
        }
        return nil
    }

    func openInspector(_ id: String) {
        inspectedTaskID = id
    }

    func closeInspector() {
        inspectedTaskID = nil
    }

    /// Every tag in use, plus the ones on the inspected card.
    var tagPool: [String] {
        var set = Set(tasks.values.flatMap { $0.flatMap(\.tags) })
        if let id = inspectedTaskID, let card = task(id) {
            set.formUnion(card.tags)
        }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// All tags currently in use, for the tag menu.
    var allTags: [String] {
        let set = Set(tasks.values.flatMap { $0.flatMap(\.tags) })
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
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

        // New tasks go into the list you're viewing, so the filter never
        // sweeps a task you just typed straight off the board.
        let list = selectedCalendar ?? eventStore.defaultCalendarForNewReminders()
        guard let list else {
            errorMessage = "No Reminders list available. Open Reminders and create a list first."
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

    func setPriority(_ id: String, _ priority: TaskPriority) {
        guard let reminder = reminder(id), reminder.priority != priority.rawValue else { return }
        reminder.priority = priority.rawValue
        save(reminder)
    }

    func setFlagged(_ id: String, _ flagged: Bool) {
        guard let reminder = reminder(id) else { return }
        var parsed = TaskMeta.split(reminder.notes)
        guard parsed.meta.flagged != flagged else { return }
        parsed.meta.flagged = flagged
        reminder.notes = parsed.meta.notes(appendedTo: parsed.body)
        save(reminder)
    }

    func setTags(_ id: String, _ input: String) {
        guard let reminder = reminder(id) else { return }
        var parsed = TaskMeta.split(reminder.notes)
        let tags = TaskMeta.normalize(input)
        guard parsed.meta.tags != tags else { return }
        parsed.meta.tags = tags
        reminder.notes = parsed.meta.notes(appendedTo: parsed.body)
        save(reminder)
    }

    /// Add or remove one tag, keeping the rest of the card's tags intact.
    func toggleTag(_ id: String, _ tag: String) {
        guard let reminder = reminder(id) else { return }
        let clean = tag.trimmingCharacters(in: .whitespaces).lowercased()
        guard !clean.isEmpty else { return }

        var parsed = TaskMeta.split(reminder.notes)
        if let index = parsed.meta.tags.firstIndex(of: clean) {
            parsed.meta.tags.remove(at: index)
        } else {
            parsed.meta.tags.append(clean)
            parsed.meta.tags.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        }
        reminder.notes = parsed.meta.notes(appendedTo: parsed.body)
        save(reminder)
    }

    func setNotes(_ id: String, _ text: String) {
        guard let reminder = reminder(id) else { return }
        var parsed = TaskMeta.split(reminder.notes)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard body != parsed.body else { return }
        reminder.notes = parsed.meta.notes(appendedTo: body)
        save(reminder)
    }

    /// nil clears the due date entirely (card moves to Someday).
    func setDue(_ id: String, _ date: Date?) {
        guard let reminder = reminder(id) else { return }
        guard let date else {
            reminder.dueDateComponents = nil
            save(reminder)
            return
        }
        var comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        // Midnight means "someday today", i.e. a date without a time.
        if comps.hour == 0 && comps.minute == 0 {
            comps.hour = nil
            comps.minute = nil
        }
        reminder.dueDateComponents = comps
        save(reminder)
    }

    /// Move the reminder into a different Reminders list.
    func moveToList(_ id: String, listID: String) {
        guard let reminder = reminder(id),
              let list = eventStore.calendar(withIdentifier: listID),
              reminder.calendar?.calendarIdentifier != listID else { return }
        reminder.calendar = list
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
