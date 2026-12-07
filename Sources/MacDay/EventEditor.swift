import SwiftUI
import EventKit

// MARK: - Editing calendar events

/// How an event repeats. Apple Calendar shows these as named presets and hides
/// the raw interval; so do we, with the interval kept separate so "every 2 weeks"
/// is a value rather than a different case.
enum RepeatFrequency: String, CaseIterable, Identifiable {
    case none, daily, weekly, biweekly, monthly, yearly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Never"
        case .daily: return "Every day"
        case .weekly: return "Every week"
        case .biweekly: return "Every 2 weeks"
        case .monthly: return "Every month"
        case .yearly: return "Every year"
        }
    }

    var ekFrequency: EKRecurrenceFrequency? {
        switch self {
        case .none: return nil
        case .daily: return .daily
        case .weekly, .biweekly: return .weekly
        case .monthly: return .monthly
        case .yearly: return .yearly
        }
    }

    var interval: Int {
        self == .biweekly ? 2 : 1
    }

    static func from(_ rule: EKRecurrenceRule) -> RepeatFrequency {
        switch rule.frequency {
        case .daily: return .daily
        case .weekly: return rule.interval >= 2 ? .biweekly : .weekly
        case .monthly: return .monthly
        case .yearly: return .yearly
        default: return .none
        }
    }
}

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
    @Published var urlString: String
    @Published var availability: EKEventAvailability
    @Published var timeZoneID: String

    @Published var repeatFrequency: RepeatFrequency
    @Published var repeatEndDate: Date?
    /// Minutes before the event starts; 0 means at the time of the event.
    @Published var alerts: [Int]
    /// For a repeating event: apply the edit to this occurrence only, or to this
    /// and every later one. EventKit has no third option.
    @Published var applyToFuture: Bool

    init(event: EKEvent) {
        let rule = event.recurrenceRules?.first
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
        urlString = event.url?.absoluteString ?? ""
        availability = event.availability
        timeZoneID = event.timeZone?.identifier ?? ""
        repeatFrequency = rule.map(RepeatFrequency.from) ?? .none
        repeatEndDate = rule?.recurrenceEnd?.endDate
        alerts = (event.alarms ?? []).compactMap { $0.relativeOffset }
            .map { Int(-$0 / 60) }
            .sorted()
        applyToFuture = false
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
        urlString = ""
        availability = .busy
        timeZoneID = ""
        repeatFrequency = .none
        repeatEndDate = nil
        alerts = []
        applyToFuture = false
    }

    var isValid: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && end > start
    }

    /// Built once, on save, so the sheet never has to hand a live rule around.
    func makeRecurrenceRule() -> EKRecurrenceRule? {
        guard let frequency = repeatFrequency.ekFrequency else { return nil }
        let end: EKRecurrenceEnd? = repeatEndDate.map { EKRecurrenceEnd(end: $0) }
        // Weekly rules need the weekday spelled out, otherwise EventKit anchors
        // the series to the day the rule was created rather than the event's day.
        let days: [EKRecurrenceDayOfWeek]?
        if frequency == .weekly {
            // Calendar's weekday numbering is 1...7 starting Sunday, which is
            // exactly EKWeekday's raw values.
            let weekday = EKWeekday(rawValue: Calendar.current.component(.weekday, from: start)) ?? .monday
            days = [EKRecurrenceDayOfWeek(weekday)]
        } else {
            days = nil
        }
        return EKRecurrenceRule(recurrenceWith: frequency,
                                interval: repeatFrequency.interval,
                                daysOfTheWeek: days,
                                daysOfTheMonth: nil,
                                monthsOfTheYear: nil,
                                weeksOfTheYear: nil,
                                daysOfTheYear: nil,
                                setPositions: nil,
                                end: end)
    }
}

// MARK: - Sheet

struct EventEditorView: View {
    @ObservedObject var draft: EventDraft
    @EnvironmentObject var store: PlannerStore
    @Environment(\.dismiss) private var dismiss

