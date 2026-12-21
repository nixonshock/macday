import SwiftUI
import AppKit
import EventKit

/// Owns the EventKit store and the board's state.
/// All @Published mutations happen on the main thread.
enum EventDeletionScope {
    case occurrence
    case series
}

final class PlannerStore: ObservableObject {
    /// One store for the window and the status item.
    static let shared = PlannerStore()

    enum Access { case unknown, granted, denied }

    @Published var reminderAccess: Access = .unknown
    @Published var calendarAccess: Access = .unknown
    @Published private(set) var tasks: [Column: [TaskCard]] = [:]
    @Published private(set) var events: [Column: [EventCard]] = [:]
    @Published private(set) var bounds = DayBounds()
    @Published var searchText = ""
    @Published var focusColumn: Column?
    @Published var errorMessage: String?

    /// Reminders lists shown in the sidebar.
    @Published private(set) var lists: [ReminderList] = []

    /// EventKit has no list-ordering API, so the order the user drags into place
    /// lives here. Unknown ids are ignored; new lists land at the bottom.
    @Published private(set) var listOrder: [String] =
        UserDefaults.standard.stringArray(forKey: "listOrder") ?? []
    @Published var flaggedOnly = false

    // MARK: - Navigation

    /// What the sidebar has selected.
    @Published var selection: SidebarItem = .allTasks
    @Published var sidebarVisible = true
    /// First day of the month shown in the calendar view.
    @Published var visibleMonth: Date = PlannerStore.monthStart(Date())
    /// Day whose agenda the calendar view shows.
    @Published var selectedDay: Date = Calendar.current.startOfDay(for: Date())
    /// Events for today .. +6 days, feeding the board and Next 5 Days.
    @Published private(set) var rangeEvents: [EventCard] = []
    /// Events covering the visible month grid plus the selected week.
    @Published private(set) var windowEvents: [EventCard] = []
    /// Calendar timeframe (month / week / day / agenda), remembered between launches.
    @Published var calendarScale: CalendarScale = .week
    /// Named view presets — see Presets.swift for what a snapshot holds.
    @Published private(set) var presets: [ViewPreset] = []
    @Published private(set) var activePresetID: UUID?
    /// Set when the user asks to delete a preset; the UI shows one confirmation
    /// for it. Deletion itself never happens straight from a menu item.
    @Published var presetPendingDeletion: ViewPreset?

    /// Sidebar section disclosure.
    @Published var listsExpanded = true
    @Published var tagsExpanded = true

    /// Reminders' own tags (read through ReminderKit), keyed by reminder id.
    @Published private(set) var appleTags: [String: [String]] = [:]
    /// Set when the private bridge is unavailable, for the sidebar hint.
    @Published private(set) var appleTagsUnavailable: String?
    /// Task shown in the inspector panel (nil = panel closed).
    @Published var inspectedTaskID: String?
    /// Double-click destination: the centred task dialog.
    @Published var taskDialogID: String?
    /// Non-nil while an appointment is being edited; drives the editor sheet.
    @Published var eventDraft: EventDraft?

    /// Section visibility — both default to on.
    @Published var showReminders = true {
        didSet {
            UserDefaults.standard.set(showReminders, forKey: Self.showRemindersKey)
            if didFinishInit { reload() }
        }
    }
    @Published var showCalendars = true {
        didSet {
            UserDefaults.standard.set(showCalendars, forKey: Self.showCalendarsKey)
            if didFinishInit { reload() }
        }
    }

    /// Calendars available to show, and which ones are switched off.
    @Published private(set) var calendars: [CalendarOption] = []
    @Published private(set) var hiddenCalendarIDs: Set<String> = []
    @Published var calendarsExpanded = true

    let eventStore = EKEventStore()
    private var observers: [NSObjectProtocol] = []
    private var reloadGeneration = 0
    /// Suppresses reload() from the toggles' didSet while init is still running.
    private var didFinishInit = false
    private let tagBridge = ReminderKitTags()
    private var tagGeneration = 0

    private static let selectionKey = "sidebarSelection"
    private static let hiddenCalendarsKey = "hiddenCalendarIDs"
    private static let presetsKey = "viewPresets"
    private static let activePresetKey = "activePresetID"
    private static let calendarsExpandedKey = "calendarsSectionExpanded"
    private static let showRemindersKey = "showRemindersSection"
    private static let showCalendarsKey = "showCalendarsSection"
    private static let calendarScaleKey = "calendarScale"
    private static let listsExpandedKey = "listsSectionExpanded"
    private static let tagsExpandedKey = "tagsSectionExpanded"

    static func monthStart(_ date: Date) -> Date {
        let calendar = Calendar.current
        return calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }

