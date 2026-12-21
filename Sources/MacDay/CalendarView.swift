import SwiftUI
import UniformTypeIdentifiers

// MARK: - Scale

enum CalendarScale: String, CaseIterable, Identifiable {
    case month, week, day, agenda

    var id: String { rawValue }

    var title: String {
        switch self {
        case .month: return "Month"
        case .week: return "Week"
        case .day: return "Day"
        case .agenda: return "Agenda"
        }
    }

    /// Single-key shortcut shown in the timeframe menu and handled by the
    /// keyboard monitor.
    var shortcutKey: String {
        switch self {
        case .month: return "M"
        case .week: return "W"
        case .day: return "D"
        case .agenda: return "A"
        }
    }
}

/// Month grid, week time grid, single-day time grid, and agenda — one header,
/// four bodies. Scale is remembered between launches.
struct CalendarView: View {
    /// Live drag on the time grid: the ghost block and, on release, the new event.
    // Dragging an existing appointment: mode says whether the whole block moves
    // or only its top/bottom edge. `delta` is a live vertical translation so the
    // block follows the pointer before anything is written to EventKit.
    private enum EventDragMode { case move, top, bottom }
    private struct EventDrag: Equatable {
        let id: String
        let mode: EventDragMode
        var delta: CGFloat
        /// Whole columns the pointer has crossed, for moving an event to another day.
        var dayShift: Int = 0
    }

    @State private var eventDrag: EventDrag?
    @State private var dragDay: Date?
    @State private var dragFromY: CGFloat?
    @State private var dragToY: CGFloat?
    /// Which column a dragged task is hovering, for the landing highlight.
    @State private var taskDropDay: Date?
    /// The all-day lane being hovered by a dragged reminder.
    @State private var laneDropDay: Date?
    @AppStorage("calendarShowsScheduling") private var showsScheduling = false
    @EnvironmentObject var store: PlannerStore

    private var calendar: Calendar { Calendar.current }

    private let startHour = 6
    private let endHour = 23
    private let rowHeight: CGFloat = 46
    private let gutter: CGFloat = 46

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                switch store.calendarScale {
                case .month:
                    monthBody
                case .week:
                    timeGrid(days: store.weekDays)
                case .day:
                    timeGrid(days: [store.selectedDay])
                case .agenda:
                    agendaBody
                }

