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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    groupHeader("Smart lists", expanded: true, toggle: nil)
                    row(.myDay)
                    row(.next5Days)
                    row(.allTasks)
                    row(.calendar)

                    // Presets sit with the smart lists: they are views of the same
                    // kind, and one click is the whole point of having them.
                    if !store.presets.isEmpty {
                        groupHeader("Presets", expanded: true, toggle: nil)
                        ForEach(store.presets) { preset in
                            presetRow(preset)
                        }
                    }

                    if !store.lists.isEmpty {
                        groupHeader("My Lists", expanded: store.listsExpanded,
                                    toggle: { store.toggleListsSection() })
                        if store.listsExpanded {
                            ForEach(store.lists) { list in
                                row(.list(list.id), title: list.title, tint: list.color)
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
        let isActive = store.activePresetID == preset.id
        return Button {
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
            .padding(.vertical, 3)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isActive ? Color.primary.opacity(0.07) : Color.clear)
            )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 2)
        .opacity(draggingPresetID == preset.id ? 0.35 : 1)
        .overlay(alignment: .top) {
            if presetDrop?.id == preset.id, presetDrop?.above == true {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 2)
                    .offset(y: -1)
            }
        }
        .overlay(alignment: .bottom) {
            if presetDrop?.id == preset.id, presetDrop?.above == false {
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 2)
                    .offset(y: 1)
            }
        }
        .help(store.summary(for: preset) + " — drag to reorder")
        .onDrag {
            draggingPresetID = preset.id
            return NSItemProvider(object: preset.id.uuidString as NSString)
        }
        .onDrop(of: ["public.utf8-plain-text"], delegate: PresetRowDropDelegate(
            targetID: preset.id,
            drop: $presetDrop,
            dragging: $draggingPresetID,
            store: store
        ))
        .contextMenu {
            Button("Move Up") { store.movePreset(preset.id, by: -1) }
            Button("Move Down") { store.movePreset(preset.id, by: 1) }
            Divider()
            Button("Save current view into “\(preset.name)”") { store.updatePreset(preset.id) }
            Divider()
            Button("Delete Preset", role: .destructive) { store.requestDeletePreset(preset) }
        }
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

    private func groupHeader(_ text: String, expanded: Bool, toggle: (() -> Void)?) -> some View {
        let label = HStack(spacing: 4) {
            if toggle != nil {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 8, weight: .bold))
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
        .padding(.horizontal, 8)
        .padding(.top, 10)
        .padding(.bottom, 2)
        .contentShape(Rectangle())

        return Group {
            if let toggle {
                Button(action: toggle) { label }
                    .buttonStyle(.plain)
                    .help(expanded ? "Collapse \(text)" : "Expand \(text)")
            } else {
                label
            }
        }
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
