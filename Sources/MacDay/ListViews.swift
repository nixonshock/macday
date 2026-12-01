import SwiftUI

// MARK: - Shared piece: an inline "add task" field
// Plain ObservableObject instead of @State — see the note in BoardViews.swift.

final class AddFieldState: ObservableObject {
    @Published var text = ""
}

struct InlineAddTask: View {
    var placeholder: String = "Add task"
    let commit: (String) -> Void

    @StateObject private var ui = AddFieldState()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "plus.circle")
                .font(.system(size: 16))
                .foregroundStyle(.tertiary)
            TextField(placeholder, text: $ui.text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit {
                    let value = ui.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !value.isEmpty else { return }
                    commit(value)
                    ui.text = ""
                    focused = true
                }
                .onExitCommand {
                    ui.text = ""
                    focused = false
                }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

// MARK: - Sections

struct TaskSection: Identifiable {
    let id: String
    let title: String?
    let subtitle: String?
    let tint: Color
    let cards: [TaskCard]
    let add: ((String) -> Void)?
}

struct CollectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var tint: Color = .accentColor
    var count: Int? = nil

    var body: some View {
        HStack(spacing: 9) {
            Circle()
                .fill(tint)
                .frame(width: 9, height: 9)
            Text(title)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 6)
            if let count, count > 0 {
                Text("\(count)")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }
}

/// Renders a list of sections (day, list, or tag groupings) of task cards.
struct TaskSectionsView: View {
    let sections: [TaskSection]
    var showsDate: Bool = true

    @EnvironmentObject var store: PlannerStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(sections) { section in
                    sectionView(section)
                }
                if sections.allSatisfy({ $0.cards.isEmpty }) {
                    Text("Nothing here yet.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                }
            }
            .padding(18)
        }
    }

    private func sectionView(_ section: TaskSection) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            if section.title != nil || section.subtitle != nil {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if let title = section.title {
                        Text(title)
                            .font(.system(size: 17, weight: .semibold))
                    }
                    if let subtitle = section.subtitle {
                        Text(subtitle)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if !section.cards.isEmpty {
                        Text("\(section.cards.count)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(section.cards) { card in
                TaskCardView(task: card, column: store.column(for: card), showsDate: showsDate)
            }

            if section.cards.isEmpty && section.add == nil {
                Text("Nothing here.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }

            if let add = section.add {
                InlineAddTask(placeholder: "Add task", commit: add)
            }
        }
    }
}

// MARK: - My day

struct MyDayView: View {
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        let day = store.bounds.startToday
        let events = store.eventsOn(day)
        let cards = store.filtered(store.sortedForList(store.tasksOn(day, includingOverdue: true)))
        let section = TaskSection(
            id: "myday",
            title: nil,
            subtitle: nil,
            tint: .accentColor,
            cards: cards,
            add: { title in store.addTask(title: title, due: day, listID: nil) }
        )

        return VStack(spacing: 0) {
            if !events.isEmpty {
                VStack(spacing: 8) {
                    ForEach(events) { event in
                        EventCardView(event: event)
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
            }
            TaskSectionsView(sections: [section], showsDate: false)
        }
    }
}

// MARK: - Next 5 Days

struct Next5DaysView: View {
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        let days = store.next5Dates
        return VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: true) {
                HStack(alignment: .top, spacing: 14) {
                    ForEach(days, id: \.self) { day in
                        DayColumnView(day: day)
                            .frame(width: 236)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .padding(16)
            }
        }
    }
}

/// One day rendered as a board column: header, events, tasks, inline add.
struct DayColumnView: View {
    let day: Date
    @EnvironmentObject var store: PlannerStore

    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    var body: some View {
        let events = store.eventsOn(day)
        let cards = store.filtered(store.sortedForList(store.tasksOn(day, includingOverdue: isToday)))

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated)))
                    .font(.system(size: 14, weight: .semibold))
                Text(day.formatted(.dateTime.month(.abbreviated).day()))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if !cards.isEmpty {
                    Text("\(cards.count)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(events) { event in
                        EventCardView(event: event)
                    }
                    ForEach(cards) { task in
                        TaskCardView(task: task, column: store.column(for: task), showsDate: false)
                    }
                    if events.isEmpty && cards.isEmpty {
                        Text("Nothing this day.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                }
                .padding(.horizontal, 10)
            }

            InlineAddTask(placeholder: "Add task") { title in
                store.addTask(title: title, due: day, listID: nil)
            }
            .padding(10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isToday ? Column.today.background
                              : Color.dynamic(light: 0xF7F4F0, dark: 0x242427))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isToday ? Column.today.accent.opacity(0.35) : Color.primary.opacity(0.06))
        )
    }
}