    init() {
        let defaults = UserDefaults.standard
        if let saved = defaults.string(forKey: Self.selectionKey), !saved.isEmpty {
            selection = SidebarItem(id: saved)
        }
        if let savedScale = defaults.string(forKey: Self.calendarScaleKey),
           let scale = CalendarScale(rawValue: savedScale) {
            calendarScale = scale
        }
        if defaults.object(forKey: Self.listsExpandedKey) != nil {
            listsExpanded = defaults.bool(forKey: Self.listsExpandedKey)
        }
        if defaults.object(forKey: Self.tagsExpandedKey) != nil {
            tagsExpanded = defaults.bool(forKey: Self.tagsExpandedKey)
        }
        // Only *hidden* calendars are remembered — an empty set means "show all",
        // so a fresh install never starts with invisible events.
        if let saved = defaults.stringArray(forKey: Self.hiddenCalendarsKey) {
            hiddenCalendarIDs = Set(saved)
        }
        if defaults.object(forKey: Self.calendarsExpandedKey) != nil {
            calendarsExpanded = defaults.bool(forKey: Self.calendarsExpandedKey)
        }
        if defaults.object(forKey: Self.showRemindersKey) != nil {
            showReminders = defaults.bool(forKey: Self.showRemindersKey)
        }
        if defaults.object(forKey: Self.showCalendarsKey) != nil {
            showCalendars = defaults.bool(forKey: Self.showCalendarsKey)
        }
        if let data = defaults.data(forKey: Self.presetsKey),
           let saved = try? JSONDecoder().decode([ViewPreset].self, from: data) {
            presets = saved
        }
        activePresetID = defaults.string(forKey: Self.activePresetKey).flatMap(UUID.init(uuidString:))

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
        didFinishInit = true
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

    private func loadLists() {
        let alphabetical = eventStore.calendars(for: .reminder)
            .map(ReminderList.init(calendar:))
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        // Whatever the user has dragged into place comes first, in that order;
        // everything else follows alphabetically. Lists that no longer exist are
        // simply absent from the ranking and fall through to the alphabetical tail.
        let ranks = Dictionary(uniqueKeysWithValues: listOrder.enumerated().map { ($1, $0) })
        let found = alphabetical.enumerated().sorted { lhs, rhs in
            let l = ranks[lhs.element.id], r = ranks[rhs.element.id]
            switch (l, r) {
            case let (l?, r?): return l == r ? lhs.offset < rhs.offset : l < r
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
        lists = found

        // A list the sidebar points at can disappear (deleted or renamed away).
        if case .list(let id) = selection, !found.contains(where: { $0.id == id }) {
            select(.allTasks)
        }
    }

    /// The list a new task should land in: the sidebar's list when one is open.
    private var newTaskList: EKCalendar? {
        if case .list(let id) = selection,
           let chosen = eventStore.calendar(withIdentifier: id) {
            return chosen
        }
        return eventStore.defaultCalendarForNewReminders()
    }

    // MARK: - Lists

    /// Deleting a list deletes its reminders, so it always asks first.
    @Published var listPendingDeletion: ReminderList?

    /// An event waiting on the delete confirmation. A recurring event has two
    /// different answers — this occurrence, or the whole series — and the grid has
    /// to ask before touching EventKit.
    @Published var eventPendingDeletion: EventCard?
    @Published private(set) var pendingEventIsRecurring = false

    /// `index` is a position in the current array, before the move; the insertion
    /// point shifts by one when the row came from above it.
    func moveList(_ id: String, toIndex index: Int) {
        guard let from = lists.firstIndex(where: { $0.id == id }) else { return }
        var updated = lists
        let moving = updated.remove(at: from)
        var insertion = index
        if from < index { insertion -= 1 }
        updated.insert(moving, at: max(0, min(insertion, updated.count)))
        guard updated.map(\.id) != lists.map(\.id) else { return }
        lists = updated
        listOrder = updated.map(\.id)
        UserDefaults.standard.set(listOrder, forKey: "listOrder")
    }

    /// A new Reminders list. EventKit cannot create a list inside iCloud, so the
    /// list lands in the local store and Reminders shows it under "On My Mac".
    @discardableResult
    func createList(named name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let calendar = EKCalendar(for: .reminder, eventStore: eventStore)
        calendar.title = trimmed
        guard let source = eventStore.sources.first(where: { $0.sourceType == .local })
                ?? eventStore.defaultCalendarForNewReminders()?.source else {
            errorMessage = "No Reminders account is available to create a list in."
            return nil
        }
        calendar.source = source
        do {
            try eventStore.saveCalendar(calendar, commit: true)
        } catch {
            errorMessage = "Could not create the list: \(error.localizedDescription)"
            return nil
        }
        loadCalendars()
        reload()
        return calendar.calendarIdentifier
    }

    func renameList(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let calendar = eventStore.calendar(withIdentifier: id),
              calendar.title != trimmed else { return }
        calendar.title = trimmed
        do {
            try eventStore.saveCalendar(calendar, commit: true)
        } catch {
            errorMessage = "Could not rename the list: \(error.localizedDescription)"
            return
        }
        loadCalendars()
        reload()
    }

    func requestDeleteList(_ list: ReminderList) {
        listPendingDeletion = list
    }

    func confirmDeleteList() {
        guard let list = listPendingDeletion,
              let calendar = eventStore.calendar(withIdentifier: list.id) else {
            listPendingDeletion = nil
            return
        }
        if selection == .list(list.id) { selection = .myDay }
        do {
            try eventStore.removeCalendar(calendar, commit: true)
        } catch {
            errorMessage = "Could not delete the list: \(error.localizedDescription)"
            listPendingDeletion = nil
            return
        }
        listPendingDeletion = nil
        loadCalendars()
        reload()
    }

    // MARK: - Calendar visibility

    func isCalendarVisible(_ id: String) -> Bool {
        !hiddenCalendarIDs.contains(id)
    }

    func toggleCalendar(_ id: String) {
        if hiddenCalendarIDs.contains(id) {
            hiddenCalendarIDs.remove(id)
        } else {
            hiddenCalendarIDs.insert(id)
        }
        persistHiddenCalendars()
        reload()
    }

    func showAllCalendars() {
        hiddenCalendarIDs = []
        persistHiddenCalendars()
        reload()
    }

    func hideAllCalendars() {
        hiddenCalendarIDs = Set(calendars.map(\.id))
        persistHiddenCalendars()
        reload()
    }

    func toggleCalendarsSection() {
        calendarsExpanded.toggle()
        UserDefaults.standard.set(calendarsExpanded, forKey: Self.calendarsExpandedKey)
    }

    private func persistHiddenCalendars() {
        UserDefaults.standard.set(Array(hiddenCalendarIDs), forKey: Self.hiddenCalendarsKey)
    }

    /// Drag-move / drag-resize from the week grid. Same read-back habit as create
    /// and edit: if the calendar stores a different start time, say so.
    func reschedule(_ card: EventCard, start: Date, end: Date) {
        guard let event = liveEvent(card.eventID),
              event.calendar?.allowsContentModifications == true else {
            errorMessage = "That calendar does not allow changes."
            return
        }
        event.startDate = start
        event.endDate = end
        do {
            try eventStore.save(event, span: .thisEvent, commit: true)
        } catch {
            errorMessage = "Could not reschedule: \(error.localizedDescription)"
            return
        }
        if let check = liveEvent(card.eventID),
           abs(check.startDate.timeIntervalSince(start)) > 60 {
            errorMessage = "The calendar stored this event at "
                + check.startDate.formatted(date: .omitted, time: .shortened)
                + " instead of " + start.formatted(date: .omitted, time: .shortened)
                + " — check the time zone of that calendar."
        }
        reload()
    }

    // MARK: - Board or list

    enum CollectionLayout: String { case board, list }

    private static let layoutsKey = "collectionLayouts"

    private static func loadLayouts() -> [String: String] {
        UserDefaults.standard.dictionary(forKey: layoutsKey) as? [String: String] ?? [:]
    }

    /// Remembered per collection, not globally: a big list reads better as rows
    /// while a small one is easier to triage on the board, and both can be true at
    /// the same time for different lists.
    private var layouts: [String: String] {
        get { Self.loadLayouts() }
        set { UserDefaults.standard.set(newValue, forKey: Self.layoutsKey) }
    }

    func layout(for item: SidebarItem) -> CollectionLayout {
        CollectionLayout(rawValue: layouts[item.id] ?? "") ?? .board
    }

    func setLayout(_ layout: CollectionLayout, for item: SidebarItem) {
        var current = layouts
        current[item.id] = layout.rawValue
        layouts = current
        objectWillChange.send()
    }

    // MARK: - Presets

    /// What the current screen amounts to: list, calendar scale, the three
    /// filters, and which calendars are unticked in the sidebar.
    var currentPresetSnapshot: ViewPreset {
        ViewPreset(name: "",
                   selectionID: selection.id,
                   scale: calendarScale.rawValue,
                   showReminders: showReminders,
                   showCalendars: showCalendars,
                   flaggedOnly: flaggedOnly,
                   hiddenCalendarIDs: Array(hiddenCalendarIDs).sorted())
    }

    func createPreset(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var preset = currentPresetSnapshot
        preset.name = trimmed
        presets.append(preset)
        activePresetID = preset.id
        persistPresets()
    }

    /// Overwrites the selected preset, keeping its name and id.
    func updateActivePreset() {
        guard let id = activePresetID else { return }
        updatePreset(id)
    }

    /// Overwrites any preset with what is on screen now.
    func updatePreset(_ id: UUID) {
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return }
        var preset = currentPresetSnapshot
        preset.id = id
        preset.name = presets[index].name
        presets[index] = preset
        activePresetID = id
        persistPresets()
    }

    func requestDeletePreset(_ preset: ViewPreset) {
        presetPendingDeletion = preset
    }

    func confirmDeletePreset() {
        if let preset = presetPendingDeletion { deletePreset(preset.id) }
        presetPendingDeletion = nil
    }

    func renamePreset(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = presets.firstIndex(where: { $0.id == id }) else { return }
        presets[index].name = trimmed
        persistPresets()
    }

    func deletePreset(_ id: UUID) {
        presets.removeAll { $0.id == id }
        if activePresetID == id { activePresetID = nil }
        persistPresets()
    }

    /// Restores the saved list, scale, filters and hidden calendars.
    func applyPreset(_ preset: ViewPreset) {
        select(SidebarItem(id: preset.selectionID))
        if let scale = CalendarScale(rawValue: preset.scale) { selectScale(scale) }
        showReminders = preset.showReminders
        showCalendars = preset.showCalendars
        flaggedOnly = preset.flaggedOnly
        // A stale calendar id in a preset must never blank the calendar: unknown
        // ids are simply not hidden, because only ids still in the sidebar matter.
        let known = Set(calendars.map(\.id))
        hiddenCalendarIDs = known.isEmpty
            ? Set(preset.hiddenCalendarIDs)
            : Set(preset.hiddenCalendarIDs).intersection(known)
        persistHiddenCalendars()
        activePresetID = preset.id
        persistPresets()
    }

    /// One line for the menu: where the preset goes and what it switches on.
    func summary(for preset: ViewPreset) -> String {
        var parts = [title(for: SidebarItem(id: preset.selectionID))]
        if preset.selectionID == "calendar" {
            parts.append(CalendarScale(rawValue: preset.scale)?.title ?? "Week")
        }
        if !preset.showReminders && !preset.showCalendars {
            parts.append("nothing visible")
        } else if !preset.showReminders {
            parts.append("calendars only")
        } else if !preset.showCalendars {
            parts.append("reminders only")
        }
        if preset.flaggedOnly { parts.append("flagged") }
        if !preset.hiddenCalendarIDs.isEmpty { parts.append("\(preset.hiddenCalendarIDs.count) hidden") }
        return parts.joined(separator: " · ")
    }

    /// Drag-and-drop reordering in the sidebar. The dropdown iterates the same
    /// array, so both surfaces always agree on the order.
    func movePreset(_ id: UUID, before targetID: UUID) {
        guard let to = presets.firstIndex(where: { $0.id == targetID }) else { return }
        movePreset(id, toIndex: to)
    }

    /// `index` is the position in the *current* array, before the move; the
    /// insertion point shifts by one when the item came from above it.
    func movePreset(_ id: UUID, toIndex index: Int) {
        guard let from = presets.firstIndex(where: { $0.id == id }) else { return }
        var updated = presets
        let moving = updated.remove(at: from)
        var insertion = index
        if from < index { insertion -= 1 }
        updated.insert(moving, at: max(0, min(insertion, updated.count)))
        guard updated != presets else { return }
        presets = updated
        persistPresets()
    }

    /// Keyboard/menu fallback for the same thing.
    func movePreset(_ id: UUID, by offset: Int) {
        guard let from = presets.firstIndex(where: { $0.id == id }) else { return }
        let to = from + offset
        guard to >= 0, to < presets.count else { return }
        var updated = presets
        let moving = updated.remove(at: from)
        updated.insert(moving, at: to)
        presets = updated
        persistPresets()
    }

    private func persistPresets() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: Self.presetsKey)
        }
        defaults.set(activePresetID?.uuidString, forKey: Self.activePresetKey)
    }

    /// Grouped by account, for the sidebar.
    var calendarGroups: [CalendarGroup] {
        let grouped = Dictionary(grouping: calendars) { option -> String in
            option.source.isEmpty ? "Other" : option.source
        }
        return grouped.keys.sorted().map { key in
            CalendarGroup(
                id: key,
                name: key,
                calendars: (grouped[key] ?? []).sorted {
                    $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
                }
            )
        }
    }

    private func loadCalendars() {
        let found = eventStore.calendars(for: .event)
            .map(CalendarOption.init(calendar:))
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        calendars = found

        // Forget hidden ids for calendars that no longer exist.
        let ids = Set(found.map(\.id))
        let pruned = hiddenCalendarIDs.intersection(ids)
        if pruned != hiddenCalendarIDs {
            hiddenCalendarIDs = pruned
            persistHiddenCalendars()
        }
    }

    /// nil = no filtering. An empty array = everything hidden.
    private var eventCalendarFilter: [EKCalendar]? {
        guard !hiddenCalendarIDs.isEmpty else { return nil }
        return eventStore.calendars(for: .event)
            .filter { !hiddenCalendarIDs.contains($0.calendarIdentifier) }
    }

    // MARK: - Loading

    /// Call on the main thread.
    func reload() {
        let b = DayBounds()
        bounds = b

        if calendarAccess == .granted {
            loadCalendars()
            loadRangeEvents(bounds: b)
            applyEvents(bounds: b)
            loadWindowEvents()
        } else {
            calendars = []
            rangeEvents = []
            windowEvents = []
            events = [:]
        }

        guard reminderAccess == .granted else {
            tasks = [:]
            lists = []
            appleTags = [:]
            return
        }

        loadLists()

        guard showReminders else {
            tasks = [:]
            appleTags = [:]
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
                self.loadAppleTags(for: cards)
                self.rollForwardFinishedRepeats()
            }
        }
    }

    /// Completions that happened in Reminders.app, Siri or a widget are invisible
    /// to the incomplete-reminder fetch, so repeating series are advanced from a
    /// second, cheap pass over completed reminders — only when rules exist.
    private func rollForwardFinishedRepeats() {
        guard !repeatRules.isEmpty, !isRollingRepeats else { return }
        isRollingRepeats = true
        let predicate = eventStore.predicateForCompletedReminders(
            withCompletionDateStarting: nil, ending: nil, calendars: nil)
        eventStore.fetchReminders(matching: predicate) { [weak self] reminders in
            DispatchQueue.main.async {
                guard let self else { return }
                let pending = (reminders ?? []).filter {
                    self.repeatRules[$0.calendarItemIdentifier] != nil
                }
                guard !pending.isEmpty else {
                    self.isRollingRepeats = false
                    return
                }
                for reminder in pending { _ = self.rollForward(reminder) }
                self.isRollingRepeats = false
                self.reload()
            }
        }
    }

    private func fetchEvents(from start: Date, to end: Date) -> [EventCard] {
        let predicate = eventStore.predicateForEvents(
            withStart: start, end: end, calendars: eventCalendarFilter)
        return eventStore.events(matching: predicate)
            .filter { $0.status != .canceled }
            // Belt and braces: the predicate takes the calendar list, but EventKit
            // does not always honour it (delegated and shared calendars slip
            // through), so the hidden set is applied again on what comes back.
            .filter { event in
                !hiddenCalendarIDs.contains(event.calendar?.calendarIdentifier ?? "")
            }
            .map(EventCard.init(event:))
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                return lhs.start < rhs.start
            }
    }

    private func loadRangeEvents(bounds b: DayBounds) {
        guard showCalendars else {
            rangeEvents = []
            return
        }
        let end = Calendar.current.date(byAdding: .day, value: 16, to: b.startToday) ?? b.startDayAfter
        rangeEvents = fetchEvents(from: b.startToday, to: end)
    }

    private func applyEvents(bounds b: DayBounds) {
        var result: [Column: [EventCard]] = [:]
        result[.today] = rangeEvents.filter { $0.start < b.startTomorrow && $0.end > b.startToday }
        result[.tomorrow] = rangeEvents.filter { $0.start < b.startDayAfter && $0.end > b.startTomorrow }
        // Upcoming spans many days, so show the next handful of appointments
        // with their dates rather than everything out to the fetch limit.
        result[.upcoming] = Array(
            rangeEvents
                .filter { $0.start >= b.startDayAfter && $0.start < b.upcomingCutoff }
                .prefix(6)
        )
        events = result
    }

    /// One fetch wide enough for both the month grid and the selected week.
    private func loadWindowEvents() {
        guard calendarAccess == .granted, showCalendars else {
            windowEvents = []
            return
        }
        let calendar = Calendar.current
        var starts: [Date] = []
        var ends: [Date] = []

        if let first = monthGridDays.first { starts.append(first) }
        if let first = weekDays.first { starts.append(first) }
        if let last = monthGridDays.last,
           let end = calendar.date(byAdding: .day, value: 1, to: last) { ends.append(end) }
        if let last = weekDays.last,
           let end = calendar.date(byAdding: .day, value: 1, to: last) { ends.append(end) }

        guard let start = starts.min(), let end = ends.max() else {
            windowEvents = []
            return
        }
        windowEvents = fetchEvents(from: start, to: end)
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
                    // Same due minute: the task you just added belongs on top.
                    if lhs.created != rhs.created { return lhs.created > rhs.created }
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
        var list = scoped(tasks[column] ?? [])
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

    // MARK: - Navigation

    func select(_ item: SidebarItem) {
        guard selection != item else { return }
        selection = item
        UserDefaults.standard.set(item.id, forKey: Self.selectionKey)
        if item == .calendar {
            loadWindowEvents()
        }
    }

    func title(for item: SidebarItem) -> String {
        if case .list(let id) = item, let list = lists.first(where: { $0.id == id }) {
            return list.title
        }
        return item.title
    }

    // MARK: - Sidebar queries

    /// Every incomplete task, whichever column it would land in.
    var allTaskCards: [TaskCard] {
        tasks.values.flatMap { $0 }
    }

    func column(for task: TaskCard) -> Column {
        bounds.column(for: task.due)
    }

    /// Limits cards to the sidebar's list or tag scope. Everything else sees all.
    func scoped(_ cards: [TaskCard]) -> [TaskCard] {
        switch selection {
        case .list(let id):
            return cards.filter { $0.listID == id }
        case .tag(let value):
            return cards.filter { tags(for: $0).contains(value) }
        default:
            return cards
        }
    }

    func count(for item: SidebarItem) -> Int {
        switch item {
        case .myDay:
            return filtered(tasksOn(bounds.startToday, includingOverdue: true)).count
        case .allTasks:
            return filtered(allTaskCards).count
        case .next5Days:
            return filtered(next5Cards).count
        case .calendar:
            return 0
        case .list(let id):
            return filtered(allTaskCards.filter { $0.listID == id }).count
        case .tag(let value):
            return filtered(allTaskCards.filter { tags(for: $0).contains(value) }).count
        }
    }

    /// Today plus the four days after it.
    var next5Dates: [Date] {
        let calendar = Calendar.current
        return (0..<5).compactMap { calendar.date(byAdding: .day, value: $0, to: bounds.startToday) }
    }

    private var next5Cards: [TaskCard] {
        var cards = tasksOn(bounds.startToday, includingOverdue: true)
        for day in next5Dates.dropFirst() {
            cards.append(contentsOf: tasksOn(day))
        }
        return cards
    }

    /// Overdue items ride along with Today so nothing silently drops off.
    func tasksOn(_ day: Date, includingOverdue: Bool = false) -> [TaskCard] {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return allTaskCards.filter { card in
            guard let due = card.due else { return false }
            if includingOverdue && due < bounds.startToday { return true }
            return due >= start && due < end
        }
    }

    func eventsOn(_ day: Date) -> [EventCard] {
        guard showCalendars else { return [] }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        var seen = Set<String>()
        var found: [EventCard] = []
        for event in windowEvents + rangeEvents where isCalendarVisible(event.calendarID) {
            guard event.start < end && event.end > start else { continue }
            guard seen.insert(event.id).inserted else { continue }
            found.append(event)
        }
        return found.sorted { lhs, rhs in
            if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
            return lhs.start < rhs.start
        }
    }

    /// Search + flag filter, applied by every list-style view.
    func filtered(_ cards: [TaskCard]) -> [TaskCard] {
        var list = cards
        if flaggedOnly { list = list.filter(\.flagged) }
        let query = searchQuery
        guard !query.isEmpty else { return list }
        return list.filter { matchesSearch($0, query: query) }
    }

    private var searchQuery: String {
        searchText
            .trimmingCharacters(in: .whitespaces)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
    }

    /// Due date first, undated last, then priority, then title.
    func sortedForList(_ cards: [TaskCard]) -> [TaskCard] {
        cards.sorted { lhs, rhs in
            switch (lhs.due, rhs.due) {
            case let (left?, right?):
                if left != right { return left < right }
            case (nil, _?):
                return false
            case (_?, nil):
                return true
            case (nil, nil):
                break
            }
            if lhs.priority != rhs.priority { return lhs.priority.sortRank < rhs.priority.sortRank }
            if lhs.created != rhs.created { return lhs.created > rhs.created }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
    }

    // MARK: - Calendar navigation

    /// 42 days covering the visible month, Monday first.
    var monthGridDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: visibleMonth)  // 1 = Sunday
        let offset = (weekday + 5) % 7                                   // Monday-based
        guard let start = calendar.date(byAdding: .day, value: -offset, to: visibleMonth) else { return [] }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    /// Monday-first week containing the selected day.
    var weekDays: [Date] {
        let calendar = Calendar.current
        let weekday = calendar.component(.weekday, from: selectedDay)   // 1 = Sunday
        let offset = (weekday + 5) % 7                                   // Monday-based
        guard let monday = calendar.date(byAdding: .day, value: -offset, to: selectedDay) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: monday) }
    }

    func selectScale(_ scale: CalendarScale) {
        guard calendarScale != scale else { return }
        calendarScale = scale
        UserDefaults.standard.set(scale.rawValue, forKey: Self.calendarScaleKey)
        loadWindowEvents()
    }

    func toggleListsSection() {
        listsExpanded.toggle()
        UserDefaults.standard.set(listsExpanded, forKey: Self.listsExpandedKey)
    }

    func toggleTagsSection() {
        tagsExpanded.toggle()
        UserDefaults.standard.set(tagsExpanded, forKey: Self.tagsExpandedKey)
    }

    /// Tasks due that day that have a time-of-day — they belong in the grid.
    func timedTasksOn(_ day: Date) -> [TaskCard] {
        guard showReminders else { return [] }
        // No overdue carry-over here: the grid only draws reminders due on this
        // day. Overdue ones go to the all-day strip (see untimedTasksOn).
        return filtered(tasksOn(day)).filter { $0.hasTime }
    }

    /// Tasks due that day without a time — they live in the all-day strip.
    /// Reminders that belong to one calendar day column, with the one-day rule for
    /// overdue items applied: an overdue reminder rides along in today's column and
    /// is never drawn on the day it missed.
    func calendarTasksOn(_ day: Date) -> [TaskCard] {
        let calendar = Calendar.current
        let isToday = calendar.isDateInToday(day)
        return filtered(tasksOn(day, includingOverdue: isToday)).filter { card in
            guard let due = card.due else { return true }
            return calendar.startOfDay(for: due) >= bounds.startToday || isToday
        }
    }

    func untimedTasksOn(_ day: Date) -> [TaskCard] {
        guard showReminders else { return [] }
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        // Overdue reminders, timed or not, ride along in today's all-day strip.
        return calendarTasksOn(day)
            .filter { !$0.hasTime || ($0.due ?? start) < start }
    }

    func allDayEventsOn(_ day: Date) -> [EventCard] {
        eventsOn(day).filter { $0.isAllDay }
    }

    func timedEventsOn(_ day: Date) -> [EventCard] {
        eventsOn(day).filter { !$0.isAllDay }
    }

    /// ‹ › in the calendar header — steps by the active timeframe.
    func shiftPeriod(_ direction: Int) {
        let calendar = Calendar.current
        switch calendarScale {
        case .month:
            shiftMonth(by: direction)
        case .week, .agenda:
            guard let moved = calendar.date(byAdding: .day, value: 7 * direction, to: selectedDay) else { return }
            selectedDay = calendar.startOfDay(for: moved)
            visibleMonth = Self.monthStart(moved)
            loadWindowEvents()
        case .day:
            guard let moved = calendar.date(byAdding: .day, value: direction, to: selectedDay) else { return }
            selectedDay = calendar.startOfDay(for: moved)
            visibleMonth = Self.monthStart(moved)
            loadWindowEvents()
        }
    }

    func shiftMonth(by months: Int) {
        let calendar = Calendar.current
        guard let shifted = calendar.date(byAdding: .month, value: months, to: visibleMonth) else { return }
        visibleMonth = Self.monthStart(shifted)
        if !calendar.isDate(selectedDay, equalTo: shifted, toGranularity: .month) {
            selectedDay = calendar.startOfDay(for: shifted)
        }
        loadWindowEvents()
    }

    func selectDay(_ day: Date) {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        selectedDay = start
        if !calendar.isDate(start, equalTo: visibleMonth, toGranularity: .month) {
            visibleMonth = Self.monthStart(start)
        }
        loadWindowEvents()
    }

    /// The toolbar's Today button: re-anchor the calendar on today, clear the
    /// search and refresh, without changing which view you're in.
    func jumpToToday() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        selectedDay = today
        visibleMonth = Self.monthStart(today)
        searchText = ""
        reload()
        loadWindowEvents()
    }

    func goToToday() {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        selectedDay = today
        visibleMonth = Self.monthStart(today)
        select(.calendar)
        loadWindowEvents()
    }

    func isOverdue(_ task: TaskCard) -> Bool {
        guard let due = task.due else { return false }
        return due < bounds.startToday
    }

    /// True when anything is hidden or filtered — drives the toolbar icon.
    var hasActiveFilters: Bool {
        !showReminders || !showCalendars || flaggedOnly || !hiddenCalendarIDs.isEmpty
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

    /// The centred task dialog. One task at a time; opening it closes the rail so
    /// the same task cannot be edited in two places at once.
    func openTaskDialog(_ id: String) {
        inspectedTaskID = nil
        taskDialogID = id
    }

    func closeTaskDialog() {
        taskDialogID = nil
    }

    /// Every tag in use, plus the ones on the inspected card.
    var tagPool: [String] {
        var set = Set(tasks.values.flatMap { $0.flatMap { tags(for: $0) } })
        if let id = inspectedTaskID, let card = task(id) {
            set.formUnion(tags(for: card))
        }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// All tags currently in use, for the tag menu.
    var allTags: [String] {
        var set = Set(tasks.values.flatMap { $0.flatMap { tags(for: $0) } })
        for names in appleTags.values { set.formUnion(names) }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Apple Reminders tags

    /// `defaults write com.nixonshock.MacDay appleTagsEnabled -bool NO` disables
    /// the private-API read without a rebuild.
    private var appleTagsEnabled: Bool {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "appleTagsEnabled") == nil { return true }
        return defaults.bool(forKey: "appleTagsEnabled")
    }

    /// Reads Reminders' native tags off the main thread — one ReminderKit fetch
    /// per reminder, cached so a refresh only pays for new ids.
    private func loadAppleTags(for cards: [TaskCard]) {
        guard appleTagsEnabled else {
            appleTags = [:]
            appleTagsUnavailable = "Reading Reminders tags is turned off"
            return
        }
        guard tagBridge.prepare() else {
            appleTags = [:]
            appleTagsUnavailable = tagBridge.unavailableReason ?? "Reminders tags unavailable"
            return
        }
        appleTagsUnavailable = nil

        let ids = cards.map(\.id)
        let known = Set(appleTags.keys).union(tagCache.keys)
        let missing = ids.filter { !known.contains($0) }

        tagGeneration += 1
        let generation = tagGeneration
        let bridge = tagBridge
        let cached = appleTags.merging(tagCache) { current, _ in current }

        guard !missing.isEmpty else {
            appleTags = cached.filter { ids.contains($0.key) }
            tagCache = cached
            return
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            var found: [String: [String]] = [:]
            for id in missing {
                if let names = bridge.tagNames(for: id), !names.isEmpty {
                    found[id] = names
                }
            }
            DispatchQueue.main.async {
                guard let self, generation == self.tagGeneration else { return }
                self.tagCache = self.tagCache.merging(found) { _, new in new }
                var merged = cached
                merged.merge(found) { _, new in new }
                self.appleTags = merged.filter { ids.contains($0.key) }
            }
        }
    }

    private var tagCache: [String: [String]] = [:]

    /// Every tag on a card: Reminders' own tags plus MacDay's metadata tags.
    func tags(for card: TaskCard) -> [String] {
        var set = Set(card.tags)
        if let native = appleTags[card.id] { set.formUnion(native) }
        return set.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    // MARK: - Time-boxing

    /// How long a scheduled reminder occupies, in minutes. A reminder stores a due
    /// instant, never a duration, so the span of a time-boxed task is MacDay's own.
    @Published private(set) var taskDurations: [String: Int] = {
        (UserDefaults.standard.dictionary(forKey: "taskDurations") as? [String: Int]) ?? [:]
    }()

    func duration(for id: String) -> Int {
        taskDurations[id] ?? 30
    }

    func setDuration(_ id: String, _ minutes: Int) {
        var current = taskDurations
        current[id] = max(15, minutes)
        taskDurations = current
        UserDefaults.standard.set(current, forKey: "taskDurations")
    }

    /// The whole backlog: every task without a clock time, newest first.
    ///
    /// Deliberately not scoped to the visible week. A list whose size changes as you
    /// page the calendar reads as a bug even when the filtering is correct — and a
    /// backlog is a backlog wherever you are standing.
    func unscheduledBacklog() -> [TaskCard] {
        guard showReminders else { return [] }
        return filtered(allTaskCards)
            .filter { !$0.hasTime }
            .sorted { a, b in
                if a.created != b.created { return a.created > b.created }
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
    }

    /// Tasks with no time on the grid: what the untimed rail offers up for dragging.
    /// Undated tasks are included — "someday" is the most unscheduled a task gets.
    func unscheduledTasks(in days: [Date]) -> [TaskCard] {
        guard showReminders else { return [] }
        let calendar = Calendar.current
        let starts = Set(days.map { calendar.startOfDay(for: $0) })
        let firstStart = days.first.map { calendar.startOfDay(for: $0) }
        let includesToday = days.contains { calendar.isDateInToday($0) }

        let candidates = filtered(allTaskCards).filter { card in
            guard !card.hasTime else { return false }
            guard let due = card.due else { return true }
            let day = calendar.startOfDay(for: due)
            if starts.contains(day) { return true }
            // Overdue rides along with today, the same rule the all-day strip uses.
            if includesToday, let firstStart, day < firstStart { return true }
            return false
        }
        return candidates.sorted { a, b in
            switch (a.due, b.due) {
            case (nil, nil): return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            case (nil, _): return false
            case (_, nil): return true
            case (let x?, let y?): return x < y
            }
        }
    }

    /// Drops a task into a time slot: sets its due date and time, which is what
    /// makes the reminder draw as a block, and keeps one alarm in step with it.
    func schedule(_ id: String, on day: Date, atMinutes minutes: Int) {
        guard let reminder = reminder(id) else { return }
        let calendar = Calendar.current
        let startOfDay = calendar.startOfDay(for: day)
        guard let start = calendar.date(byAdding: .minute, value: minutes, to: startOfDay) else { return }

        reminder.dueDateComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: start)
        for alarm in reminder.alarms ?? [] where alarm.absoluteDate != nil {
            reminder.removeAlarm(alarm)
        }
        reminder.addAlarm(EKAlarm(absoluteDate: start))
        save(reminder)
    }

    /// Drags a reminder to another day in the all-day lane. The date changes, the
    /// clock time is dropped, and the alarm that carried it goes with it: the lane
    /// means "on this day", never "at midnight".
    func moveToDay(_ id: String, _ day: Date) {
        guard let reminder = reminder(id) else { return }
        // A drop back onto the day it already sits on must be a no-op: a stray
        // two-pixel drag that rewrites the reminder (and drops its alarm) makes the
        // column look like it reshuffled itself.
        let target = Calendar.current.dateComponents([.year, .month, .day], from: day)
        if let comps = reminder.dueDateComponents,
           comps.year == target.year, comps.month == target.month,
           comps.day == target.day, comps.hour == nil {
            return
        }
        for alarm in reminder.alarms ?? [] where alarm.absoluteDate != nil {
            reminder.removeAlarm(alarm)
        }
        let calendar = Calendar.current
        reminder.dueDateComponents = calendar.dateComponents([.year, .month, .day], from: day)
        var current = taskDurations
        current.removeValue(forKey: id)
        taskDurations = current
        UserDefaults.standard.set(current, forKey: "taskDurations")
        save(reminder)
    }

    /// Puts a task back in the rail: keeps the day, drops the clock time.
    func unschedule(_ id: String) {
        guard let reminder = reminder(id) else { return }
        for alarm in reminder.alarms ?? [] where alarm.absoluteDate != nil {
            reminder.removeAlarm(alarm)
        }
        if let comps = reminder.dueDateComponents {
            var dayOnly = DateComponents()
            dayOnly.year = comps.year
            dayOnly.month = comps.month
            dayOnly.day = comps.day
            reminder.dueDateComponents = dayOnly
        }
        var current = taskDurations
        current.removeValue(forKey: id)
        taskDurations = current
        UserDefaults.standard.set(current, forKey: "taskDurations")
        save(reminder)
    }

    // MARK: - Repeating reminders

    /// Keyed by `calendarItemIdentifier`. Reminders have no recurrence of their
    /// own, so this dictionary *is* the feature; losing it means losing the rules.
    private var isRollingRepeats = false

    @Published private(set) var repeatRules: [String: String] = {
        UserDefaults.standard.dictionary(forKey: "reminderRepeatRules") as? [String: String] ?? [:]
    }()

    func repeatRule(for id: String) -> ReminderRepeat? {
        repeatRules[id].flatMap(ReminderRepeat.init(rawValue:))
    }

    func setRepeat(_ rule: ReminderRepeat?, for id: String) {
        if let rule {
            repeatRules[id] = rule.rawValue
        } else {
            repeatRules.removeValue(forKey: id)
        }
        UserDefaults.standard.set(repeatRules, forKey: "reminderRepeatRules")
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
        addTask(title: title, due: bounds.targetDate(for: column), listID: nil)
    }

    /// The tag a task typed into the current collection should carry, if any.
    var captureTag: String? {
        if case .tag(let value) = selection { return value }
        return nil
    }

    /// nil due date = Someday. nil listID = the sidebar's list, else Reminders' default.
    /// `time` is only set when the typed line carried a clock ("tomorrow 9am");
    /// tags and priority come from CaptureParser.
    func addTask(title: String, due: Date?, time: (hour: Int, minute: Int)? = nil,
                 tags: [String] = [], priority: TaskPriority = .none,
                 listID: String?, tag: String? = nil,
                 repeatRule: ReminderRepeat? = nil) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let list = listID.flatMap { eventStore.calendar(withIdentifier: $0) } ?? newTaskList
        guard let list else {
            errorMessage = "No Reminders list available. Open Reminders and create a list first."
            return
        }

        let reminder = EKReminder(eventStore: eventStore)
        reminder.title = trimmed
        reminder.calendar = list
        reminder.priority = priority.rawValue
        if let due {
            var comps = Calendar.current.dateComponents([.year, .month, .day], from: due)
            if let time {
                comps.hour = time.hour
                comps.minute = time.minute
            }
            reminder.dueDateComponents = comps
        }
        // A task typed into a tag's board carries that tag, on top of any tags the
        // line itself spelled out.
        var inherited: String?
        if case .tag(let value) = selection { inherited = value }
        var names = tags
        if let extra = tag ?? inherited, !extra.isEmpty { names.append(extra) }
        let normalised = TaskMeta.normalize(names.joined(separator: ","))
        if !normalised.isEmpty || flaggedOnly {
            var meta = TaskMeta()
            meta.tags = normalised
            // Typing into the Flagged filter should keep the new task in view: a
            // board filtered to flagged items would otherwise swallow it on save.
            meta.flagged = flaggedOnly
            reminder.notes = meta.notes(appendedTo: "")
        }
        save(reminder)
        // The rule is keyed by identifier, which only exists once the reminder is
        // saved — so it is attached after, and the published dictionary tells the
        // UI about it without another fetch.
        if let repeatRule {
            setRepeat(repeatRule, for: reminder.calendarItemIdentifier)
        }
    }

    /// Everything the capture line already worked out: title, due date (with its
    /// clock), tags and priority. A date the line did not mention falls back to the
    /// column the field sits in.
    func addTask(_ capture: ParsedCapture, fallbackDue: Date?, listID: String?,
                 repeatRule: ReminderRepeat? = nil) {
        let cal = Calendar.current
        var time: (hour: Int, minute: Int)?
        if capture.hasTime, let due = capture.due {
            time = (hour: cal.component(.hour, from: due), minute: cal.component(.minute, from: due))
        }
        addTask(title: capture.title,
                due: capture.due ?? fallbackDue,
                time: time,
                tags: capture.tags,
                priority: capture.priority,
                listID: listID,
                repeatRule: repeatRule)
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
        _ = rollForward(reminder)
        save(reminder)
    }

    /// Creates the next occurrence of a repeating reminder, and moves the rule
    /// onto it so the series can only roll once per completion. Returns the new
    /// reminder so the caller can fold it into the in-memory lists without a
    /// full refetch.
    @discardableResult
    private func rollForward(_ reminder: EKReminder) -> EKReminder? {
        let id = reminder.calendarItemIdentifier
        guard let rule = repeatRule(for: id) else { return nil }

        let calendar = Calendar.current
        // A reminder with no due date has nothing to advance; repeating one would
        // silently invent a schedule, so the rule is dropped instead.
        guard let components = reminder.dueDateComponents,
              let base = calendar.date(from: components) else {
            setRepeat(nil, for: id)
            return nil
        }

        let next = rule.advance(base)
        let nextComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute], from: next
        )

        let successor = EKReminder(eventStore: eventStore)
        successor.title = reminder.title
        successor.notes = reminder.notes
        successor.priority = reminder.priority
        successor.calendar = reminder.calendar
        successor.dueDateComponents = nextComponents
        if components.hour != nil {
            // Timed reminders carry an absolute alarm in this app; keep the shape.
            successor.addAlarm(EKAlarm(absoluteDate: next))
        }

        do {
            try eventStore.save(successor, commit: true)
        } catch {
            errorMessage = "Couldn’t create the next “\(reminder.title ?? "reminder")”: "
                + error.localizedDescription
            return nil
        }
        setRepeat(rule, for: successor.calendarItemIdentifier)
        setRepeat(nil, for: id)
        return successor
    }

    /// Rolls any reminder that was completed elsewhere — Reminders.app, Siri, a
    /// widget — because the completion is only visible to us on the next fetch.
    private func rollForwardCompletedElsewhere(_ reminders: [EKReminder]) {
        for reminder in reminders where reminder.isCompleted {
            let id = reminder.calendarItemIdentifier
            guard repeatRule(for: id) != nil else { continue }
            _ = rollForward(reminder)
        }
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


// MARK: - Editing calendar appointments

extension PlannerStore {
    /// Only calendars that accept writes — subscribed and birthday feeds would
    /// otherwise appear in the picker and fail on save.
    var writableEventCalendars: [EKCalendar] {
        eventStore.calendars(for: .event).filter { $0.allowsContentModifications }
    }

    /// The live EventKit object behind an identifier.
    ///
    /// `event(withIdentifier:)` can miss a recurring occurrence, so fall back to
    /// the calendar item before declaring the event gone.
    private func liveEvent(_ id: String) -> EKEvent? {
        if let event = eventStore.event(withIdentifier: id) { return event }
        return eventStore.calendarItem(withIdentifier: id) as? EKEvent
    }

    /// Default start for a new event: the next quarter hour today, otherwise
    /// 9:00 on the chosen day. Snapping to the quarter matches Calendar.
    func defaultEventStart(on day: Date) -> Date {
        let cal = Calendar.current
        if cal.isDateInToday(day) {
            let now = Date()
            let minutes = cal.component(.minute, from: now)
            let add = minutes % 15 == 0 ? 0 : 15 - minutes % 15
            let base = cal.date(bySetting: .second, value: 0, of: now) ?? now
            return cal.date(byAdding: .minute, value: add, to: base) ?? now
        }
        return cal.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? day
    }

    /// Start a brand-new event on a writable calendar. Nothing is written until Save.
    func beginNewEvent(start: Date, end: Date? = nil, allDay: Bool = false) {
        guard let calendar = writableEventCalendars.first else {
            errorMessage = "There is no calendar you can write to. Add one in Calendar, then try again."
            return
        }
        let finish = end ?? start.addingTimeInterval(allDay ? 0 : 3600)
        eventDraft = EventDraft(newStart: start,
                                newEnd: allDay ? start.addingTimeInterval(86400) : finish,
                                calendarID: calendar.calendarIdentifier,
                                isAllDay: allDay)
    }

    /// Delete straight from a card, after the sheet-free confirm.
    /// The live EKEvent for exactly the occurrence the user clicked.
    ///
    /// `eventStore.event(withIdentifier:)` hands back the series master for a
    /// recurring identifier, and `remove(master, span: .thisEvent)` silently does
    /// nothing — that is why "Delete Event" appeared to work and changed nothing.
    /// Match the occurrence by its start time inside the day instead.
    private func liveOccurrence(identifier: String, start: Date, title: String) -> EKEvent? {
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: start)
        guard let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return nil }
        let predicate = eventStore.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
        let candidates = eventStore.events(matching: predicate)
        return candidates.first { event in
            event.eventIdentifier == identifier
                && abs(event.startDate.timeIntervalSince(start)) < 120
        } ?? candidates.first {
            abs($0.startDate.timeIntervalSince(start)) < 60 && ($0.title ?? "") == title
        }
    }

    /// Ask the window to confirm before deleting. Every delete entry point goes
    /// through here so a recurring event never deletes the wrong thing by accident.
    func requestDelete(_ card: EventCard) {
        guard let event = liveEvent(card.eventID) ?? liveOccurrence(identifier: card.eventID,
                                                                    start: card.start,
                                                                    title: card.title) else {
            errorMessage = "That event no longer exists."
            reload()
            return
        }
        pendingEventIsRecurring = event.hasRecurrenceRules
        eventPendingDeletion = card
    }

    func cancelDeleteEvent() {
        eventPendingDeletion = nil
    }

    /// Delete the occurrence the user picked, or the whole series.
    func confirmDeleteEvent(scope: EventDeletionScope) {
        guard let card = eventPendingDeletion else { return }
        eventPendingDeletion = nil

        let target: EKEvent?
        let span: EKSpan
        switch scope {
        case .occurrence:
            span = .thisEvent
            target = liveOccurrence(identifier: card.eventID, start: card.start, title: card.title)
                ?? liveEvent(card.eventID)
        case .series:
            // Removing the master with .futureEvents takes every occurrence with it,
            // including the ones before the clicked date.
            span = .futureEvents
            target = (eventStore.calendarItem(withIdentifier: card.eventID) as? EKEvent)
                ?? liveOccurrence(identifier: card.eventID, start: card.start, title: card.title)
        }

        guard let event = target else {
            errorMessage = "That event no longer exists."
            reload()
            return
        }

        do {
            try eventStore.remove(event, span: span, commit: true)
        } catch {
            errorMessage = "Couldn’t delete the event: \(error.localizedDescription)"
            return
        }

        reload()
        notifyEventChange()

        // Read back: EventKit can accept a removal for a recurring occurrence and
        // still show the event next to a stale cache, so say so instead of letting
        // the user guess whether the click worked.
        let calendar = Calendar.current
        let dayStart = calendar.startOfDay(for: card.start)
        if let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) {
            let predicate = eventStore.predicateForEvents(withStart: dayStart, end: dayEnd, calendars: nil)
            let stillThere = eventStore.events(matching: predicate).contains { candidate in
                guard candidate.eventIdentifier == card.eventID else { return false }
                return abs(candidate.startDate.timeIntervalSince(card.start)) < 120
            }
            if stillThere {
                errorMessage = scope == .series
                    ? "The series is still on the calendar. It may belong to a shared calendar the Mac can’t change."
                    : "That occurrence is still on the calendar. It may be a single occurrence of a series you don’t own."
            }
        }
    }

    func delete(_ card: EventCard) {
        // Kept for callers that already decided (no confirmation); UI code uses
        // requestDelete(_:) so the user gets the this-event / whole-series choice.
        requestDelete(card)
    }

    /// Resolve a card from an identifier, for views that only stored the id.
    func eventCard(withID id: String) -> EventCard? {
        guard let event = liveEvent(id) else { return nil }
        return EventCard(event: event)
    }

    /// Open the editor for a card the calendar just rendered.
    func beginEditing(_ card: EventCard) {
        guard let event = liveEvent(card.eventID) else {
            errorMessage = "That event no longer exists."
            return
        }
        eventDraft = EventDraft(event: event)
    }

    func saveEditingEvent() {
        guard let draft = eventDraft else { return }

        if draft.isNew {
            guard let calendar = eventStore.calendar(withIdentifier: draft.calendarID),
                  calendar.allowsContentModifications else {
                errorMessage = "That calendar is read-only. Pick another one."
                return
            }
            let event = EKEvent(eventStore: eventStore)
            event.calendar = calendar
            event.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
            event.isAllDay = draft.isAllDay
            event.startDate = draft.start
            event.endDate = max(draft.end, draft.start.addingTimeInterval(60))
            event.location = draft.location.isEmpty ? nil : draft.location
            event.notes = draft.notes.isEmpty ? nil : draft.notes
            applyExtraFields(from: draft, to: event)
            do {
                try eventStore.save(event, span: .thisEvent, commit: true)
                eventDraft = nil
                reload()
                if let check = liveEvent(event.eventIdentifier ?? "") {
                    if check.title != event.title {
                        errorMessage = "EventKit accepted the event but didn’t keep it — "
                            + "that calendar may be read-only."
                    } else if let savedStart = check.startDate,
                              abs(savedStart.timeIntervalSince(draft.start)) > 60 {
                        // The event exists but not where it was asked to be: say so
                        // instead of letting it look like the drag was wrong.
                        errorMessage = "The calendar stored this event at "
                            + savedStart.formatted(date: .abbreviated, time: .shortened)
                            + " instead of "
                            + draft.start.formatted(date: .abbreviated, time: .shortened)
                            + " — check the time zone of that calendar."
                    }
                } else {
                    errorMessage = "Couldn’t read the new event back — check it in Calendar."
                }
            } catch {
                errorMessage = "Couldn’t create the event: \(error.localizedDescription)"
            }
            return
        }

        guard let event = liveEvent(draft.eventID) else {
            errorMessage = "That event no longer exists."
            eventDraft = nil
            return
        }
        if let calendar = eventStore.calendar(withIdentifier: draft.calendarID),
           calendar.allowsContentModifications {
            event.calendar = calendar
        }
        event.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        event.isAllDay = draft.isAllDay
        event.startDate = draft.start
        event.endDate = max(draft.end, draft.start.addingTimeInterval(60))
        event.location = draft.location.isEmpty ? nil : draft.location
        event.notes = draft.notes.isEmpty ? nil : draft.notes
        applyExtraFields(from: draft, to: event)
        let wantedTitle = event.title
        let wantedStart = event.startDate ?? .distantPast
        // A repeating event needs an explicit scope; EventKit has only two.
        let span: EKSpan = (draft.isRecurring && draft.applyToFuture) ? .futureEvents : .thisEvent
        do {
            try eventStore.save(event, span: span, commit: true)
            eventDraft = nil
            reload()
            notifyEventChange()

            // Prove the write landed instead of assuming it: EventKit answers
            // "successfully" for calendars that silently refuse the change.
            // A series-wide change re-anchors the identifiers, so the read-back
            // only means something for a single occurrence.
            if span == .thisEvent, let check = liveEvent(draft.eventID) {
                let checkStart = check.startDate ?? .distantPast
                if check.title != wantedTitle
                    || abs(checkStart.timeIntervalSince(wantedStart)) > 1 {
                    errorMessage = "EventKit accepted the edit but the event didn’t change. "
                        + "That calendar is probably read-only (subscribed or shared without write access)."
                }
            } else {
                errorMessage = "Saved, but the event could not be read back — check it in Calendar."
            }
        } catch {
            errorMessage = "Couldn’t save the event: \(error.localizedDescription)"
        }
    }

    func deleteEditingEvent() {
        guard let draft = eventDraft else { return }
        let span: EKSpan = (draft.isRecurring && draft.applyToFuture) ? .futureEvents : .thisEvent
        // Same trap as the grid menu: for a recurring series the identifier resolves
        // to the master, and .thisEvent on the master is a silent no-op. Resolve the
        // occurrence by its start time when deleting just one.
        let target: EKEvent?
        if span == .futureEvents {
            target = (eventStore.calendarItem(withIdentifier: draft.eventID) as? EKEvent)
                ?? liveEvent(draft.eventID)
        } else {
            target = liveOccurrence(identifier: draft.eventID, start: draft.start, title: draft.title)
                ?? liveEvent(draft.eventID)
        }
        guard let event = target else {
            eventDraft = nil
            return
        }
        do {
            try eventStore.remove(event, span: span, commit: true)
            eventDraft = nil
            reload()
            notifyEventChange()
        } catch {
            errorMessage = "Couldn’t delete the event: \(error.localizedDescription)"
        }
    }

    /// Everything Apple Calendar's inspector can set: link, availability, time
    /// zone, repeat rule and alerts. Kept in one place so create and edit cannot
    /// drift apart.
    private func applyExtraFields(from draft: EventDraft, to event: EKEvent) {
        let trimmedURL = draft.urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        event.url = trimmedURL.isEmpty ? nil : URL(string: trimmedURL)
        event.availability = draft.availability
        event.timeZone = draft.timeZoneID.isEmpty ? nil : TimeZone(identifier: draft.timeZoneID)

        if let rule = draft.makeRecurrenceRule() {
            event.recurrenceRules = [rule]
        } else {
            event.recurrenceRules = nil
        }

        if draft.alerts.isEmpty {
            event.alarms = nil
        } else {
            // An existing series carries its own alarms; replace rather than append.
            event.alarms = draft.alerts.map { EKAlarm(relativeOffset: TimeInterval(-$0 * 60)) }
        }
    }

    func closeEventEditor() {
        eventDraft = nil
    }

    /// EventKit notifies the store of our own writes too, but only after a delay;
    /// this refreshes the views immediately so the change is visible at once.
    private func notifyEventChange() {
        DispatchQueue.main.async { [weak self] in
            self?.reload()
        }
    }
}