                // Scheduling is a mode of the calendar, so its list lives beside
                // the grid rather than on top of it: drag right-to-left to book.
                if showsScheduling, schedulingSupported {
                    Divider()
                    unscheduledPanel
                }
            }
        }
    }

    /// Month and agenda have no time slots to drop into, so the mode is only
    /// offered where it can actually do something.
    private var schedulingSupported: Bool {
        store.calendarScale == .week || store.calendarScale == .day
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(periodTitle)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                if let weekLabel {
                    Text(weekLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                store.shiftPeriod(-1)
            } label: {
                Image(systemName: "chevron.left")
            }
            .buttonStyle(.borderless)
            .help("Previous")

            Button("Today") { store.goToToday() }
                .buttonStyle(.borderless)

            Button {
                store.shiftPeriod(1)
            } label: {
                Image(systemName: "chevron.right")
            }
            .buttonStyle(.borderless)
            .help("Next")

            Menu {
                Picker("Timeframe", selection: scaleBinding) {
                    ForEach(CalendarScale.allCases) { scale in
                        Text("\(scale.title)  (\(scale.shortcutKey))").tag(scale)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Text(store.calendarScale.title.uppercased())
                        .font(.system(size: 11, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Timeframe — press D / W / M / A")

            if schedulingSupported {
                Toggle(isOn: Binding(
                    get: { showsScheduling },
                    set: { showsScheduling = $0 }
                )) {
                    Label("Scheduling", systemImage: showsScheduling
                          ? "rectangle.righthalf.inset.filled"
                          : "rectangle.righthalf.inset.filled.arrow.right")
                        .font(.system(size: 11, weight: .medium))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Show the unscheduled list on the right — drag a task onto the grid to book it")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private var scaleBinding: Binding<CalendarScale> {
        Binding(
            get: { store.calendarScale },
            set: { store.selectScale($0) }
        )
    }

    /// "Week 49" beside the range in week view — and nowhere else, so the other
    /// timeframes keep their original headings.
    private var weekLabel: String? {
        guard store.calendarScale == .week, let first = store.weekDays.first else { return nil }
        return "Week \(isoWeekNumber(for: first))"
    }

    /// ISO 8601 week number, matching the month grid's WK column.
    private func isoWeekNumber(for day: Date) -> Int {
        var iso = Calendar(identifier: .iso8601)
        iso.timeZone = calendar.timeZone
        return iso.component(.weekOfYear, from: day)
    }

    private var periodTitle: String {
        switch store.calendarScale {
        case .month:
            return store.visibleMonth.formatted(.dateTime.month(.wide).year())
        case .week:
            let days = store.weekDays
            guard let first = days.first, let last = days.last else { return "Week" }
            return first.formatted(.dateTime.month(.abbreviated).day())
                + " – " + last.formatted(.dateTime.month(.abbreviated).day().year())
        case .day:
            return store.selectedDay.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        case .agenda:
            return "Agenda"
        }
    }

    // MARK: - Month

    private var monthBody: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(spacing: 0) {
                monthWeekdayHeader
                monthWeeks
            }
            .frame(minWidth: 430)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            Divider()
            monthAgenda
                .frame(width: 320)
        }
    }

    private var weekColumnWidth: CGFloat { 24 }

    private var monthWeekdayHeader: some View {
        HStack(spacing: 1) {
            Text("WK")
                .font(.system(size: 9, weight: .semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
                .frame(width: weekColumnWidth)
            ForEach(["MON", "TUE", "WED", "THU", "FRI", "SAT", "SUN"], id: \.self) { day in
                Text(day)
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    /// Apple Calendar's month grid: one row per week, each row sized to its
    /// tallest cell, with the ISO week number in a leading column.
    private var monthWeeks: some View {
        let days = store.monthGridDays
        let weeks: [[Date]] = stride(from: 0, to: days.count, by: 7).map { start in
            Array(days[start ..< min(start + 7, days.count)])
        }
        return VStack(spacing: 1) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 1) {
                    weekNumberCell(week)
                    ForEach(week, id: \.self) { day in
                        monthDayCell(day)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func weekNumberCell(_ week: [Date]) -> some View {
        let number = isoWeekNumber(for: week.first ?? Date())
        return Text("\(number)")
            .font(.system(size: 9, weight: .medium).monospacedDigit())
            .foregroundStyle(.tertiary)
            .frame(width: weekColumnWidth)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, 3)
    }

    private struct MonthItem: Identifiable {
        let id: String
        let title: String
        let time: String?
        let color: Color
        let isTask: Bool
    }

    private func monthItems(_ day: Date) -> [MonthItem] {
        let isToday = calendar.isDateInToday(day)
        let events = store.eventsOn(day)
        let tasks = store.calendarTasksOn(day)

        var items: [MonthItem] = events.map { event in
            MonthItem(
                id: event.id,
                title: event.title,
                time: event.isAllDay ? nil : event.start.formatted(date: .omitted, time: .shortened),
                color: event.color,
                isTask: false
            )
        }
        items += tasks.map { task in
            MonthItem(
                id: task.id,
                title: task.title,
                time: (task.hasTime ? task.due : nil)?.formatted(date: .omitted, time: .shortened),
                color: task.listColor,
                isTask: true
            )
        }
        return items
    }

    private func monthDayCell(_ day: Date) -> some View {
        let inMonth = calendar.isDate(day, equalTo: store.visibleMonth, toGranularity: .month)
        let isToday = calendar.isDateInToday(day)
        let isSelected = calendar.isDate(day, inSameDayAs: store.selectedDay)
        let items = monthItems(day)
        let visible = 3

        return Button {
            store.selectDay(day)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    Text("\(calendar.component(.day, from: day))")
                        .font(.system(size: 10, weight: isToday ? .bold : .medium, design: .rounded))
                        .foregroundStyle(numberColor(inMonth: inMonth, isToday: isToday))
                        .frame(minWidth: 15, minHeight: 15)
                        .background(Circle().fill(isToday ? Color.accentColor : Color.clear))
                }
                .padding(.bottom, 1)

                ForEach(items.prefix(visible)) { item in
                    monthPill(item)
                }
                if items.count > visible {
                    Text("+\(items.count - visible) more")
                        .font(.system(size: 8, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                }
                Spacer(minLength: 0)
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isSelected
                          ? Color.accentColor.opacity(0.12)
                          : Color(nsColor: .textBackgroundColor).opacity(inMonth ? 1 : 0.35))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(isToday ? Color.accentColor.opacity(0.5) : Color.primary.opacity(0.05))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("New Event…") { store.beginNewEvent(start: store.defaultEventStart(on: day)) }
        }
        .help(day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
    }

    private func monthPill(_ item: MonthItem) -> some View {
        HStack(spacing: 2) {
            if item.isTask {
                Image(systemName: "checklist")
                    .font(.system(size: 6, weight: .bold))
            }
            Text(item.title)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
            Spacer(minLength: 0)
            if let time = item.time {
                Text(time)
                    .font(.system(size: 8))
                    .opacity(0.85)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 3)
        .padding(.vertical, 1)
        .background(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(item.color.opacity(0.85))
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if item.isTask {
                store.openInspector(item.id)
            } else if let card = store.eventCard(withID: item.id) {
                store.beginEditing(card)
            }
        }
        .contextMenu {
            if item.isTask {
                Button("Mark Complete") { store.complete(item.id) }
                Button("Edit…") { store.openInspector(item.id) }
                Divider()
                Button("Delete", role: .destructive) { store.delete(item.id) }
            } else if let card = store.eventCard(withID: item.id) {
                Button("Edit event…") { store.beginEditing(card) }
                Divider()
                Button("Delete Event", role: .destructive) { store.delete(card) }
            }
        }
    }

    private func numberColor(inMonth: Bool, isToday: Bool) -> Color {
        if isToday { return .white }
        return inMonth ? .primary : .secondary.opacity(0.5)
    }

    private var monthAgenda: some View {
        let day = store.selectedDay
        let isToday = calendar.isDateInToday(day)
        let events = store.eventsOn(day)
        let tasks = store.calendarTasksOn(day)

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

            InlineAddTask(placeholder: "Add task on this day") { capture, repeatRule in
                store.addTask(capture, fallbackDue: day, listID: nil, repeatRule: repeatRule)
            }
            .padding(12)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.dynamic(light: 0xFCFAF7, dark: 0x222224))
    }

    // MARK: - Week / day time grid

    private func timeGrid(days: [Date]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear
                    .frame(width: gutter, height: 1)
                ForEach(days, id: \.self) { day in
                    dayHeader(day, isLast: day == days.last)
                }
            }
            .padding(.vertical, 2)

            // Only take a row when there is actually an all-day event.
            if days.contains(where: {
                !store.allDayEventsOn($0).isEmpty || !store.untimedTasksOn($0).isEmpty
            }) {
                allDayRow(days: days)
                Divider()
            }

            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    hourGutter
                    ForEach(days, id: \.self) { day in
                        timeColumn(day, days: days)
                    }
                }
            }
        }
    }

    private func dayHeader(_ day: Date, isLast: Bool) -> some View {
        let isToday = calendar.isDateInToday(day)
        let isSelected = calendar.isDate(day, inSameDayAs: store.selectedDay)
        return Button {
            store.selectDay(day)
        } label: {
            VStack(spacing: 1) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
                Text("\(calendar.component(.day, from: day))")
                    .font(.system(size: 13, weight: isToday ? .bold : .medium, design: .rounded))
                    .foregroundStyle(isToday ? Color.white : Color.primary)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(isToday ? Color.accentColor : (isSelected ? Color.primary.opacity(0.08) : Color.clear)))
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if !isLast {
                Rectangle().fill(Color.primary.opacity(0.06)).frame(width: 1)
            }
        }
    }

    /// One item in the all-day band, positioned across the whole week rather than
    /// inside a day column. An all-day event that runs Mon–Wed is one bar that
    /// crosses the day boundaries, the way Calendar.app draws it, instead of the
    /// same title repeated in three columns.
    private struct BandItem: Identifiable {
        enum Kind {
            case event(EventCard)
            case task(TaskCard)
        }
        let id: String
        let kind: Kind
        let startCol: Int
        let span: Int
        var row: Int = 0
    }

    /// Greedy first-fit packing: events longest-first, then untimed reminders; each
    /// item takes the first row whose whole span is free. Returns the items with
    /// their row and the number of rows the band needs.
    private func bandLayout(days: [Date]) -> (items: [BandItem], rows: Int) {
        let dayCount = days.count
        guard dayCount > 0 else { return ([], 0) }

        // Pull the all-day events once per day, then merge the same id into one span.
        let perDayEvents = days.map { store.allDayEventsOn($0) }
        var seenEvents = Set<String>()
        var raw: [BandItem] = []
        for (idx, dayEvents) in perDayEvents.enumerated() {
            for event in dayEvents where seenEvents.insert(event.id).inserted {
                var last = idx
                var j = idx
                while j + 1 < dayCount,
                      perDayEvents[j + 1].contains(where: { $0.id == event.id }) {
                    j += 1
                    last = j
                }
                raw.append(BandItem(id: "e:" + event.id, kind: .event(event),
                                    startCol: idx, span: last - idx + 1))
            }
        }

        var seenTasks = Set<String>()
        for (idx, day) in days.enumerated() {
            for task in store.untimedTasksOn(day) where seenTasks.insert(task.id).inserted {
                raw.append(BandItem(id: "t:" + task.id, kind: .task(task), startCol: idx, span: 1))
            }
        }

        // Longest span first so a week-long holiday sits on the top row, single-day
        // chips fill in wherever there is room.
        raw.sort { lhs, rhs in
            if lhs.span != rhs.span { return lhs.span > rhs.span }
            return lhs.startCol < rhs.startCol
        }

        var occupied: [[Bool]] = []
        var placed: [BandItem] = []
        for var item in raw {
            var row = 0
            while true {
                if row == occupied.count {
                    occupied.append(Array(repeating: false, count: dayCount))
                }
                let free = (item.startCol..<(item.startCol + item.span))
                    .allSatisfy { !occupied[row][$0] }
                if free { break }
                row += 1
            }
            for col in item.startCol..<(item.startCol + item.span) {
                occupied[row][col] = true
            }
            item.row = row
            placed.append(item)
        }
        return (placed, occupied.count)
    }

    private func allDayRow(days: [Date]) -> some View {
        let layout = bandLayout(days: days)
        let rowPitch: CGFloat = 17
        // The band needs a real height, not "as tall as its chips": an empty lane is
        // exactly where you want to drop a reminder onto a day, and a 4 pt strip was
        // not a target.
        let bandHeight = max(26, CGFloat(layout.rows) * rowPitch + 8)

        return HStack(alignment: .top, spacing: 0) {
            Text("all-day")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: gutter, alignment: .trailing)
                .padding(.trailing, 4)

            GeometryReader { geo in
                let colW = geo.size.width / CGFloat(days.count)
                ZStack(alignment: .topLeading) {
                    // One drop target per day fills the band, behind the chips, so a
                    // drop can land anywhere on a day's strip — including the gap
                    // beside a chip and the empty rows under the last one.
                    HStack(spacing: 0) {
                        ForEach(days, id: \.self) { day in
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(laneDropDay == day ? Color.accentColor.opacity(0.12) : Color.clear)
                                .frame(width: colW, height: bandHeight)
                                .contentShape(Rectangle())
                                .dropDestination(for: String.self) { ids, _ in
                                    guard let id = ids.first else { return false }
                                    store.moveToDay(id, day)
                                    return true
                                } isTargeted: { hovering in
                                    if hovering {
                                        laneDropDay = day
                                    } else if laneDropDay == day {
                                        laneDropDay = nil
                                    }
                                }
                        }
                    }

                    ForEach(layout.items) { item in
                        bandChip(item)
                            .frame(width: max(24, colW * CGFloat(item.span) - 3), alignment: .leading)
                            .offset(x: CGFloat(item.startCol) * colW + 1,
                                    y: 4 + CGFloat(item.row) * rowPitch)
                    }
                }
                .frame(width: geo.size.width, height: bandHeight, alignment: .topLeading)
            }
            .frame(height: bandHeight)
        }
        .frame(height: bandHeight, alignment: .top)
        .padding(.bottom, 4)
    }

    @ViewBuilder
    private func bandChip(_ item: BandItem) -> some View {
        switch item.kind {
        case .event(let event):
            stripChip(event.title, color: event.color, icon: nil)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { store.beginEditing(event) }
                .contextMenu {
                    if event.isEditable {
                        Button("Edit event…") { store.beginEditing(event) }
                        Button("Delete Event", role: .destructive) { store.delete(event) }
                    }
                }
                .help(event.title)
        case .task(let task):
            untimedChip(task)
                .contentShape(Rectangle())
                // Drag to another day up here, or down into the grid to give it a
                // time. The same pipeline the board uses.
                .draggable(task.id)
                // Simultaneous, not onTapGesture: a double-tap recogniser holds the
                // mouse down waiting for a second click, which cancels the drag.
                .simultaneousGesture(TapGesture(count: 2).onEnded {
                    store.openTaskDialog(task.id)
                })
                .contextMenu {
                    Button("Mark Complete") { store.complete(task.id) }
                    Button("Edit…") { store.openInspector(task.id) }
                    Divider()
                    Button("Delete", role: .destructive) { store.delete(task.id) }
                }
                .help(task.title
                      + " · drag to another day, or down into the grid to give it a time"
                      + " · double-click to edit")
        }
    }

    /// A reminder with no clock time, sitting in the all-day lane. Same chip shape
    /// as an all-day event, but the leading mark is a control you can click to
    /// complete — the block rows and the lane must not disagree about that.
    private func untimedChip(_ task: TaskCard) -> some View {
        HStack(spacing: 4) {
            LaneCircle { store.complete(task.id) }
            Text(task.title)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(task.listColor.opacity(0.85))
        )
    }

    private func stripChip(_ title: String, color: Color, icon: String?) -> some View {
        HStack(spacing: 2) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 7, weight: .semibold))
            }
            Text(title)
                .font(.system(size: 9, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 3, style: .continuous)
                .fill(color.opacity(0.85))
        )
    }

    private var hourGutter: some View {
        VStack(spacing: 0) {
            ForEach(startHour..<endHour, id: \.self) { hour in
                // Colour.clear + overlay instead of a padded Text: padding applied
                // outside .frame(width:) widens the column past the 46 pt spacer used
                // by the day header and the all-day row, which shoved the label into
                // the grid (the "12 PM outside" look).
                Color.clear
                    .frame(width: gutter, height: rowHeight)
                    .overlay(alignment: .topTrailing) {
                        Text(hourLabel(hour))
                            .font(.system(size: 8.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.trailing, 6)
                            .offset(y: -5)
                    }
            }
        }
        .frame(width: gutter)
    }

    /// Where the "now" line sits, or nil when the current time is outside the
    /// hours the grid draws.
    private func nowOffset(_ date: Date) -> CGFloat? {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let minutes = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        guard minutes >= startHour * 60, minutes <= endHour * 60 else { return nil }
        return CGFloat(minutes - startHour * 60) * (rowHeight / 60)
    }

    private func hourLabel(_ hour: Int) -> String {
        let suffix = hour < 12 ? "AM" : "PM"
        let display = hour % 12 == 0 ? 12 : hour % 12
        return "\(display) \(suffix)"
    }

    private func timeColumn(_ day: Date, days: [Date]) -> some View {
        let events = store.timedEventsOn(day)
        let isToday = calendar.isDateInToday(day)

        return VStack(spacing: 0) {
            ForEach(startHour..<endHour, id: \.self) { _ in
                VStack(spacing: 0) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 1)
                    Spacer(minLength: 0)
                }
                .frame(height: rowHeight)
            }
        }
        // One packing pass over appointments AND time-boxed reminders, so a reminder
        // due under a meeting is drawn beside it, half width, the way Calendar.app
        // splits the column — it used to sit underneath the meeting's solid fill and
        // vanish from the grid.
        .overlay(alignment: .topLeading) {
            GeometryReader { geo in
                let width = geo.size.width
                let dayIndex = days.firstIndex(of: day) ?? 0
                ForEach(placedBlocks(events: events, on: day)) { placed in
                    let columnWidth = width / CGFloat(placed.columns)
                    Group {
                        switch placed.kind {
                        case .event(let card):
                            eventBlock(card, on: day, dayIndex: dayIndex,
                                       dayCount: days.count, dayWidth: width)
                        case .task(let task):
                            taskBlock(task)
                        }
                    }
                    .frame(width: max(44, columnWidth - 2), alignment: .topLeading)
                    .offset(x: columnWidth * CGFloat(placed.column) + 1, y: placed.top)
                }
            }
        }
        // "Now" — the one line that makes a day column readable at a glance. Red
        // like Calendar.app, redrawn on the minute, and hit-testing off so it can
        // never steal a click meant for a block underneath it. The time sits in the
        // gutter on the axis, the way Calendar.app labels it.
        .overlay(alignment: .topLeading) {
            if isToday {
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    if let y = nowOffset(context.date) {
                        ZStack(alignment: .topLeading) {
                            NowLine(tint: .red)
                                .offset(y: y)
                            Text(context.date.formatted(date: .omitted, time: .shortened))
                                .font(.system(size: 8, weight: .bold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 3)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.red))
                                .fixedSize()
                                .frame(width: gutter, alignment: .trailing)
                                .padding(.trailing, 3)
                                .offset(x: -gutter, y: y - 8)
                                .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(Color.primary.opacity(0.06))
                .frame(width: 1)
        }
        .background(isToday ? Color.accentColor.opacity(0.03) : Color.clear)
        .frame(maxWidth: .infinity)
        // A block dragged into the next day must draw above that column, otherwise
        // it slides underneath the neighbour's blocks.
        .zIndex(events.contains(where: { $0.id == eventDrag?.id }) ? 1 : 0)
        // Double-click on empty grid, like Calendar.app: snap to the quarter hour
        // under the pointer. Blocks sit in an overlay, so they still take their
        // own double-click and this never fires underneath them.
        .contentShape(Rectangle())
        .dropDestination(for: String.self) { ids, location in
            guard let id = ids.first else { return false }
            // minutesAt yields minutes since midnight, so the ceiling is the last
            // hour of the grid, not the grid's height.
            let latest = endHour * 60 - 30
            let minutes = min(max(startHour * 60, snapNearest(minutesAt(location.y), to: 30)), latest)
            store.schedule(id, on: day, atMinutes: minutes)
            return true
        } isTargeted: { hovering in
            if hovering {
                taskDropDay = day
            } else if taskDropDay == day {
                taskDropDay = nil
            }
        }
        .overlay {
            if taskDropDay == day {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 2)
                    .padding(2)
                    .allowsHitTesting(false)
            }
        }
        .simultaneousGesture(
            SpatialTapGesture(count: 2).onEnded { value in
                // A double-click on an event or a task block is that block's own
                // gesture - without this guard both fired and a stray "New event"
                // dialog opened underneath the thing being edited.
                guard !blockCovers(value.location.y, on: day) else { return }
                let minutes = snapDown(minutesAt(value.location.y))
                createEvent(on: day, from: minutes, to: minutes + 30)
            }
        )
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    dragDay = day
                    dragFromY = value.startLocation.y
                    dragToY = value.location.y
                }
                .onEnded { value in
                    defer {
                        dragDay = nil
                        dragFromY = nil
                        dragToY = nil
                    }
                    // Snap to the half hour in both directions, never shorter than 30 min,
                    // so the dialog always opens on a sane range.
                    let from = snapDown(minutesAt(min(value.startLocation.y, value.location.y)))
                    let to = max(from + 30, snapUp(minutesAt(max(value.startLocation.y, value.location.y))))
                    createEvent(on: day, from: from, to: to)
                }
        )
        .overlay(alignment: .topLeading) {
            if dragDay == day, let a = dragFromY, let b = dragToY {
                let top = min(a, b)
                let height = max(22, abs(b - a))
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.accentColor.opacity(0.25))
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.6))
                    )
                    .frame(height: height)
                    .padding(.horizontal, 2)
                    .offset(y: top)
                    .allowsHitTesting(false)
            }
        }
    }

    // MARK: - Scheduling panel

    /// The list of tasks with no time on the grid. It scrolls on its own, so
    /// browsing a long backlog never scrolls the calendar away underneath it.
    private var unscheduledPanel: some View {
        let tasks = store.unscheduledBacklog()

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "tray.full")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Unscheduled")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                Text("\(tasks.count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                Button {
                    showsScheduling = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Close the unscheduled list")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            if tasks.isEmpty {
                VStack(spacing: 4) {
                    Text("Nothing unscheduled")
                        .font(.system(size: 11, weight: .medium))
                    Text("Every task in this range already has a time.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(16)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(tasks) { task in
                            unscheduledRow(task)
                        }
                    }
                    .padding(8)
                }
                .scrollIndicators(.visible)
            }
        }
        .frame(width: 232)
        .background(Color.primary.opacity(0.02))
    }

    private func unscheduledRow(_ task: TaskCard) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(task.title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 4) {
                Circle()
                    .fill(task.listColor)
                    .frame(width: 6, height: 6)
                Text(unscheduledSubtitle(task))
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
        .contentShape(Rectangle())
        .draggable(task.id)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            store.openTaskDialog(task.id)
        })
        .contextMenu {
            Button("Mark Complete") { store.complete(task.id) }
            Button("Edit…") { store.openInspector(task.id) }
        }
        .help("Drag onto the grid to give it a time, or onto a day's all-day lane for a date with no time")
    }

    private func unscheduledSubtitle(_ task: TaskCard) -> String {
        guard let due = task.due else { return "No date" }
        if calendar.isDateInToday(due) { return "Today" }
        if calendar.isDateInTomorrow(due) { return "Tomorrow" }
        return due.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    // MARK: - Dragging appointments    // MARK: - Dragging appointments

    /// Which day column the pointer is over, expressed as a shift from the
    /// column this block started in. Clamped so a drag past the last day stops
    /// there instead of wrapping.
    private func columnShift(for translationWidth: CGFloat,
                             dayIndex: Int, dayCount: Int, dayWidth: CGFloat) -> Int {
        guard dayCount > 1, dayWidth > 1 else { return 0 }
        let crossed = Int((translationWidth / dayWidth).rounded())
        let target = min(max(dayIndex + crossed, 0), dayCount - 1)
        return target - dayIndex
    }

    private func liveDragOffset(for event: EventCard, dayWidth: CGFloat) -> CGSize {
        guard let drag = eventDrag, drag.id == event.id else { return .zero }
        return CGSize(width: CGFloat(drag.dayShift) * dayWidth, height: drag.delta)
    }

    private func eventResizeHandle(_ event: EventCard, on day: Date,
                                   mode: EventDragMode) -> some View {
        Rectangle()
            .fill(Color.white.opacity(0.02))
            .frame(height: 7)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { value in
                        guard event.isEditable else { return }
                        eventDrag = EventDrag(id: event.id, mode: mode,
                                              delta: value.translation.height)
                    }
                    .onEnded { value in
                        commitEventDrag(event, on: day, mode: mode,
                                        delta: value.translation.height, dayShift: 0)
                    }
            )
    }

    /// Applies the drag once, on release: snapped to 15 minutes, moved to whichever
    /// day column the pointer finished over, clamped inside the visible hours, and
    /// never shorter than 15 minutes.
    private func commitEventDrag(_ event: EventCard, on day: Date,
                                 mode: EventDragMode,
                                 delta: CGFloat, dayShift: Int) {
        defer { eventDrag = nil }
        guard event.isEditable else { return }

        let calendar = Calendar.current
        // Work on the destination day, keeping the event's own time of day.
        let targetDay = calendar.date(byAdding: .day, value: dayShift, to: day) ?? day
        let timeParts = calendar.dateComponents([.hour, .minute], from: event.start)
        var start = calendar.date(bySettingHour: timeParts.hour ?? 9,
                                  minute: timeParts.minute ?? 0,
                                  second: 0, of: targetDay) ?? event.start
        var end = start.addingTimeInterval(event.end.timeIntervalSince(event.start))

        let minutes = Double(delta) * 60.0 / rowHeight
        let snapped = (minutes / 15).rounded() * 15
        let shift = snapped * 60
        switch mode {
        case .move:
            start = start.addingTimeInterval(shift)
            end = end.addingTimeInterval(shift)
        case .top:
            start = min(start.addingTimeInterval(shift), end.addingTimeInterval(-15 * 60))
        case .bottom:
            end = max(end.addingTimeInterval(shift), start.addingTimeInterval(15 * 60))
        }

        // Keep the block inside the hours this grid shows on the destination day.
        if let gridStart = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: targetDay),
           let gridEnd = calendar.date(bySettingHour: endHour, minute: 0, second: 0, of: targetDay) {
            let duration = end.timeIntervalSince(start)
            if start < gridStart {
                start = gridStart
                end = start.addingTimeInterval(duration)
            }
            if end > gridEnd {
                end = gridEnd
                start = max(gridStart, end.addingTimeInterval(-duration))
            }
        }

        // A pure sideways drag with no time change still deserves a save.
        guard abs(delta) > 2 || dayShift != 0 || mode != .move || start != event.start else { return }
        store.reschedule(event, start: start, end: end)
    }

    // MARK: - Overlap layout

    private struct PlacedBlock: Identifiable {
        enum Kind {
            case event(EventCard)
            case task(TaskCard)
        }
        let id: String
        let kind: Kind
        let column: Int
        let columns: Int
        let top: CGFloat
    }

    /// Events and time-boxed reminders packed together: items that overlap in
    /// time share the column instead of covering each other.
    private func placedBlocks(events: [EventCard], on day: Date) -> [PlacedBlock] {
        struct Raw {
            let id: String
            let kind: PlacedBlock.Kind
            let start: Date
            let end: Date
            let top: CGFloat
        }
        var raw: [Raw] = []
        for task in store.timedTasksOn(day) {
            let minutes = store.duration(for: task.id)
            let start = task.due ?? day
            let height = max(24, CGFloat(minutes) * (rowHeight / 60))
            raw.append(Raw(id: "t:" + task.id, kind: .task(task),
                           start: start,
                           end: start.addingTimeInterval(TimeInterval(minutes * 60)),
                           top: offsetY(start, on: day, height: height)))
        }
        for event in events {
            raw.append(Raw(id: "e:" + event.id, kind: .event(event),
                           start: event.start, end: event.end,
                           top: offsetY(event.start, on: day, height: blockHeight(event))))
        }
        raw.sort { $0.start < $1.start }

        var result: [PlacedBlock] = []
        var cluster: [Raw] = []
        var clusterEnd = Date.distantPast

        func flush() {
            guard !cluster.isEmpty else { return }
            var columnEnds: [Date] = []
            var assignment: [(Raw, Int)] = []
            for item in cluster {
                if let index = columnEnds.firstIndex(where: { $0 <= item.start }) {
                    columnEnds[index] = item.end
                    assignment.append((item, index))
                } else {
                    columnEnds.append(item.end)
                    assignment.append((item, columnEnds.count - 1))
                }
            }
            let total = max(1, columnEnds.count)
            for (item, column) in assignment {
                result.append(PlacedBlock(id: item.id, kind: item.kind,
                                          column: column, columns: total, top: item.top))
            }
            cluster = []
        }

        for item in raw {
            if cluster.isEmpty {
                clusterEnd = item.end
            } else if item.start >= clusterEnd {
                flush()
                clusterEnd = item.end
            } else {
                clusterEnd = max(clusterEnd, item.end)
            }
            cluster.append(item)
        }
        flush()
        return result
    }

    private func blockCovers(_ y: CGFloat, on day: Date) -> Bool {
        for task in store.timedTasksOn(day) {
            let height = max(24, CGFloat(store.duration(for: task.id)) * (rowHeight / 60))
            let top = offsetY(task.due ?? day, on: day, height: height)
            if y >= top && y <= top + height { return true }
        }
        for event in store.timedEventsOn(day) {
            let top = offsetY(event.start, on: day)
            if y >= top && y <= top + blockHeight(event) { return true }
        }
        return false
    }

    private func minutesAt(_ y: CGFloat) -> Double {
        Double(startHour * 60) + Double(y / rowHeight) * 60
    }

    private func snapDown(_ minutes: Double) -> Int {
        max(0, (Int(minutes) / 30) * 30)
    }

    /// Nearest step, used when dropping a task: a time box should land under the
    /// pointer, not at the half hour below it.
    private func snapNearest(_ minutes: Double, to step: Int = 15) -> Int {
        Int((minutes / Double(step)).rounded()) * step
    }

    private func snapUp(_ minutes: Double) -> Int {
        max(0, ((Int(minutes) + 29) / 30) * 30)
    }

    /// Pre-populates the editor with the dragged range so the dialog opens filled in.
    private func createEvent(on day: Date, from startMinutes: Int, to endMinutes: Int) {
        guard let midnight = calendar.date(bySettingHour: 0, minute: 0, second: 0, of: day),
              let start = calendar.date(byAdding: .minute, value: startMinutes, to: midnight),
              let end = calendar.date(byAdding: .minute, value: endMinutes, to: midnight) else { return }
        store.beginNewEvent(start: start, end: end)
    }

    private func eventBlock(_ event: EventCard, on day: Date,
                            dayIndex: Int, dayCount: Int, dayWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(event.title)
                .font(.system(size: 10, weight: .semibold))
                .lineLimit(2)
            Text(event.start.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 9))
                .opacity(0.85)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: blockHeight(event), alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(event.color.opacity(0.88))
        )
        .padding(.horizontal, 2)
        .offset(liveDragOffset(for: event, dayWidth: dayWidth))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.beginEditing(event) }
        .highPriorityGesture(
            DragGesture(minimumDistance: 3)
                .onChanged { value in
                    guard event.isEditable else { return }
                    let shift = columnShift(for: value.translation.width,
                                            dayIndex: dayIndex, dayCount: dayCount,
                                            dayWidth: dayWidth)
                    eventDrag = EventDrag(id: event.id, mode: .move,
                                          delta: value.translation.height, dayShift: shift)
                }
                .onEnded { value in
                    let shift = columnShift(for: value.translation.width,
                                            dayIndex: dayIndex, dayCount: dayCount,
                                            dayWidth: dayWidth)
                    commitEventDrag(event, on: day, mode: .move,
                                    delta: value.translation.height, dayShift: shift)
                }
        )
        .overlay(alignment: .top) { eventResizeHandle(event, on: day, mode: .top) }
        .overlay(alignment: .bottom) { eventResizeHandle(event, on: day, mode: .bottom) }
        .contextMenu {
            if event.isEditable {
                Button("Edit event…") { store.beginEditing(event) }
                Divider()
                Button("Delete Event", role: .destructive) { store.delete(event) }
            } else {
                Text("Read-only calendar")
            }
        }
        .help(event.title + " · " + event.start.formatted(date: .omitted, time: .shortened)
              + " – " + event.end.formatted(date: .omitted, time: .shortened)
              + (event.isEditable ? " · double-click to edit" : ""))
    }

    private func minutesFromGridStart(_ date: Date, on day: Date) -> CGFloat {
        let dayStart = calendar.date(bySettingHour: startHour, minute: 0, second: 0, of: day) ?? day
        return CGFloat(date.timeIntervalSince(dayStart) / 60)
    }

    private func offsetY(_ date: Date, on day: Date, height: CGFloat = 24) -> CGFloat {
        let minutes = minutesFromGridStart(date, on: day)
        // Keep out-of-range blocks (before startHour, or in the last hour) on the
        // grid — using the block's own height, so an hour-long box cannot hang
        // off the bottom.
        let maxY = max(0, CGFloat(endHour - startHour) * rowHeight - height)
        return min(max(0, minutes * (rowHeight / 60)), maxY)
    }

    /// A reminder with a time, drawn as a plan rather than a meeting: tinted fill,
    /// dashed edge, checklist glyph. Solid colour is reserved for real events so the
    /// two can never be confused at a glance.
    private func taskBlock(_ task: TaskCard) -> some View {
        let minutes = store.duration(for: task.id)
        let height = max(24, CGFloat(minutes) * (rowHeight / 60))
        // Below ~36 pt there is only room for one line, so the clock is dropped
        // rather than allowed to spill out of the block.
        let roomy = height >= 36

        return VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .top, spacing: 3) {
                CompletionBox(tint: task.listColor) { store.complete(task.id) }
                    .padding(.top, 1)
                Text(task.title)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(roomy ? 2 : 1)
                    .multilineTextAlignment(.leading)
            }
            if let due = task.due, roomy {
                Text(due.formatted(date: .omitted, time: .shortened)
                     + (minutes == 30 ? "" : " · \(minutes)m"))
                    .font(.system(size: 9))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(task.listColor)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: height, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(task.listColor.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .strokeBorder(task.listColor.opacity(0.55),
                              style: StrokeStyle(lineWidth: 1, dash: [3, 2]))
        )
        // Nothing may draw outside the box: the old layout let the time label fall
        // below the fill when the block was too short for two lines.
        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        .padding(.horizontal, 2)
        .contentShape(Rectangle())
        .draggable(task.id)
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            store.openTaskDialog(task.id)
        })
        .contextMenu {
            Button("Mark Complete") { store.complete(task.id) }
            Button("Edit…") { store.openInspector(task.id) }
            Divider()
            ForEach([15, 30, 60, 90], id: \.self) { value in
                Button(value == minutes ? "\(value) minutes ✓" : "\(value) minutes") {
                    store.setDuration(task.id, value)
                }
            }
            Divider()
            Button("Remove time") { store.unschedule(task.id) }
            Button("Delete", role: .destructive) { store.delete(task.id) }
        }
        .help(task.title + " · "
              + (task.due?.formatted(date: .omitted, time: .shortened) ?? "")
              + " · double-click to edit, drag to move")
    }

    private func blockHeight(_ event: EventCard) -> CGFloat {
        let minutes = event.end.timeIntervalSince(event.start) / 60
        return max(22, CGFloat(minutes) * (rowHeight / 60))
    }

    // MARK: - Agenda

    private var agendaBody: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(store.weekDays, id: \.self) { day in
                    agendaDay(day)
                }
            }
            .padding(18)
        }
    }

    private func agendaDay(_ day: Date) -> some View {
        let events = store.eventsOn(day)
        let tasks = store.filtered(
            store.sortedForList(store.tasksOn(day, includingOverdue: calendar.isDateInToday(day)))
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(day.formatted(.dateTime.weekday(.wide)))
                    .font(.system(size: 17, weight: .semibold))
                Text(day.formatted(.dateTime.month(.abbreviated).day()))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if !events.isEmpty || !tasks.isEmpty {
                    Text("\(events.count + tasks.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(events) { event in
                EventCardView(event: event, showsDate: false)
            }
            ForEach(tasks) { task in
                TaskCardView(task: task, column: store.column(for: task), showsDate: false)
                    .contextMenu {
                        Button("Mark Complete") { store.complete(task.id) }
                        Button("Edit…") { store.openInspector(task.id) }
                        Divider()
                        Button("Delete", role: .destructive) { store.delete(task.id) }
                    }
            }
            if events.isEmpty && tasks.isEmpty {
                Text("Nothing scheduled.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 2)
            }

            InlineAddTask(placeholder: "Add task") { capture, repeatRule in
                store.addTask(capture, fallbackDue: day, listID: nil, repeatRule: repeatRule)
            }
        }
    }
}

/// Apple Calendar's affordance for a task: a hollow circle you click to complete.
/// A checklist glyph is decoration; a circle is a control, and the difference is
/// the whole point of putting it in the block.
private struct CompletionBox: View {
    let tint: Color
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(tint.opacity(hovering ? 0.95 : 0.7),
                                  lineWidth: 1.3)
                    .frame(width: 11, height: 11)
                if hovering {
                    Image(systemName: "checkmark")
                        .font(.system(size: 6, weight: .heavy))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: 13, height: 13)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Mark complete")
        .accessibilityLabel("Mark complete")
    }
}

/// The current-time rule: a dot on the column edge, a hairline across it.
private struct NowLine: View {
    let tint: Color

    var body: some View {
        HStack(spacing: 0) {
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
            Rectangle()
                .fill(tint)
                .frame(height: 1.5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .offset(x: -3)
        .allowsHitTesting(false)
    }
}

/// The completion ring on an all-day chip. White on the coloured fill, because the
/// chip is already the task's colour — a tinted ring would vanish into it.
private struct LaneCircle: View {
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(Color.white.opacity(hovering ? 1 : 0.8), lineWidth: 1)
                    .frame(width: 9, height: 9)
                if hovering {
                    Image(systemName: "checkmark")
                        .font(.system(size: 5.5, weight: .black))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 12, height: 12)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Mark complete")
        .accessibilityLabel("Mark complete")
    }
}
