import SwiftUI

// MARK: - Sidebar selection

enum SidebarItem: Hashable, Identifiable {
    case myDay
    case next5Days
    case allTasks
    case calendar
    case list(String)
    case tag(String)

    var id: String {
        switch self {
        case .myDay: return "myday"
        case .next5Days: return "next5"
        case .allTasks: return "all"
        case .calendar: return "calendar"
        case .list(let value): return "list:" + value
        case .tag(let value): return "tag:" + value
        }
    }

    /// Inverse of `id`, so the choice can be restored between launches.
    init(id: String) {
        if id.hasPrefix("list:") {
            self = .list(String(id.dropFirst("list:".count)))
        } else if id.hasPrefix("tag:") {
            self = .tag(String(id.dropFirst("tag:".count)))
        } else {
            switch id {
            case "myday": self = .myDay
            case "next5": self = .next5Days
            case "calendar": self = .calendar
            default: self = .allTasks   // "all", and the old "board" value
            }
        }
    }

    var title: String {
        switch self {
        case .myDay: return "My day"
        case .next5Days: return "Next 5 Days"
        case .allTasks: return "All my tasks"
        case .calendar: return "Calendar"
        case .list: return "List"
        case .tag(let value): return "#" + value
        }
    }

    var icon: String {
        switch self {
        case .myDay: return "sun.max"
        case .next5Days: return "calendar.badge.clock"
        case .allTasks: return "tray.full"
        case .calendar: return "calendar"
        case .list: return "list.bullet"
        case .tag: return "number"
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var store: PlannerStore
    /// Live drag state for preset reordering — which row is under the pointer and
    /// whether the preset would land above or below it.
    @State private var presetDrop: PresetDropTarget?
    @State private var draggingPresetID: UUID?
    /// One alert for both naming jobs: creating a view and renaming one.
    private enum ViewPrompt: Identifiable {
        case create
        case rename(ViewPreset)
        case newList
        case renameList(ReminderList)
        var id: String {
            switch self {
            case .create: return "create"
            case .rename(let preset): return preset.id.uuidString
            case .newList: return "newList"
            case .renameList(let list): return "list-" + list.id
            }
        }
    }
    @AppStorage("viewsExpanded") private var viewsExpanded = true
    @State private var prompt: ViewPrompt?
    @State private var listDrop: ListDropTarget?
    @State private var draggingList: String?
    @State private var promptName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    groupHeader("Smart lists", expanded: true, toggle: nil)
                    row(.myDay)
                    row(.next5Days)
                    row(.allTasks)
                    row(.calendar)

                    // Views sit with the smart lists: they are the same kind of
                    // thing. The header is always there, because its + is the only
                    // way to create one.
                    groupHeader("Views", expanded: viewsExpanded,
                                toggle: { viewsExpanded.toggle() },
                                add: {
                                    promptName = ""
                                    prompt = .create
                                })
                    if viewsExpanded, store.presets.isEmpty {
                        Text("Save this screen as a view")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 2)
                    } else if viewsExpanded {
                        ForEach(store.presets) { preset in
                            presetRow(preset)
                        }
                    }

                    // Always present, like Views: the header's + is the only way
                    // to create a list, so it cannot live behind "is not empty".
                    groupHeader("My Lists", expanded: store.listsExpanded,
                                toggle: { store.toggleListsSection() },
                                add: {
                                    promptName = ""
                                    prompt = .newList
                                })
                    if store.listsExpanded {
                        if store.lists.isEmpty {
                            Text("No lists yet")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 2)
                        } else {
                            ForEach(store.lists) { list in
                                ListRow(list: list,
                                        drop: $listDrop,
                                        dragging: $draggingList,
                                        onRename: {
                                            promptName = list.title
                                            prompt = .renameList(list)
                                        })
                            }
                        }
                    }

                    // Always present, even with no tags — otherwise the section
                    // silently disappears and there is no way to discover it.
                    groupHeader("Tags", expanded: store.tagsExpanded,
                                toggle: { store.toggleTagsSection() })
                    if store.tagsExpanded {
                        if store.allTags.isEmpty {
                            Text("No tags yet — add one from a task's Details panel")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .padding(.horizontal, 22)
                                .padding(.vertical, 3)
                        } else {
                            ForEach(store.allTags, id: \.self) { tag in
                                row(.tag(tag), title: "#" + tag)
                            }
                        }
                    }

