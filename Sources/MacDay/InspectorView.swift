import SwiftUI
import EventKit

/// Local drafts for text fields, so a keystroke doesn't hit EventKit on every
/// character. Reloads only when a different card is opened.
final class InspectorUIState: ObservableObject {
    @Published var title = ""
    @Published var notes = ""
    @Published var newTag = ""
    @Published var loadedID = ""

    func load(_ task: TaskCard) {
        guard loadedID != task.id else { return }
        loadedID = task.id
        title = task.title
        notes = task.notesBody
        newTag = ""
    }
}

struct InspectorView: View {
    let task: TaskCard
    @EnvironmentObject var store: PlannerStore

    @StateObject private var ui = InspectorUIState()
    @FocusState private var titleFocused: Bool
    @FocusState private var notesFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    titleSection
                    schedulingSection
                    prioritySection
                    tagsSection
                    notesSection
                }
                .padding(16)
            }

            Divider()
            footer
        }
        .frame(width: 320)
        .background(Color.dynamic(light: 0xFFFFFF, dark: 0x252527))
        .onExitCommand { store.closeInspector() }
        .onAppear { ui.load(task) }
        .onChange(of: task.id) { _ in ui.load(task) }
    }

    // MARK: - Sections

    private var header: some View {
        HStack(spacing: 8) {
            Text("Details")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Button {
                store.closeInspector()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Close details (⎋)")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var titleSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Title", text: $ui.title)
                .textFieldStyle(.plain)
                .font(.system(size: 17, weight: .semibold))
                .focused($titleFocused)
                .onSubmit(commitTitle)
                .onChange(of: titleFocused) { focused in
                    if !focused { commitTitle() }
                }
            HStack(spacing: 6) {
                Circle()
                    .fill(task.listColor)
                    .frame(width: 7, height: 7)
                Text(task.listName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var schedulingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Schedule")

            Toggle(isOn: dueToggle) {
                Text(task.due == nil ? "No due date" : "Due")
                    .font(.callout)
            }
            .toggleStyle(.switch)
            .controlSize(.small)

            if task.due != nil {
                DatePicker("", selection: dueDate, displayedComponents: [.date])
                    .labelsHidden()
                    .datePickerStyle(.compact)

                Toggle(isOn: timeToggle) {
                    Text("Include time")
                        .font(.callout)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                if task.hasTime {
                    DatePicker("", selection: dueTime, displayedComponents: [.hourAndMinute])
                        .labelsHidden()
                        .datePickerStyle(.compact)
                }
            }

            Picker("Repeat", selection: Binding(
                get: { store.repeatRule(for: task.id) },
                set: { store.setRepeat($0, for: task.id) }
            )) {
                Text("Never").tag(ReminderRepeat?.none)
                ForEach(ReminderRepeat.allCases) { option in
                    Text(option.title).tag(ReminderRepeat?.some(option))
                }
            }
            .pickerStyle(.menu)
            .controlSize(.small)

            if let rule = store.repeatRule(for: task.id) {
                Text("When you complete this, MacDay creates the next one (\(rule.title.lowercased())). Reminders itself does not know about the repeat.")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if store.lists.count > 1 {
                Picker("List", selection: listBinding) {
                    ForEach(store.lists) { list in
                        Text(list.title).tag(list.id)
                    }
                }
                .pickerStyle(.menu)
                .controlSize(.small)
            }
        }
    }

    private var prioritySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Priority")
            Picker("", selection: priorityBinding) {
                ForEach(TaskPriority.allCases) { level in
                    Text(level.title).tag(level)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Toggle(isOn: flagBinding) {
                Label(task.flagged ? "Flagged" : "Flag", systemImage: task.flagged ? "flag.fill" : "flag")
                    .font(.callout)
                    .foregroundStyle(task.flagged ? Color.orange : Color.primary)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
        }
    }

    private var tagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Tags")

            if store.tagPool.isEmpty {
                Text("No tags yet. Add one below — it becomes available on every card.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 62), spacing: 6, alignment: .leading)],
                    alignment: .leading,
                    spacing: 6
                ) {
                    ForEach(store.tagPool, id: \.self) { tag in
                        let selected = task.tags.contains(tag)
                        Button {
                            store.toggleTag(task.id, tag)
                        } label: {
                            Text("#\(tag)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(selected ? Color.white : Color.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    Capsule().fill(selected
                                                   ? Color.accentColor.opacity(0.85)
                                                   : Color.primary.opacity(0.06))
                                )
                        }
                        .buttonStyle(.plain)
                        .help(selected ? "Remove #\(tag)" : "Add #\(tag)")
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("New tag", text: $ui.newTag)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .onSubmit(addNewTag)
                Button("Add", action: addNewTag)
                    .controlSize(.small)
                    .disabled(ui.newTag.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    private var notesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel("Notes")
            TextEditor(text: $ui.notes)
                .font(.callout)
                .frame(minHeight: 90)
                .focused($notesFocused)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1))
                )
                .onChange(of: notesFocused) { focused in
                    if !focused { commitNotes() }
                }
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                store.complete(task.id)
                store.closeInspector()
            } label: {
                Label("Complete", systemImage: "checkmark.circle")
            }
            .buttonStyle(.borderless)

            Spacer()

            Button(role: .destructive) {
                store.delete(task.id)
                store.closeInspector()
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(.borderless)
        }
        .font(.callout)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }

    // MARK: - Bindings

    private var dueToggle: Binding<Bool> {
        Binding(
            get: { task.due != nil },
            set: { on in store.setDue(task.id, on ? Date() : nil) }
        )
    }

    private var dueDate: Binding<Date> {
        Binding(
            get: { task.due ?? Date() },
            set: { day in store.setDue(task.id, composed(day: day, time: task.hasTime ? (task.due ?? day) : nil)) }
        )
    }

    private var timeToggle: Binding<Bool> {
        Binding(
            get: { task.hasTime },
            set: { on in
                let base = task.due ?? Date()
                store.setDue(task.id, composed(day: base, time: on ? nineAM(base) : nil))
            }
        )
    }

    private var dueTime: Binding<Date> {
        Binding(
            get: { task.due ?? Date() },
            set: { time in store.setDue(task.id, composed(day: task.due ?? time, time: time)) }
        )
    }

    private var priorityBinding: Binding<TaskPriority> {
        Binding(
            get: { task.priority },
            set: { store.setPriority(task.id, $0) }
        )
    }

    private var flagBinding: Binding<Bool> {
        Binding(
            get: { task.flagged },
            set: { store.setFlagged(task.id, $0) }
        )
    }

    private var listBinding: Binding<String> {
        Binding(
            get: { task.listID },
            set: { store.moveToList(task.id, listID: $0) }
        )
    }

    // MARK: - Actions

    private func commitTitle() {
        guard ui.title != task.title else { return }
        store.rename(task.id, to: ui.title)
    }

    private func commitNotes() {
        guard ui.notes != task.notesBody else { return }
        store.setNotes(task.id, ui.notes)
    }

    private func addNewTag() {
        let tag = ui.newTag.trimmingCharacters(in: .whitespaces)
        guard !tag.isEmpty else { return }
        store.toggleTag(task.id, tag)
        ui.newTag = ""
    }

    // MARK: - Date helpers

    private func composed(day: Date, time: Date?) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: day)
        if let time {
            let t = cal.dateComponents([.hour, .minute], from: time)
            comps.hour = t.hour
            comps.minute = t.minute
        }
        return cal.date(from: comps) ?? day
    }

    private func nineAM(_ day: Date) -> Date {
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day], from: day)
        comps.hour = 9
        comps.minute = 0
        return cal.date(from: comps) ?? day
    }
}