// MARK: - All tasks (flat; kept for the future Board/List switcher)

/// One Reminders list drawn as a column — the same construction as a Next 5 Days
/// day: header, cards, and the "Add task" field pinned at the bottom.
struct ListColumnView: View {
    let section: TaskSection
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle()
                    .fill(section.tint)
                    .frame(width: 9, height: 9)
                Text(section.title ?? "List")
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if !section.cards.isEmpty {
                    Text("\(section.cards.count)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 12)
            .padding(.bottom, 8)

            VStack(spacing: 8) {
                ForEach(section.cards) { card in
                    TaskCardView(task: card, column: store.column(for: card), showsDate: true)
                }
                if section.cards.isEmpty {
                    Text("Nothing here yet.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)

            if let add = section.add {
                InlineAddTask(placeholder: "Add task", commit: add)
                    .padding(10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.dynamic(light: 0xF7F4F0, dark: 0x242427))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }
}

struct AllTasksView: View {
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        // Every list gets a section and its own add field — an empty list you
        // cannot add to is a dead end, so they are kept rather than hidden.
        let sections: [TaskSection] = store.lists.map { list in
            let cards = store.filtered(
                store.sortedForList(store.allTaskCards.filter { $0.listID == list.id })
            )
            return TaskSection(
                id: list.id,
                title: list.title,
                subtitle: nil,
                tint: list.color,
                cards: cards,
                add: { title in store.addTask(title: title, due: nil, listID: list.id) }
            )
        }

        return ScrollView {
            LazyVStack(spacing: 14) {
                ForEach(sections) { section in
                    ListColumnView(section: section)
                }
                if sections.isEmpty {
                    Text("No Reminders lists found.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 30)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - One Reminders list

struct ListDetailView: View {
    let listID: String
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        let list = store.lists.first { $0.id == listID }
        let cards = store.filtered(
            store.sortedForList(store.allTaskCards.filter { $0.listID == listID })
        )
        let section = TaskSection(
            id: listID,
            title: nil,
            subtitle: nil,
            tint: list?.color ?? .accentColor,
            cards: cards,
            add: { title in store.addTask(title: title, due: nil, listID: listID) }
        )

        return VStack(spacing: 0) {
            CollectionHeader(
                title: list?.title ?? "List",
                subtitle: nil,
                tint: list?.color ?? .accentColor,
                count: cards.count
            )
            Divider()
            TaskSectionsView(sections: [section], showsDate: true)
        }
    }
}

// MARK: - One tag

struct TagDetailView: View {
    let tag: String
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        let cards = store.filtered(
            store.sortedForList(store.allTaskCards.filter { store.tags(for: $0).contains(tag) })
        )
        let sections: [TaskSection] = store.lists.compactMap { list -> TaskSection? in
            let mine = cards.filter { $0.listID == list.id }
            guard !mine.isEmpty else { return nil }
            return TaskSection(
                id: list.id,
                title: list.title,
                subtitle: nil,
                tint: list.color,
                cards: mine,
                add: nil
            )
        }

        return VStack(spacing: 0) {
            CollectionHeader(
                title: "#" + tag,
                subtitle: nil,
                tint: .accentColor,
                count: cards.count
            )
            Divider()
            TaskSectionsView(sections: sections, showsDate: true)
        }
    }
}
