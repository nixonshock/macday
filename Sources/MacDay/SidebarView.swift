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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    groupHeader("Smart lists", expanded: true, toggle: nil)
                    row(.myDay)
                    row(.next5Days)
                    row(.allTasks)
                    row(.calendar)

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
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            Spacer(minLength: 0)
        }
        .frame(width: 208)
        .background(Color.dynamic(light: 0xF3EFEA, dark: 0x18181A))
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
        .padding(.horizontal, 9)
        .padding(.top, 14)
        .padding(.bottom, 3)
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
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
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
