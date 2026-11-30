import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct MacDayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = PlannerStore()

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
                Button("Refresh") { store.refreshAccess() }
                    .keyboardShortcut("r", modifiers: .command)
            }
            CommandMenu("View") {
                Toggle("Show Reminders", isOn: $store.showReminders)
                Toggle("Show Calendars", isOn: $store.showCalendars)
                Toggle("Flagged Only", isOn: $store.flaggedOnly)
                Divider()
                Button("Close Details") { store.closeInspector() }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(store.inspectedTaskID == nil)
            }
        }
    }
}