                    if !store.calendars.isEmpty {
                        groupHeader("Calendars", expanded: store.calendarsExpanded,
                                    toggle: { store.toggleCalendarsSection() })
                        if store.calendarsExpanded {
                            HStack(spacing: 10) {
                                Button("All") { store.showAllCalendars() }
                                    .help("Show every calendar")
                                Button("None") { store.hideAllCalendars() }
                                    .help("Hide every calendar")
                            }
                            .buttonStyle(.link)
                            .font(.system(size: 10))
                            .padding(.horizontal, 22)
                            .padding(.bottom, 2)

                            ForEach(store.calendarGroups) { group in
                                if store.calendarGroups.count > 1 {
                                    Text(group.name.uppercased())
                                        .font(.system(size: 9, weight: .semibold))
                                        .tracking(0.4)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 22)
                                        .padding(.top, 4)
                                }
                                ForEach(group.calendars) { calendar in
                                    calendarRow(calendar)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            // The window's toolbar overlays this pane, so without a top inset the
            // scrolled rows slide under the red/yellow/green buttons. Padding plus
            // clipping keeps them out of that strip instead of merely faint.
            .padding(.top, 30)
            .clipped()
            Spacer(minLength: 0)
        }
        .alert(promptTitle, isPresented: Binding(
            get: { prompt != nil },
            set: { if !$0 { prompt = nil } }
        )) {
            TextField("Name", text: $promptName)
            Button("Cancel", role: .cancel) { prompt = nil }
            Button("Save") { commitPrompt() }
        } message: {
            Text("A view remembers this list, the calendar scale, the filters and which calendars are ticked.")
        }
        .frame(width: 208)
        // Painted with the top safe area ignored so the sidebar colour runs all the
        // way to the window edge — without it there is a lighter strip above the
        // first row where the titlebar shows through.
        .background(
            Color.dynamic(light: 0xF3EFEA, dark: 0x18181A)
                .ignoresSafeArea(.container, edges: .top)
        )
    }

    private func presetRow(_ preset: ViewPreset) -> some View {
        ViewRow(preset: preset,
                drop: $presetDrop,
                dragging: $draggingPresetID,
                onRename: { target in
                    promptName = target.name
                    prompt = .rename(target)
                })
    }

    private var promptTitle: String {
        switch prompt {
        case .rename(let preset)?: return "Rename “\(preset.name)”"
        case .renameList(let list)?: return "Rename “\(list.title)”"
        case .newList?: return "New List"
        default: return "New View"
        }
    }

    private func commitPrompt() {
        switch prompt {
        case .create:
            store.createPreset(named: promptName)
        case .rename(let preset):
            store.renamePreset(preset.id, to: promptName)
        case .newList:
            store.createList(named: promptName)
        case .renameList(let list):
            store.renameList(list.id, to: promptName)
        case .none:
            break
        }
        prompt = nil
    }

    private func calendarRow(_ calendar: CalendarOption) -> some View {
        let visible = store.isCalendarVisible(calendar.id)
        return Button {
            store.toggleCalendar(calendar.id)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: visible ? "checkmark.square.fill" : "square")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(visible ? calendar.color : Color.secondary)
                Text(calendar.title)
                    .font(.system(size: 12))
                    .foregroundStyle(visible ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 2)
                if calendar.isSubscribed {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                }
                if calendar.isReadOnly {
                    Image(systemName: "lock")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(visible ? "Hide \(calendar.title)" : "Show \(calendar.title)")
    }

    private func groupHeader(_ text: String, expanded: Bool, toggle: (() -> Void)?,
                             add: (() -> Void)? = nil) -> some View {
        // Chevron + title is one button, the + is a second one: a button nested
        // inside a button loses its own click on macOS.
        HStack(spacing: 4) {
            Button(action: { toggle?() }) {
                HStack(spacing: 4) {
                    if toggle != nil {
                        Image(systemName: expanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                            .frame(width: 9)
                    } else {
                        Color.clear.frame(width: 9, height: 8)
                    }
                    Text(text.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.7)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(toggle == nil)
            .help(toggle == nil ? "" : (expanded ? "Collapse \(text)" : "Expand \(text)"))

            if let add {
                // At the end of the section header, like Finder's sidebar: the
                // place that lists a thing is the place that adds one.
                Button(action: add) {
                    Image(systemName: "plus")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 16, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("New view")
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 2)
    }

    private func row(_ item: SidebarItem, title: String? = nil, tint: Color? = nil) -> some View {
        let selected = store.selection == item
        let label = title ?? store.title(for: item)
        let count = store.count(for: item)

        return Button {
            store.selection = item
        } label: {
            HStack(spacing: 8) {
                if let tint {
                    Circle()
                        .fill(tint)
                        .frame(width: 8, height: 8)
                        .frame(width: 14)
                } else {
                    Image(systemName: item.icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                        .frame(width: 14)
                }

                Text(label)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 4)

                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(selected ? Color.accentColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(item == .calendar ? "Month view of events and tasks" : label)
    }
}

/// One row in the Views section: click to apply, drag to reorder, and an ellipsis
/// on hover for rename / save / delete.
private struct ViewRow: View {
    let preset: ViewPreset
    @Binding var drop: PresetDropTarget?
    @Binding var dragging: UUID?
    let onRename: (ViewPreset) -> Void

    @EnvironmentObject var store: PlannerStore
    @State private var hovering = false

    private var isActive: Bool { store.activePresetID == preset.id }

    var body: some View {
        HStack(spacing: 7) {
            Button {
                store.applyPreset(preset)
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "square.stack")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)
                    Text(preset.name)
                        .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if isActive {
                        Image(systemName: "checkmark")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // Appears on hover only: the row is a click target first.
            Menu {
                Button("Rename…") { onRename(preset) }
                Button("Save View") { store.updatePreset(preset.id) }
                    .help("Overwrite with what is on screen now")
                Divider()
                Button("Delete View", role: .destructive) { store.requestDeletePreset(preset) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering ? 1 : 0)
            .help("Rename, save or delete this view")
        }
        .padding(.vertical, 3)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isActive ? Color.primary.opacity(0.07)
                      : (hovering ? Color.primary.opacity(0.04) : Color.clear))
        )
        .onHover { hovering = $0 }
        .opacity(dragging == preset.id ? 0.35 : 1)
        .overlay(alignment: .top) {
            if drop?.id == preset.id, drop?.above == true {
                Rectangle().fill(Color.accentColor).frame(height: 2).offset(y: -1)
            }
        }
        .overlay(alignment: .bottom) {
            if drop?.id == preset.id, drop?.above == false {
                Rectangle().fill(Color.accentColor).frame(height: 2).offset(y: 1)
            }
        }
        .padding(.horizontal, 2)
        .help(store.summary(for: preset) + " — drag to reorder")
        .onDrag {
            dragging = preset.id
            return NSItemProvider(object: preset.id.uuidString as NSString)
        }
        .onDrop(of: ["public.utf8-plain-text"], delegate: PresetRowDropDelegate(
            targetID: preset.id,
            drop: $drop,
            dragging: $dragging,
            store: store
        ))
    }
}

/// One row in My Lists: click to select, ellipsis on hover to rename or delete.
/// The delete asks first, in a window-level alert, because it takes the list's
/// reminders with it.
private struct ListRow: View {
    let list: ReminderList
    @Binding var drop: ListDropTarget?
    @Binding var dragging: String?
    let onRename: () -> Void

    @EnvironmentObject var store: PlannerStore
    @State private var hovering = false

    private var selected: Bool { store.selection == .list(list.id) }
    private var count: Int { store.count(for: .list(list.id)) }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                store.selection = .list(list.id)
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(list.color)
                        .frame(width: 8, height: 8)
                        .frame(width: 14)

                    Text(list.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 4)

                    if count > 0 {
                        Text("\(count)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary)
                    }
                }
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(selected ? Color.accentColor : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button("Rename…", action: onRename)
                Divider()
                Button("Delete List…", role: .destructive) { store.requestDeleteList(list) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering ? 1 : 0)
            .help("Rename or delete this list")
        }
        .padding(.vertical, 1)
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.04) : Color.clear)
        )
        .onHover { hovering = $0 }
        .opacity(dragging == list.id ? 0.35 : 1)
        .overlay(alignment: .top) {
            if drop?.id == list.id, drop?.above == true {
                Rectangle().fill(Color.accentColor).frame(height: 2).offset(y: -1)
            }
        }
        .overlay(alignment: .bottom) {
            if drop?.id == list.id, drop?.above == false {
                Rectangle().fill(Color.accentColor).frame(height: 2).offset(y: 1)
            }
        }
        .padding(.horizontal, 2)
        .help("Drag to reorder this list")
        .onDrag {
            dragging = list.id
            return NSItemProvider(object: list.id as NSString)
        }
        .onDrop(of: ["public.utf8-plain-text"], delegate: ListRowDropDelegate(
            targetID: list.id,
            drop: $drop,
            dragging: $dragging,
            store: store
        ))
    }
}
