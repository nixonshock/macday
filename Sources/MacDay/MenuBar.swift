import SwiftUI
import AppKit
import EventKit

/// What the menu bar is currently showing: the next appointment, or — when
/// calendars are switched off or there is nothing scheduled — the next reminder.
struct MenuBarFocus {
    let icon: String
    let detail: String
    let title: String
    let isEvent: Bool
}

// MARK: - Menu bar label

struct MenuBarLabel: View {
    @EnvironmentObject var store: PlannerStore
    @AppStorage("menuBarShowsTitle") private var showsTitle = true

    var body: some View {
        if showsTitle, let focus = store.menuBarFocus() {
            Text(labelText(focus))
        } else if let focus = store.menuBarFocus() {
            Image(systemName: focus.icon)
        } else {
            Image(systemName: "checklist")
        }
    }

    private func labelText(_ focus: MenuBarFocus) -> String {
        let title = focus.title.count > 26
            ? String(focus.title.prefix(25)) + "…"
            : focus.title
        return focus.detail.isEmpty ? title : "\(focus.detail) \(title)"
    }
}

// MARK: - Menu bar panel

struct MenuBarPanel: View {
    @EnvironmentObject var store: PlannerStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Divider()

            if rows.isEmpty {
                Text("Nothing coming up.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 14)
            } else {
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        Button {
                            open(row)
                        } label: {
                            rowView(row)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }

            Divider()

            HStack(spacing: 10) {
                Button("Open MacDay") { showApp() }
                    .keyboardShortcut("o")
                Spacer()
                Button("Quit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 330)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: store.showCalendars ? "calendar" : "checklist")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(store.showCalendars ? "Next up" : "Next reminders")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func rowView(_ row: MenuBarRow) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(row.tint)
                .frame(width: 3, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Text(row.detail)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if row.isEvent {
                Image(systemName: "calendar")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
    }

    private var rows: [MenuBarRow] { store.menuBarRows() }

    private func open(_ row: MenuBarRow) {
        showApp()
        if let id = row.taskID {
            store.select(.allTasks)
            store.openInspector(id)
        } else if let event = row.event {
            store.select(.calendar)
            store.selectDay(event.start)
        }
    }

    private func showApp() {
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct MenuBarRow: Identifiable {
    let id: String
    let title: String
    let detail: String
    let tint: Color
    let isEvent: Bool
    let taskID: String?
    let event: EventCard?
}