// MARK: - Menu bar

extension PlannerStore {
    /// What the user asked the menu bar to show.
    private var menuMode: String {
        UserDefaults.standard.string(forKey: "menuBarContent") ?? "auto"
    }

    private var menuIncludesAllDay: Bool {
        UserDefaults.standard.bool(forKey: "menuBarIncludeAllDay")
    }

    /// Which single item the menu bar should summarise.
    ///
    /// auto  — next appointment (only while Calendars is on), else next reminder
    /// reminders — reminders only
    /// events — appointments only, regardless of the Calendars toggle
    func menuBarFocus() -> MenuBarFocus? {
        // Both filter chips are view state; the menu bar answers to everything.
        if menuMode != "reminders" {
            if let event = upcomingMenuEvents(limit: 1).first { return focus(for: event) }
        }
        if menuMode != "events", let task = upcomingMenuTasks(limit: 1).first {
            return MenuBarFocus(
                icon: "checklist",
                detail: task.due.map { Self.menuDay($0) } ?? "",
                title: task.title,
                isEvent: false
            )
        }
        return nil
    }

    /// Rows for the menu bar panel.
    func menuBarRows() -> [MenuBarRow] {
        // Both filter chips are view state; the menu bar answers to everything.
        if menuMode != "reminders" {
            let events = upcomingMenuEvents(limit: 3)
            if !events.isEmpty { return events.map(row(for:)) }
        }
        guard menuMode != "events" else { return [] }
        return upcomingMenuTasks(limit: 3).map { task in
            MenuBarRow(
                id: task.id,
                title: task.title,
                detail: task.due.map { Self.menuDay($0) } ?? "No due date",
                tint: task.listColor,
                isEvent: false,
                taskID: task.id,
                event: nil
            )
        }
    }