    private static let alertChoices: [(minutes: Int, title: String)] = [
        (0, "At time of event"),
        (5, "5 minutes before"),
        (10, "10 minutes before"),
        (15, "15 minutes before"),
        (30, "30 minutes before"),
        (60, "1 hour before"),
        (120, "2 hours before"),
        (1440, "1 day before"),
        (2880, "2 days before"),
        (10080, "1 week before")
    ]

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

                    field("Repeat") {
                        HStack(spacing: 8) {
                            Picker("", selection: $draft.repeatFrequency) {
                                ForEach(RepeatFrequency.allCases) { option in
                                    Text(option.title).tag(option)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 170)

                            if draft.repeatFrequency != .none {
                                repeatEndControl
                            }
                        }
                    }

                    alertsSection

                    if draft.isRecurring && !draft.isNew {
                        field("Changes") {
                            Picker("", selection: $draft.applyToFuture) {
                                Text("This event").tag(false)
                                Text("All future events").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 240)
                            .help("EventKit can change one occurrence or every later one — there is no third option.")
                        }
                    }

                    field("Location") {
                        TextField("Optional", text: $draft.location)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                    }

                    field("URL") {
                        TextField("Optional", text: $draft.urlString)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 320)
                    }

                    field("Show as") {
                        Picker("", selection: $draft.availability) {
                            Text("Busy").tag(EKEventAvailability.busy)
                            Text("Free").tag(EKEventAvailability.free)
                            Text("Tentative").tag(EKEventAvailability.tentative)
                            Text("Unavailable").tag(EKEventAvailability.unavailable)
                        }
                        .labelsHidden()
                        .frame(width: 160)
                    }

                    field("Time zone") {
                        Picker("", selection: $draft.timeZoneID) {
                            Text("Automatic").tag("")
                            ForEach(TimeZone.knownTimeZoneIdentifiers, id: \.self) { identifier in
                                Text(identifier.replacingOccurrences(of: "_", with: " ")).tag(identifier)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 220)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Notes")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        TextEditor(text: $draft.notes)
                            .font(.system(size: 12))
                            .frame(height: 70)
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
                }
                .padding(18)
            }

            Divider()
            footer
        }
        .frame(width: 490, height: 720)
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

    /// "Never / On <date>" — Apple's second row under Repeat.
    private var repeatEndControl: some View {
        HStack(spacing: 6) {
            Picker("", selection: Binding(
                get: { draft.repeatEndDate != nil },
                set: { hasEnd in
                    draft.repeatEndDate = hasEnd
                        ? Calendar.current.date(byAdding: .month, value: 3, to: draft.start) ?? draft.start
                        : nil
                }
            )) {
                Text("Forever").tag(false)
                Text("Until").tag(true)
            }
            .labelsHidden()
            .frame(width: 95)

            if let end = draft.repeatEndDate {
                DatePicker("", selection: Binding(
                    get: { end },
                    set: { draft.repeatEndDate = $0 }
                ), displayedComponents: [.date])
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
        }
    }

    private var alertsSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Alert")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 70, alignment: .leading)

                if draft.alerts.isEmpty {
                    Text("None")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(draft.alerts.enumerated()), id: \.offset) { index, minutes in
                            HStack(spacing: 6) {
                                Picker("", selection: Binding(
                                    get: { minutes },
                                    set: { draft.alerts[index] = $0 }
                                )) {
                                    ForEach(Self.alertChoices, id: \.minutes) { choice in
                                        Text(choice.title).tag(choice.minutes)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 160)

                                Button {
                                    draft.alerts.remove(at: index)
                                } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            HStack(spacing: 10) {
                Color.clear.frame(width: 70, height: 1)
                Button {
                    // Second and later alerts default to 10 minutes before, so a
                    // new row is never a duplicate of the first one.
                    let used = Set(draft.alerts)
                    let next = Self.alertChoices.map(\.minutes).first { !used.contains($0) } ?? 15
                    draft.alerts.append(next)
                } label: {
                    Label("Add alert", systemImage: "plus")
                        .font(.system(size: 11))
                }
                .buttonStyle(.borderless)
                Spacer(minLength: 0)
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
                    Label(draft.applyToFuture && draft.isRecurring ? "Delete all" : "Delete",
                          systemImage: "trash")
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
