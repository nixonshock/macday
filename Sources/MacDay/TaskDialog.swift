import SwiftUI

/// The double-click destination for a task: a centred dialog rather than the
/// 320 pt side panel. A task is a small object - title, when, where, which list,
/// a note - and it reads better laid out on its own than squeezed into a rail.
struct TaskDialog: View {
    let taskID: String
    @EnvironmentObject var store: PlannerStore

    @State private var title = ""
    @State private var notes = ""
    @State private var due = Date()
    @State private var hasDue = false
    @State private var hasTime = false
    @State private var showDate = false
    @State private var loading = true
    @FocusState private var titleFocused: Bool

    private var card: TaskCard? { store.allTaskCards.first { $0.id == taskID } }

    var body: some View {
        VStack(spacing: 0) {
            if let card {
                header(card)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        titleField
                        chips(card)
                        Divider()
                        priorityRow(card)
                        scheduleRow(card)
                        notesField
                    }
                    .padding(18)
                }
                Divider()
                footer
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 470, height: 540)
        .background(Color.dynamic(light: 0xFFFFFF, dark: 0x252527))
        .onAppear(perform: load)
        .onChange(of: taskID) { _ in load() }
        .onExitCommand { commitAndClose() }
    }

    // MARK: - Header

    private func header(_ card: TaskCard) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "list.bullet")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Text(card.listName.isEmpty ? "Reminders" : card.listName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            Spacer(minLength: 8)

            Button {
                store.complete(taskID)
                store.closeTaskDialog()
            } label: {
                Label("Mark as complete", systemImage: "checkmark.circle")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .controlSize(.small)

            Button {
                store.delete(taskID)
                store.closeTaskDialog()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
            }
            .buttonStyle(.borderless)
            .help("Delete task")

            Button(action: commitAndClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .help("Close")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - Title

    private var titleField: some View {
        TextField("Task title", text: $title, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.system(size: 20, weight: .semibold))
            .lineLimit(1...3)
            .focused($titleFocused)
            .onSubmit { commitTitle() }
    }

    // MARK: - Chips

    private func chips(_ card: TaskCard) -> some View {
        HStack(spacing: 8) {
            Button {
                showDate.toggle()
            } label: {
                chip(icon: hasDue ? "calendar" : "calendar.badge.plus",
                     text: hasDue ? dueLabel : "Add date",
                     tint: hasDue ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showDate, arrowEdge: .bottom) { datePopover }

            Menu {
                ForEach(store.lists) { list in
                    Button {
                        store.moveToList(taskID, listID: list.id)
                    } label: {
                        if card.listID == list.id {
                            Label(list.title, systemImage: "checkmark")
                        } else {
                            Text(list.title)
                        }
                    }
                }
            } label: {
                chip(icon: "list.bullet", text: card.listName.isEmpty ? "List" : card.listName,
                     tint: card.listColor)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Menu {
                if store.allTags.isEmpty {
                    Text("No tags yet")
                } else {
                    ForEach(store.allTags, id: \.self) { tag in
                        Button {
                            store.toggleTag(taskID, tag)
                        } label: {
                            if store.tags(for: card).contains(tag) {
                                Label("#\(tag)", systemImage: "checkmark")
                            } else {
                                Text("#\(tag)")
                            }
                        }
                    }
                }
            } label: {
                let tags = store.tags(for: card)
                chip(icon: "number",
                     text: tags.isEmpty ? "Tags" : tags.map { "#\($0)" }.joined(separator: " "),
                     tint: tags.isEmpty ? Color.secondary : Color.accentColor)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()

            Spacer(minLength: 0)
        }
    }

    private func chip(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .semibold))
            Text(text).font(.system(size: 11, weight: .medium)).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(tint.opacity(0.12))
        )
        .contentShape(Rectangle())
    }

    private var dueLabel: String {
        let day = due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let time = hasTime ? " · " + due.formatted(date: .omitted, time: .shortened) : ""
        return day + time
    }

    private var datePopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            DatePicker("Date", selection: Binding(get: { due }, set: { setDue($0) }),
                       displayedComponents: .date)
                .datePickerStyle(.graphical)
                .labelsHidden()
                .frame(width: 250)

            Toggle("Include a time", isOn: Binding(
                get: { hasTime },
                set: { on in
                    hasTime = on
                    if !on {
                        // Midnight is how Reminders spells "date without a time".
                        let start = Calendar.current.startOfDay(for: due)
                        due = start
                    }
                    setDue(due)
                }))
                .toggleStyle(.switch)
                .controlSize(.small)

            if hasTime {
                DatePicker("Time", selection: Binding(get: { due }, set: { setDue($0) }),
                           displayedComponents: .hourAndMinute)
                    .frame(width: 200)
            }

            HStack(spacing: 6) {
                quickDate("Today", days: 0)
                quickDate("Tomorrow", days: 1)
                quickDate("Next week", days: 7)
                Button("Clear") { clearDue() }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11))
            }
        }
        .padding(14)
    }

    private func quickDate(_ label: String, days: Int) -> some View {
        Button {
            let base = Calendar.current.date(byAdding: .day, value: days,
                                             to: Calendar.current.startOfDay(for: Date())) ?? Date()
            setDue(hasTime ? Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: base) ?? base : base)
        } label: {
            Text(label).font(.system(size: 11))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: - Rows

    private func priorityRow(_ card: TaskCard) -> some View {
        HStack(spacing: 8) {
            Text("Priority")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Picker("", selection: Binding(
                get: { card.priority },
                set: { store.setPriority(taskID, $0) })) {
                ForEach(TaskPriority.allCases) { value in
                    Text(value.title).tag(value)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)

            Spacer(minLength: 0)
        }
    }

    private func scheduleRow(_ card: TaskCard) -> some View {
        HStack(spacing: 8) {
            Text("Repeat")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            Menu {
                Button("Never") { store.setRepeat(nil, for: taskID) }
                Divider()
                ForEach(ReminderRepeat.allCases) { rule in
                    Button {
                        store.setRepeat(rule, for: taskID)
                    } label: {
                        if store.repeatRule(for: taskID) == rule {
                            Label(rule.title, systemImage: "checkmark")
                        } else {
                            Text(rule.title)
                        }
                    }
                }
            } label: {
                Text(store.repeatRule(for: taskID)?.title ?? "Never")
                    .font(.system(size: 11, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Divider().frame(height: 14)

            Toggle(isOn: Binding(get: { card.flagged }, set: { store.setFlagged(taskID, $0) })) {
                Label("Flagged", systemImage: "flag")
                    .font(.system(size: 11))
            }
            .toggleStyle(.checkbox)

            Spacer(minLength: 0)
        }
    }

    private var notesField: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NOTES")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.tertiary)
            TextEditor(text: $notes)
                .font(.system(size: 12))
                .scrollContentBackground(.hidden)
                .frame(height: 110)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.05))
                )
                .overlay(alignment: .topLeading) {
                    if notes.isEmpty {
                        Text("Insert your notes here")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 13)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private var footer: some View {
        HStack {
            Text(hasDue && hasTime ? "Time boxed · \(store.duration(for: taskID)) min" : "")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer()
            Button("Done", action: commitAndClose)
                .keyboardShortcut(.defaultAction)
                .controlSize(.regular)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    // MARK: - Loading and committing

    private func load() {
        guard let card else { return }
        loading = true
        title = card.title
        notes = card.notesBody
        hasDue = card.due != nil
        hasTime = card.hasTime
        due = card.due ?? Calendar.current.startOfDay(for: Date())
        loading = false
    }

    private func setDue(_ value: Date) {
        due = value
        hasDue = true
        store.setDue(taskID, value)
    }

    private func clearDue() {
        hasDue = false
        hasTime = false
        store.setDue(taskID, nil)
    }

    private func commitTitle() {
        guard !loading else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != card?.title else { return }
        store.rename(taskID, to: trimmed)
    }

    private func commitNotes() {
        guard !loading, notes != card?.notesBody else { return }
        store.setNotes(taskID, notes)
    }

    private func commitAndClose() {
        commitTitle()
        commitNotes()
        store.closeTaskDialog()
    }
}