    private func focus(for event: EventCard) -> MenuBarFocus {
        if event.isAllDay {
            return MenuBarFocus(icon: "calendar", detail: "All day", title: event.title, isEvent: true)
        }
        let inProgress = event.start <= Date()
        return MenuBarFocus(
            icon: "calendar",
            detail: inProgress ? "now" : Self.menuTime(event.start),
            title: event.title,
            isEvent: true
        )
    }

    private func row(for event: EventCard) -> MenuBarRow {
        let detail: String
        if event.isAllDay {
            detail = "All day"
        } else if event.start <= Date() {
            detail = "Now · until " + Self.menuTime(event.end)
        } else {
            detail = Self.menuTime(event.start) + " – " + Self.menuTime(event.end)
        }
        return MenuBarRow(id: event.id, title: event.title, detail: detail,
                          tint: event.color, isEvent: true, taskID: nil, event: event)
    }

    /// Settings → Menu bar → Follow the current view. Off, the menu bar answers to
    /// the whole account; on, it answers to what the window is showing.
    var menuBarFollowsView: Bool {
        get { UserDefaults.standard.bool(forKey: "menuBarFollowsView") }
        set { UserDefaults.standard.set(newValue, forKey: "menuBarFollowsView") }
    }

    /// A view can narrow the menu bar, but it must never empty it: if the scope
    /// leaves nothing, the whole account answers instead. A status item that goes
    /// quiet because a filter is on is worse than one showing an extra appointment.
    private func restrictEvents(_ cards: [EventCard]) -> [EventCard] {
        guard menuBarFollowsView else { return cards }
        let scoped = cards.filter { !hiddenCalendarIDs.contains($0.calendarID) }
        return scoped.isEmpty ? cards : scoped
    }

