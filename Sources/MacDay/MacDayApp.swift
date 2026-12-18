import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        // The login agent stores an absolute path, so it goes stale the moment
        // the app is moved into /Applications. Rewrite it on every launch.
        if LoginItem.isEnabled { try? LoginItem.set(true) }

        // AppKit status item rather than a SwiftUI MenuBarExtra scene: a scene
        // cannot be added or removed at runtime, and this one is switchable.
        StatusBarController.shared.start(with: PlannerStore.shared)
        DesktopPanelController.shared.start(with: PlannerStore.shared)
        WidgetSnapshotWriter.shared.attach(to: PlannerStore.shared)
    }

    // The menu bar item is the point of staying alive: closing the window should
    // leave MacDay running (⌘Q still quits, and the panel has its own Quit).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct MacDayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    // Shared so the AppKit status item can read the same store as the window.
    @StateObject private var store = PlannerStore.shared

    var body: some Scene {
        Window("MacDay", id: "main") {
            RootView()
                .environmentObject(store)
                .frame(minWidth: 900, minHeight: 520)
        }
        .defaultSize(width: 1180, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Task in Today") { store.focusColumn = .today }
                    .keyboardShortcut("n", modifiers: .command)
                    .disabled(store.reminderAccess != .granted)
                Button("New Task in Tomorrow") { store.focusColumn = .tomorrow }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(store.reminderAccess != .granted)
            }
            CommandGroup(after: .newItem) {
                Button("New Event") {
                    store.beginNewEvent(start: store.defaultEventStart(on: store.selectedDay))
                }
                .keyboardShortcut("n", modifiers: [.command, .option])
                .disabled(store.selection != .calendar)
                Button("Refresh") { store.refreshAccess() }
                    .keyboardShortcut("r", modifiers: .command)
                Button(UserDefaults.standard.bool(forKey: "desktopPanelVisible")
                       ? "Hide Desktop Panel" : "Show Desktop Panel") {
                    UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "desktopPanelVisible"),
                                              forKey: "desktopPanelVisible")
                }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            }
            CommandMenu("Go") {
                Button("My day") { store.select(.myDay) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Next 5 Days") { store.select(.next5Days) }
                    .keyboardShortcut("2", modifiers: .command)
                Button("All Tasks") { store.select(.allTasks) }
                    .keyboardShortcut("3", modifiers: .command)
                Button("Calendar") { store.select(.calendar) }
                    .keyboardShortcut("4", modifiers: .command)
            }
            CommandMenu("View") {
                Toggle("Sidebar", isOn: $store.sidebarVisible)
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Divider()
                Toggle("Show Reminders", isOn: $store.showReminders)
                Toggle("Show Calendars", isOn: $store.showCalendars)
                Toggle("Flagged Only", isOn: $store.flaggedOnly)
                Divider()
                Button("Close Details") { store.closeInspector() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(store.inspectedTaskID == nil)
            }
            SettingsCommands()
        }

        Window("Settings", id: "settings") {
            PreferencesView()
                .environmentObject(store)
        }
        .windowResizability(.contentSize)
    }
}

/// ⌘, opens the Settings window.
///
/// Replaces the default app-settings item, which disappears when a plain
/// `Settings` scene is swapped for a `Window(id:)` scene.
struct SettingsCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { openWindow(id: "settings") }
                .keyboardShortcut(",", modifiers: .command)
        }
    }
}
