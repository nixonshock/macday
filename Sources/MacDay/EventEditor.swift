import SwiftUI
import EventKit

// MARK: - Editing calendar events

/// A live edit session for one appointment.
///
/// It holds primitives only: the sheet edits those, and nothing reaches
/// EventKit until Save, so Cancel is always free and a failed save leaves the
/// real event untouched.
final class EventDraft: ObservableObject, Identifiable {
    let id = UUID()
    let eventID: String
    let isEditable: Bool
    let isRecurring: Bool
    /// Nothing is written to EventKit until a new event is saved, so a cancelled
    /// "new event" leaves no trace — same contract as editing.
    let isNew: Bool

    @Published var title: String
    @Published var start: Date
    @Published var end: Date
    @Published var isAllDay: Bool
    @Published var location: String
    @Published var notes: String
    @Published var calendarID: String

    init(event: EKEvent) {
        isNew = false
        eventID = event.eventIdentifier ?? ""
        isEditable = event.calendar?.allowsContentModifications ?? false
        isRecurring = (event.hasRecurrenceRules)
        title = event.title ?? ""
        start = event.startDate
        end = event.endDate
        isAllDay = event.isAllDay
        location = event.location ?? ""
        notes = event.notes ?? ""
        calendarID = event.calendar?.calendarIdentifier ?? ""
    }

    init(newStart: Date, newEnd: Date, calendarID: String, isAllDay: Bool = false) {
        isNew = true
        eventID = ""
        isEditable = true
        isRecurring = false
        title = ""
        start = newStart
        end = newEnd
        self.isAllDay = isAllDay
        location = ""
        notes = ""
        self.calendarID = calendarID
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && end > start
    }
}

struct EventEditorView: View {
    @ObservedObject var draft: EventDraft
    @EnvironmentObject var store: PlannerStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Event title", text: $draft.title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 17, weight: .semibold))

                    Divider()

                    field("Calendar") {
                        Picker("", selection: $draft.calendarID) {
                            ForEach(store.writableEventCalendars, id: \.calendarIdentifier) { cal in
                                Text(cal.title).tag(cal.calendarIdentifier)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 200)
                    }

                    field("All-day") {
                        Toggle("", isOn: $draft.isAllDay)
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                    }

                    field("Starts") {
                        DatePicker("", selection: $draft.start,
                                   displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute])
                            .labelsHidden()
                            .datePickerStyle(.compact)
                    }

                    field("Ends") {
                        DatePicker("", selection: $draft.end,
                                   displayedComponents: draft.isAllDay ? [.date] : [.date, .hourAndMinute])
                            .labelsHidden()
                            .datePickerStyle(.compact)
                    }

                    field("Location") {
                        TextField("Optional", text: $draft.location)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Notes")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $draft.notes)
                            .font(.system(size: 12))
                            .frame(height: 80)
                            .padding(4)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color(nsColor: .textBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.12))
                            )
                    }

                    if draft.isRecurring {
                        Text("This is a repeating event — the change applies to this occurrence only.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(18)
            }

            Divider()
            footer
        }
        .frame(width: 470, height: 540)
        .onChange(of: draft.isAllDay) { allDay in
            // Keep the range sane when the shape changes: an all-day event
            // covers whole days, a timed one needs a non-zero span.
            if allDay {
                let cal = Calendar.current
                draft.start = cal.startOfDay(for: draft.start)
                draft.end = cal.startOfDay(for: draft.end) == draft.start
                    ? cal.date(byAdding: .day, value: 1, to: draft.start) ?? draft.end
                    : cal.startOfDay(for: draft.end)
            } else if draft.end <= draft.start {
                draft.end = draft.start.addingTimeInterval(3600)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "calendar")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(draft.isNew ? "New event" : "Edit event")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            if draft.isNew {
                Text(rangeText)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            if !draft.isEditable {
                Text("Read-only calendar")
                    .font(.system(size: 11))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    /// What the drag or click actually captured — shown so a wrong time is caught
    /// before Save rather than after.
    private var rangeText: String {
        let day = draft.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        if draft.isAllDay { return "\(day) · all-day" }
        let from = draft.start.formatted(date: .omitted, time: .shortened)
        let to = draft.end.formatted(date: .omitted, time: .shortened)
        return "\(day) · \(from) – \(to)"
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if draft.isEditable && !draft.isNew {
                Button(role: .destructive) {
                    store.deleteEditingEvent()
                    dismiss()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.red)
            }
            Spacer()
            Button("Cancel") {
                store.closeEventEditor()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
            Button("Save") {
                store.saveEditingEvent()
                dismiss()
            }
            .keyboardShortcut(.defaultAction)
            .disabled(!draft.isValid || !draft.isEditable)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 70, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }
}