    private func restrictTasks(_ cards: [TaskCard]) -> [TaskCard] {
        guard menuBarFollowsView else { return cards }
        let scoped: [TaskCard]
        switch selection {
        case .list(let id):
            scoped = cards.filter { $0.listID == id }
        case .tag(let value):
            scoped = cards.filter { $0.tags.contains(value) }
        default:
            return cards
        }
        return scoped.isEmpty ? cards : scoped
    }

    private func upcomingMenuEvents(limit: Int) -> [EventCard] {
        let now = Date()
        guard let end = Calendar.current.date(byAdding: .day, value: 14, to: now) else { return [] }
        let predicate = eventStore.predicateForEvents(withStart: now.addingTimeInterval(-6 * 3600),
                                                      end: end,
                                                      calendars: nil)
        let includeAllDay = menuIncludesAllDay
        let visible = eventStore.events(matching: predicate).filter { event in
            // `endDate` is an implicitly-unwrapped optional — unwrap before comparing.
            guard let endDate = event.endDate, endDate > now else { return false }
            if event.isAllDay && !includeAllDay { return false }
            // Hidden calendars are applied later, and only when Settings says the
            // menu bar should follow the view. By default the bar reports the whole
            // account: a view that hides a calendar says what the window shows, and
            // must not make an appointment disappear from the menu bar.
            return true
        }
        let sorted = visible
            .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
            .map(EventCard.init(event:))
        return Array(restrictEvents(sorted).prefix(limit))
    }

    private func upcomingMenuTasks(limit: Int) -> [TaskCard] {
        let sorted = allTaskCards
            .filter { $0.due != nil }
            .sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
        return Array(restrictTasks(sorted).prefix(limit))
    }

    static func menuTime(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }

    static func menuDay(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "Today " + menuTime(date) }
        if cal.isDateInTomorrow(date) { return "Tomorrow " + menuTime(date) }
        return date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}
