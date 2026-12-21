import SwiftUI
import EventKit

// MARK: - Per-view UI state
// Plain ObservableObjects instead of @State: on the macOS 27 SDK @State is a macro,
// and the Command Line Tools toolchain doesn't ship the SwiftUI macro plugin.

final class ColumnUIState: ObservableObject {
    @Published var isTargeted = false
    @Published var isAdding = false
    @Published var newTitle = ""
}

final class CardUIState: ObservableObject {
    @Published var hovering = false
    @Published var checked = false
    @Published var renaming = false
    @Published var draft = ""
}

// MARK: - Root

struct RootView: View {
    @EnvironmentObject var store: PlannerStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            switch store.reminderAccess {
            case .unknown:
                ProgressView("Connecting to Reminders…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .denied:
                AccessNeededView()
            case .granted:
                workspace
            }
        }
        .background(Color.dynamic(light: 0xFCFAF7, dark: 0x1E1E20))
        // Attached to the whole window, not to the content pane: when the toolbar
        // belongs to a subview, macOS insets that subview but lets the sidebar run
        // under the titlebar, so the traffic lights sat on top of the first row.
        .navigationTitle("")
        .searchable(text: $store.searchText, placement: .toolbar, prompt: "Search tasks and tags")
        .toolbar {
            // Variant A: icon, app name, chevron, view name — plain text, no fills.
            // macOS draws its own container around toolbar items, so any
            // background of ours would read as a pill inside a pill.
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) { store.sidebarVisible.toggle() }
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .help("Show or hide the sidebar (\u{2303}\u{2318}S)")

