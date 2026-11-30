import SwiftUI

/// Month grid + day agenda. Read-only for calendar events; tasks can be added
/// to the selected day, and double-clicking a task opens the inspector.
struct CalendarMonthView: View {
    @EnvironmentObject var store: PlannerStore

    private var calendar: Calendar { Calendar.current }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                monthHeader
                Divider()
                weekdayHeader
                monthGrid
            }
            .frame(minWidth: 430)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()
            agenda
                .frame(width: 320)
        }
    }

    // MARK: - Header

    private var monthHeader: some View {
        HStack(spacing: 10) {
            Text(store.visibleMonth.formatted(.dateTime.month(.wide).year()))
                .font(.system(size: 18, weight: .semibold))
            Spacer()
            Button {
                store.shiftMonth(by: -1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .help("Previous month")

            Button("Today") {
                store.goToToday()
            }
            .buttonStyle(.borderless)

            Button {
                store.shiftMonth(by: 1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .help("Next month")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 6) {
            ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { day in
                Text(day)
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    // MARK: - Grid

    private var monthGrid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 6, alignment: .top), count: 7)
        return LazyVGrid(columns: columns, spacing: 6) {
            ForEach(store.monthGridDays, id: \.self) { day in
                dayCell(day)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func dayCell(_ day: Date) -> some View {
        let inMonth = calendar.isDate(day, equalTo: store.visibleMonth, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isSelected = calendar.isDate(day, inSameDayAs: store.selectedDay)
        let tasks = store.filtered(store.tasksOn(day, includingOverdue: isToday))
        let events = store.eventsOn(day)

        return Button {
            store.selectDay(day)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 12, weight: isToday ? .bold : .medium, design: .rounded))
                    .foregroundStyle(numberColor(inMonth: inMonth, isToday: isToday))
                    .frame(width: 20, height: 20)
                    .background(
                        Circle().fill(isToday ? Color.accentColor : Color.clear)
                    )

                if !tasks.isEmpty || !events.isEmpty {
                    HStack(spacing: 3) {
                        if !tasks.isEmpty {
                            Circle()
                                .fill(Color.dynamic(light: 0xE07A52, dark: 0xF0A07F))
                                .frame(width: 5, height: 5)
                            Text("\(tasks.count)")
                                .font(.system(size: 9, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if !events.isEmpty {
                            Circle()
                                .fill(Color.dynamic(light: 0x4C7FC4, dark: 0x82AEE8))
                                .frame(width: 5, height: 5)
                            Text("\(events.count)")
                                .font(.system(size: 9, weight: .medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(cellFill(inMonth: inMonth, isSelected: isSelected))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(isToday ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.06))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
    }

    private func numberColor(inMonth: Bool, isToday: Bool) -> Color {
        if isToday { return .white }
        return inMonth ? .primary : .secondary.opacity(0.5)
    }

    private func cellFill(inMonth: Bool, isSelected: Bool) -> Color {
        if isSelected { return Color.accentColor.opacity(0.14) }
        return Color(nsColor: .textBackgroundColor).opacity(inMonth ? 1 : 0.4)
    }

    // MARK: - Agenda

    private var agenda: some View {
        let day = store.selectedDay
        let isToday = calendar.isDateInToday(day)
        let events = store.eventsOn(day)
        let tasks = store.filtered(store.tasksOn(day, includingOverdue: isToday))

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 17, weight: .semibold))
                Text(day.formatted(.dateTime.month(.wide).day().year()))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(spacing: 8) {
                    ForEach(events) { event in
                        EventCardView(event: event)
                    }
                    ForEach(tasks) { task in
                        TaskCardView(task: task, column: store.column(for: task), showsDate: false)
                    }
                    if events.isEmpty && tasks.isEmpty {
                        Text("Nothing on this day.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    }
                }
                .padding(14)
            }

            Divider()

            InlineAddTask(placeholder: "Add task on this day") { title in
                store.addTask(title: title, due: day, listID: nil)
            }
            .padding(12)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.dynamic(light: 0xFCFAF7, dark: 0x222224))
    }
}
