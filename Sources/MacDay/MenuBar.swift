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

/// Bridges the AppKit popover to the SwiftUI Settings window.
///
/// `openWindow` only exists inside a scene, and the popover is hosted outside one,
/// so RootView stashes the action here when it appears.
extension Notification.Name {
    static let macDayCloseMenuPanel = Notification.Name("MacDayCloseMenuPanel")
}

final class SettingsOpener {
    static let shared = SettingsOpener()
    var open: (() -> Void)?

    func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(name: .macDayCloseMenuPanel, object: nil)
        open?()
    }
}

// MARK: - Menu bar panel

struct MenuBarPanel: View {
    @EnvironmentObject var store: PlannerStore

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
            // Icons rather than words: Settings and Quit, the two things lived in
            // the footer as text before.
            Button {
                NSApp.activate(ignoringOtherApps: true)
                SettingsOpener.shared.openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Settings")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Quit MacDay")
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
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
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
