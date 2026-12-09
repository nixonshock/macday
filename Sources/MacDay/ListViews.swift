import SwiftUI

// MARK: - Shared piece: an inline "add task" field
// Plain ObservableObject instead of @State — see the note in BoardViews.swift.

final class AddFieldState: ObservableObject {
    @Published var text = ""
}

struct InlineAddTask: View {
    var placeholder: String = "Add task"
    /// Hands back what the line actually said, so "call mom tomorrow 9am #family"
    /// arrives with a due date, a clock and a tag instead of just a longer title.
    let commit: (ParsedCapture, ReminderRepeat?) -> Void

    @StateObject private var ui = AddFieldState()
    @FocusState private var focused: Bool
    /// Remembered between entries on purpose: adding three weekly chores in a row
    /// should not mean picking "Every week" three times.
    @State private var repeatChoice: ReminderRepeat?

    /// What the line means, restated above the field. Silent while the line is a
    /// plain title, because a preview that always says something is noise.
    private var parsed: ParsedCapture { CaptureParser.parse(ui.text) }

    private var previewText: String {
        var parts: [String] = []
        if let due = parsed.due {
            parts.append(due.formatted(date: .abbreviated,
                                       time: parsed.hasTime ? .shortened : .omitted))
        }
        if !parsed.tags.isEmpty {
            parts.append(parsed.tags.map { "#" + $0 }.joined(separator: " "))
        }
        if parsed.priority != .none { parts.append(parsed.priority.title) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
        HStack(spacing: 8) {
            Image(systemName: "plus.circle")
                .font(.system(size: 16))
                .foregroundStyle(.tertiary)
            TextField(placeholder, text: $ui.text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focused)
                .onSubmit {
                    let parsed = CaptureParser.parse(ui.text)
                    guard !parsed.title.isEmpty else { return }
                    commit(parsed, repeatChoice)
                    ui.text = ""
                    focused = true
                }
                .onExitCommand {
                    ui.text = ""
                    focused = false
                }

            Menu {
                Button("Never") { repeatChoice = nil }
                Divider()
                ForEach(ReminderRepeat.allCases) { option in
                    Button {
                        repeatChoice = option
                    } label: {
                        if repeatChoice == option {
                            Label(option.title, systemImage: "checkmark")
                        } else {
                            Text(option.title)
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "repeat")
                        .font(.system(size: 10, weight: .semibold))
                    if let repeatChoice {
                        Text(repeatChoice.shortTitle)
                            .font(.system(size: 10, weight: .semibold))
                    }
                }
                .foregroundStyle(repeatChoice == nil ? Color.secondary : Color.accentColor)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(repeatChoice == nil
                  ? "Make this reminder repeat"
                  : "Repeats: the next one is created when you complete this one")
        }

        if parsed.carriesMetadata {
            HStack(spacing: 5) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 9, weight: .semibold))
                Text(previewText)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .padding(.leading, 26)
            .accessibilityLabel("Will be saved with: " + previewText)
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
    let add: ((ParsedCapture, ReminderRepeat?) -> Void)?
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
    var compact: Bool = false

    @EnvironmentObject var store: PlannerStore

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: compact ? 14 : 20) {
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
            .padding(compact ? 12 : 18)
        }
    }

    private func sectionView(_ section: TaskSection) -> some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 9) {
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
                TaskCardView(task: card, column: store.column(for: card),
                             showsDate: showsDate, compact: compact)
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

// MARK: - List layout for a task collection

/// The row layout for All my tasks / a list / a tag. Same tasks as the board,
/// grouped by due date instead of by column, because a long list reads faster as
/// rows than as four narrow columns.
struct TaskListView: View {
    @EnvironmentObject var store: PlannerStore

    private struct Bucket {
        let id: String
        let title: String
        let test: (Date?) -> Bool
    }

    var body: some View {
        let cards = store.sortedForList(store.filtered(store.scoped(store.allTaskCards)))
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())

        let buckets: [Bucket] = [
            Bucket(id: "overdue", title: "Overdue") { due in
                guard let due else { return false }
                return calendar.startOfDay(for: due) < today
            },
            Bucket(id: "today", title: "Today") { due in
                guard let due else { return false }
                return calendar.isDate(due, inSameDayAs: today)
            },
            Bucket(id: "tomorrow", title: "Tomorrow") { due in
                guard let due else { return false }
                return calendar.isDate(due, inSameDayAs: calendar.date(byAdding: .day, value: 1, to: today) ?? today)
            },
            Bucket(id: "week", title: "Next 7 days") { due in
                guard let due else { return false }
                let day = calendar.startOfDay(for: due)
                return day > (calendar.date(byAdding: .day, value: 1, to: today) ?? today)
                    && day <= (calendar.date(byAdding: .day, value: 8, to: today) ?? today)
            },
            Bucket(id: "later", title: "Later") { due in
                guard let due else { return false }
                return calendar.startOfDay(for: due) > (calendar.date(byAdding: .day, value: 8, to: today) ?? today)
            },
            Bucket(id: "none", title: "No date") { due in due == nil }
        ]

        // Where a task typed under a given heading should land: it joins that
        // heading, so nothing typed into "Tomorrow" silently becomes Someday.
        func due(for bucket: String) -> Date? {
            switch bucket {
            case "overdue", "today": return today
            case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
            case "week": return calendar.date(byAdding: .day, value: 3, to: today)
            case "later": return calendar.date(byAdding: .day, value: 14, to: today)
            default: return nil
            }
        }

        var used = Set<String>()
        var sections: [TaskSection] = []
        for bucket in buckets {
            let items = cards.filter { bucket.test($0.due) }
            // "No date" is always drawn, even when empty, so this page always has
            // a place to type.
            guard !items.isEmpty || bucket.id == "none" else { continue }
            used.formUnion(items.map { $0.id })
            sections.append(TaskSection(
                id: bucket.id, title: bucket.title, subtitle: nil,
                tint: .secondary, cards: items,
                add: { capture, repeatRule in
                    store.addTask(capture, fallbackDue: due(for: bucket.id),
                                  listID: nil, repeatRule: repeatRule)
                }))
        }
        // Anything the buckets above did not claim still has to be reachable.
        let rest = cards.filter { !used.contains($0.id) }
        if !rest.isEmpty {
            sections.append(TaskSection(id: "other", title: "Other", subtitle: nil,
                                        tint: .secondary, cards: rest, add: nil))
        }

        return TaskSectionsView(sections: sections, showsDate: true, compact: true)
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
            add: { capture, repeatRule in
                store.addTask(capture, fallbackDue: day, listID: nil, repeatRule: repeatRule)
            }
        )

        return VStack(spacing: 0) {
            if !events.isEmpty {
                VStack(spacing: 5) {
                    ForEach(events) { event in
                        EventCardView(event: event, compact: true)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 10)
            }
            TaskSectionsView(sections: [section], showsDate: false, compact: true)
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

            InlineAddTask(placeholder: "Add task") { capture, repeatRule in
                store.addTask(capture, fallbackDue: day, listID: nil, repeatRule: repeatRule)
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
            add: { capture, repeatRule in
                store.addTask(capture, fallbackDue: nil, listID: listID, repeatRule: repeatRule)
            }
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