                    Text("MacDay")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    Text("\u{203A}")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 3)

                    Text(store.title(for: store.selection))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
                // Order matters: size to content first, then pad, then re-measure.
                // Padding applied before fixedSize is measured inside the content
                // and never reaches the capsule edge; a fixed frame(width:) clips.
                .fixedSize()
                .padding(.horizontal, 12)
                .id(store.title(for: store.selection))
            }
            // Gear and the three filters are ONE toolbar entry on purpose: separate
            // entries get merged into a shared capsule that hugs their content, so
            // the first icon and the last word touch the glass edge.
            ToolbarItem(placement: .automatic) {
                if showsLayoutToggle {
                    Picker("Layout", selection: layoutBinding) {
                        Image(systemName: "square.grid.2x2").tag(PlannerStore.CollectionLayout.board)
                        Image(systemName: "list.bullet").tag(PlannerStore.CollectionLayout.list)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                    .help("Show this collection as a board or as a list")
                }
            }
            ToolbarItem(placement: .automatic) {
                HStack(spacing: 8) {
                    if store.selection == .calendar {
                        Button {
                            store.beginNewEvent(start: store.defaultEventStart(on: store.selectedDay))
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .medium))
                        }
                        .buttonStyle(.plain)
                        .help("New event (\u{2325}\u{2318}N)")

                    }
                    Button {
                        openSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .help("Settings (\u{2318},)")

                    FilterChip(title: "Reminders", tint: .blue, isOn: $store.showReminders,
                               help: "Show or hide reminders on the board")
                    FilterChip(title: "Calendars", tint: .red, isOn: $store.showCalendars,
                               help: "Show or hide calendar events")
                    FilterChip(title: "Flagged", tint: .orange, isOn: $store.flaggedOnly,
                               help: "Only show tasks flagged as important")
                }
                .fixedSize()
                .padding(.horizontal, 10)
            }
        }
        // No window-toolbar material: on macOS 26 every toolbar item is drawn
        // inside a glass capsule, which turned the flat title into one big pill.
        .toolbarBackground(.hidden, for: .windowToolbar)
        // Deleting a preset is one click away in two menus, so it asks once, here,
        // where the sheet is attached to the window rather than to a menu.
        .alert("Delete view?", isPresented: Binding(
            get: { store.presetPendingDeletion != nil },
            set: { if !$0 { store.presetPendingDeletion = nil } }
        ), presenting: store.presetPendingDeletion) { preset in
            Button("Delete", role: .destructive) { store.confirmDeletePreset() }
            Button("Cancel", role: .cancel) { store.presetPendingDeletion = nil }
        } message: { preset in
            Text("“\(preset.name)” will be removed. Your tasks and calendars are not touched.")
        }
        // A list takes its reminders with it, so it asks — and says so plainly.
        .alert("Delete list?", isPresented: Binding(
            get: { store.listPendingDeletion != nil },
            set: { if !$0 { store.listPendingDeletion = nil } }
        ), presenting: store.listPendingDeletion) { list in
            Button("Delete “\(list.title)”", role: .destructive) { store.confirmDeleteList() }
            Button("Cancel", role: .cancel) { store.listPendingDeletion = nil }
        } message: { list in
            Text("“\(list.title)” and every reminder inside it will be deleted from Reminders, on all your devices. This cannot be undone.")
        }
        // Every event delete lands here: a recurring event has two answers, and the
        // grid menu cannot know which one the user meant.
        .alert(store.pendingEventIsRecurring ? "Delete recurring event?" : "Delete event?",
               isPresented: Binding(
                   get: { store.eventPendingDeletion != nil },
                   set: { if !$0 { store.cancelDeleteEvent() } }
               ),
               presenting: store.eventPendingDeletion) { card in
            if store.pendingEventIsRecurring {
                Button("Delete This Event", role: .destructive) {
                    store.confirmDeleteEvent(scope: .occurrence)
                }
                Button("Delete All Events", role: .destructive) {
                    store.confirmDeleteEvent(scope: .series)
                }
            } else {
                Button("Delete Event", role: .destructive) {
                    store.confirmDeleteEvent(scope: .occurrence)
                }
            }
            Button("Cancel", role: .cancel) { store.cancelDeleteEvent() }
        } message: { card in
            Text(store.pendingEventIsRecurring
                 ? "“\(card.title)” repeats. Delete just the one on \(card.start.formatted(date: .abbreviated, time: .shortened)), or every event in the series?"
                 : "“\(card.title)” will be removed from your calendar.")
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private var workspace: some View {
        HStack(spacing: 0) {
            if store.sidebarVisible {
                SidebarView()
                Divider()
            }
            main
            if let id = store.inspectedTaskID, let task = store.task(id) {
                Divider()
                InspectorView(task: task)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.16), value: store.inspectedTaskID)
        .onExitCommand {
            if store.inspectedTaskID != nil { store.closeInspector() }
        }
        .modifier(KeyboardMonitor())
        .sheet(isPresented: Binding(
            get: { store.taskDialogID != nil },
            set: { if !$0 { store.closeTaskDialog() } }
        )) {
            if let id = store.taskDialogID {
                TaskDialog(taskID: id)
                    .environmentObject(store)
            }
        }
    }

    private var main: some View {
        VStack(spacing: 0) {
            if !AppInstaller.isInstalled {
                InstallBanner()
            }
            if store.calendarAccess == .denied {
                calendarBanner
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(item: $store.eventDraft) { draft in
            EventEditorView(draft: draft)
                .environmentObject(store)
        }
        .onAppear {
            // Handed to the menu bar popover, which lives outside any scene.
            SettingsOpener.shared.open = { openWindow(id: "settings") }
        }
    }

    /// Opens the Settings window.
    ///
    /// The `showSettingsWindow:` selector is the common recipe but it needs a
    /// responder chain that is willing to handle it — from a toolbar button with
    /// no key window it silently does nothing. A `Window` scene with an id can be
    /// opened directly instead, which works regardless of focus.
    private func openSettings() {
        openWindow(id: "settings")
        NSApp.activate(ignoringOtherApps: true)
    }

    private var showsLayoutToggle: Bool {
        switch store.selection {
        case .allTasks, .list, .tag: return true
        case .myDay, .next5Days, .calendar: return false
        }
    }

    private var layoutBinding: Binding<PlannerStore.CollectionLayout> {
        Binding(get: { store.layout(for: store.selection) },
                set: { store.setLayout($0, for: store.selection) })
    }

    private var pageSubtitle: String? {
        switch store.selection {
        case .myDay:
            return store.bounds.startToday.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .allTasks, .list, .tag:
            let count = store.filtered(store.scoped(store.allTaskCards)).count
            return count == 1 ? "1 task" : "\(count) tasks"
        case .next5Days, .calendar:
            return nil
        }
    }

    @ViewBuilder private var content: some View {
        switch store.selection {
        case .myDay:
            MyDayView()
        case .next5Days:
            Next5DaysView()
        case .allTasks, .list, .tag:
            // The board is the default for every task collection; a long list can
            // be switched to rows, and each collection remembers its own choice.
            if store.layout(for: store.selection) == .list {
                TaskListView()
            } else {
                BoardView()
            }
        case .calendar:
            CalendarView()
        }
    }

    private var calendarBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar.badge.exclamationmark")
            Text("Calendar access is off, so events are hidden.")
            Spacer()
            Button("Turn On…") { store.openPrivacySettings(for: .event) }
                .buttonStyle(.link)
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
    }

}

struct AccessNeededView: View {
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checklist")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
            Text("MacDay needs access to Reminders")
                .font(.title2.weight(.semibold))
            Text("Your tasks live in Apple Reminders. Turn on Full Access for MacDay in System Settings → Privacy & Security → Reminders, then come back.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420)
            HStack {
                Button("Open System Settings") { store.openPrivacySettings(for: .reminder) }
                    .buttonStyle(.borderedProminent)
                Button("Try Again") { store.refreshAccess() }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Board

struct BoardView: View {
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            ForEach(Column.allCases) { column in
                ColumnView(column: column)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Column

struct ColumnView: View {
    let column: Column
    @EnvironmentObject var store: PlannerStore

    @StateObject private var ui = ColumnUIState()
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let tasks = store.visibleTasks(in: column)
        let events = store.visibleEvents(in: column)

        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Text(column.title)
                    .font(.system(size: 26, weight: .semibold))
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                if !tasks.isEmpty {
                    Text("\(tasks.count)")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 14)

            ScrollView {
                VStack(spacing: 10) {
                    ForEach(events) { event in
                        EventCardView(event: event, showsDate: column == .upcoming)
                    }
                    ForEach(tasks) { task in
                        TaskCardView(task: task, column: column)
                            .transition(.asymmetric(insertion: .opacity,
                                                    removal: .opacity.combined(with: .scale(scale: 0.95))))
                    }
                    if tasks.isEmpty && events.isEmpty {
                        Text(emptyMessage)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 18)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }

            // Always-on quick add, so a task is one click away in any column.
            if store.showReminders {
                addField
                    .padding(.horizontal, 14)
                    .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(column.background)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(column.accent.opacity(ui.isTargeted ? 0.9 : 0), lineWidth: 2)
        )
        .animation(.easeOut(duration: 0.12), value: ui.isTargeted)
        .animation(.easeInOut(duration: 0.2), value: tasks.map(\.id))
        .dropDestination(for: String.self) { ids, _ in
            for id in ids { store.move(id, to: column) }
            return !ids.isEmpty
        } isTargeted: { targeted in
            ui.isTargeted = targeted
        }
        .onChange(of: store.focusColumn) { target in
            guard target == column else { return }
            store.focusColumn = nil
            startAdding()
        }
    }

    private var emptyMessage: String {
        if !store.showReminders && !store.showCalendars {
            return "Reminders and calendars are both hidden."
        }
        if !store.searchText.isEmpty {
            return "No matches."
        }
        return column.emptyText
    }

    private var addField: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle")
                .font(.system(size: 16))
                .foregroundStyle(.tertiary)
            TextField("Add task", text: $ui.newTitle)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($fieldFocused)
                .onSubmit {
                    store.addTask(CaptureParser.parse(ui.newTitle),
                                  fallbackDue: store.bounds.targetDate(for: column), listID: nil)
                    ui.newTitle = ""
                    fieldFocused = true
                }
                .onExitCommand {
                    ui.newTitle = ""
                    fieldFocused = false
                }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
    }

    private func startAdding() {
        ui.isAdding = true
        DispatchQueue.main.async { fieldFocused = true }
    }

}

// MARK: - Cards

private struct CardBackground: ViewModifier {
    var hovering: Bool = false
    /// List views pass a denser card: the same row, 8 pt less tall, so a day of
    /// tasks fits on screen without scrolling.
    var compact: Bool = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, compact ? 12 : 14)
            .padding(.vertical, compact ? 7 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .textBackgroundColor))
                    .shadow(color: .black.opacity(hovering ? 0.10 : 0.04), radius: hovering ? 6 : 2, y: 1)
            )
    }
}

struct TaskCardView: View {
    let task: TaskCard
    let column: Column
    /// List-style views show the date on today/tomorrow cards too.
    var showsDate: Bool = false
    var compact: Bool = false
    @EnvironmentObject var store: PlannerStore

    @StateObject private var ui = CardUIState()
    @FocusState private var renameFocused: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: complete) {
                Image(systemName: ui.checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundStyle(ui.checked ? Color.green : Color.secondary)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .help("Mark as done")

            VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                if ui.renaming {
                    TextField("Title", text: $ui.draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .focused($renameFocused)
                        .onSubmit(commitRename)
                        .onExitCommand { ui.renaming = false }
                        .onChange(of: renameFocused) { focused in
                            if !focused && ui.renaming { commitRename() }
                        }
                } else {
                    Text(task.title)
                        .font(.system(size: 13))
                        .strikethrough(ui.checked)
                        .foregroundStyle(ui.checked ? Color.secondary : Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .contentShape(Rectangle())
                        .onTapGesture { startRename() }
                        .help("Click to rename")
                }
                if let meta = metaText {
                    Label(meta, systemImage: metaIcon)
                        .font(.caption)
                        .foregroundStyle(store.isOverdue(task) ? Color.red : Color.secondary)
                }
                if !tags.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(tags, id: \.self) { tag in
                            Button {
                                store.searchText = ""
                                store.select(.tag(tag))
                            } label: {
                                Text("#\(tag)")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(Color.primary.opacity(0.07)))
                            }
                            .buttonStyle(.plain)
                            .help("Filter by #\(tag)")
                        }
                    }
                    .padding(.top, 1)
                }
            }
            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button {
                    store.setFlagged(task.id, !task.flagged)
                } label: {
                    Image(systemName: task.flagged ? "flag.fill" : "flag")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(task.flagged ? Color.orange
                                         : Color.secondary.opacity(ui.hovering ? 0.9 : 0))
                }
                .buttonStyle(.plain)
                .help(task.flagged ? "Remove flag" : "Flag this task")

                Circle()
                    .fill(task.listColor)
                    .frame(width: 7, height: 7)
                    .help(task.listName)
            }
            .padding(.top, 4)
        }
        .modifier(CardBackground(hovering: ui.hovering, compact: compact))
        .overlay(alignment: .leading) {
            if task.priority != .none {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(task.priority.color)
                    .frame(width: 3)
                    .padding(.vertical, 9)
                    .help("\(task.priority.title) priority")
            }
        }
        .onHover { ui.hovering = $0 }
        .onTapGesture(count: 2) { store.openTaskDialog(task.id) }
        .draggable(task.id) {
            Text(task.title)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .textBackgroundColor)))
        }
        .contextMenu {
            Button("Rename") { startRename() }
            Button("Details…") { store.openInspector(task.id) }
            Menu("Tags") {
                if store.tagPool.isEmpty {
                    Button("No tags yet — add one in Details") { store.openInspector(task.id) }
                } else {
                    ForEach(store.tagPool, id: \.self) { tag in
                        Button {
                            store.toggleTag(task.id, tag)
                        } label: {
                            if task.tags.contains(tag) {
                                Label("#\(tag)", systemImage: "checkmark")
                            } else {
                                Text("#\(tag)")
                            }
                        }
                    }
                    Divider()
                    Button("New Tag…") { store.openInspector(task.id) }
                }
            }
            Menu("Priority") {
                ForEach(TaskPriority.allCases) { level in
                    Button {
                        store.setPriority(task.id, level)
                    } label: {
                        if task.priority == level {
                            Label(level.title, systemImage: "checkmark")
                        } else {
                            Text(level.title)
                        }
                    }
                }
            }
            Button(task.flagged ? "Remove Flag" : "Flag") {
                store.setFlagged(task.id, !task.flagged)
            }
            Menu("Move to") {
                ForEach(Column.allCases) { target in
                    Button(target.title) { store.move(task.id, to: target) }
                        .disabled(target == column)
                }
            }
            if store.lists.count > 1 {
                Menu("Move to List") {
                    ForEach(store.lists) { list in
                        Button(list.title) { store.moveToList(task.id, listID: list.id) }
                            .disabled(list.title == task.listName)
                    }
                }
            }
            Divider()
            Button("Mark as Done") { complete() }
            Button("Delete", role: .destructive) { store.delete(task.id) }
        }
    }

    private var tags: [String] {
        store.tags(for: task)
    }

    private var metaText: String? {
        guard let due = task.due else { return nil }
        if store.isOverdue(task) {
            return "Overdue · " + due.formatted(.dateTime.month(.abbreviated).day())
        }
        switch column {
        case .today, .tomorrow:
            let day: String? = showsDate
                ? due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                : nil
            if task.hasTime {
                let time = due.formatted(date: .omitted, time: .shortened)
                return day.map { "\($0), \(time)" } ?? time
            }
            return day
        case .upcoming:
            let day = due.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
            return task.hasTime ? "\(day), \(due.formatted(date: .omitted, time: .shortened))" : day
        case .someday:
            return nil
        }
    }

    private var metaIcon: String {
        store.isOverdue(task) ? "exclamationmark.circle" : (task.hasTime ? "clock" : "calendar")
    }

    private func complete() {
        guard !ui.checked else { return }
        withAnimation(.easeOut(duration: 0.15)) { ui.checked = true }
        let id = task.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
            store.complete(id)
        }
    }

    private func startRename() {
        ui.draft = task.title
        ui.renaming = true
        DispatchQueue.main.async { renameFocused = true }
    }

    private func commitRename() {
        ui.renaming = false
        store.rename(task.id, to: ui.draft)
    }
}

struct EventCardView: View {
    let event: EventCard
    @EnvironmentObject var store: PlannerStore
    /// Upcoming shows the day an appointment is on; today/tomorrow do not need it.
    var showsDate: Bool = false
    var compact: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle()
                .fill(event.color)
                .frame(width: 9, height: 9)
                .padding(.top, 5)
                .padding(.horizontal, 4.5)
            VStack(alignment: .leading, spacing: 4) {
                Text(event.title)
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                Label(timeText, systemImage: "calendar")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .modifier(CardBackground(compact: compact))
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2)
                .fill(event.color.opacity(0.8))
                .frame(width: 3)
                .padding(.vertical, 10)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.beginEditing(event) }
        .contextMenu {
            if event.isEditable {
                Button("Edit event…") { store.beginEditing(event) }
            } else {
                Text("Read-only calendar")
            }
        }
        .help(event.isEditable ? "Double-click to edit this event" : "Read-only calendar event")
    }

    private var timeText: String {
        let day = event.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if event.isAllDay {
            return showsDate ? day + " · All day" : "All day"
        }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        let range = "\(start) – \(end)"
        return showsDate ? day + " · " + range : range
    }
}

// MARK: - Keyboard shortcuts

/// Escape closes the Details panel, the arrow keys page the calendar, and
/// D / W / M / A switch the calendar timeframe.
///
/// SwiftUI's `.onExitCommand` only fires when something inside the view holds
/// focus, which is not the case straight after clicking a card — so the keys are
/// read at the AppKit level, and typing always wins.
struct KeyboardMonitor: ViewModifier {
    @EnvironmentObject var store: PlannerStore
    @State private var monitor: Any?
    /// Two-finger horizontal swipe: accumulated travel, when it last moved, and
    /// when we last paged, so one long swipe cannot skip three weeks.
    @State private var swipeTravel: CGFloat = 0
    @State private var swipeMovedAt: TimeInterval = 0
    @State private var swipePagedAt: TimeInterval = 0

    func body(content: Content) -> some View {
        content
            .onAppear { install() }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    private func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .scrollWheel]) { event in
            if event.type == .scrollWheel {
                guard store.selection == .calendar, event.hasPreciseScrollingDeltas else {
                    return event
                }
                return handleSwipe(event)
            }

            let escape = event.keyCode == 53
            let leftArrow = event.keyCode == 123
            let rightArrow = event.keyCode == 124

            if let responder = NSApp.keyWindow?.firstResponder, responder is NSTextView {
                // Never steal a keystroke from a field being edited, except
                // Escape, which commits the edit and closes Details.
                if escape, store.inspectedTaskID != nil {
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    store.closeInspector()
                    return nil
                }
                return event
            }

            if escape, store.inspectedTaskID != nil {
                store.closeInspector()
                return nil
            }

            if store.selection == .calendar,
               event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                if leftArrow { store.shiftPeriod(-1); return nil }
                if rightArrow { store.shiftPeriod(1); return nil }

                // Single letters switch timeframe: D / W / M / A.
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "d": store.selectScale(.day); return nil
                case "w": store.selectScale(.week); return nil
                case "m": store.selectScale(.month); return nil
                case "a": store.selectScale(.agenda); return nil
                default: break
                }
            }

            return event
        }
    }

    /// Pages the calendar on a two-finger horizontal swipe, like the arrow keys.
    ///
    /// Vertical wheels are handed straight back: the grid must still scroll its
    /// hours, and only a trackpad produces `hasPreciseScrollingDeltas`. A swipe has
    /// to clear a distance threshold so a stray horizontal wobble while scrolling
    /// vertically never changes the week.
    private func handleSwipe(_ event: NSEvent) -> NSEvent? {
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY

        guard abs(dx) > abs(dy) else {
            swipeTravel = 0
            return event
        }

        if event.timestamp - swipeMovedAt > 0.3 { swipeTravel = 0 }
        swipeMovedAt = event.timestamp
        swipeTravel += dx

        if abs(swipeTravel) >= 45 {
            // Natural scrolling: fingers to the right is a positive delta, which
            // Apple Calendar maps to "previous".
            let forward: Int = swipeTravel > 0 ? -1 : 1
            if event.timestamp - swipePagedAt > 0.35 {
                store.shiftPeriod(forward)
                swipePagedAt = event.timestamp
            }
            swipeTravel = 0
        }
        // Swallow the horizontal gesture, otherwise the day columns rubber-band.
        return nil
    }
}

// MARK: - Toolbar chips

/// A toolbar toggle drawn as a capsule instead of a system checkbox: the empty
/// checkbox renders as a dark hole on a dark toolbar, and its label greys out in
/// a way that reads as disabled rather than "off".
struct FilterChip: View {
    let title: String
    let tint: Color
    @Binding var isOn: Bool
    var help: String = ""

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isOn ? tint : Color.secondary.opacity(0.7))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
            }
            .padding(.leading, 8)
            .padding(.trailing, 11)
            .padding(.vertical, 5)
            .background(
                Capsule(style: .continuous)
                    .fill(isOn ? tint.opacity(0.15) : Color.primary.opacity(0.05))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isOn ? tint.opacity(0.35) : Color.primary.opacity(0.09))
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
