import Foundation
import SwiftUI
import AppKit
import Darwin

// MARK: - Moving into /Applications

/// A downloaded app that stays in ~/Downloads is a second-class citizen: it is
/// quarantined, it cannot be found from Launchpad, and macOS re-asks for
/// permission on every launch. This moves the bundle into /Applications from
/// inside the app, which is the only way to do it without a terminal script.
enum AppInstaller {
    static let installedURL = URL(fileURLWithPath: "/Applications/MacDay.app")

    static var isInstalled: Bool {
        Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
            == installedURL.resolvingSymlinksInPath().standardizedFileURL.path
    }

    /// True when we can actually write to /Applications (i.e. not a managed Mac).
    static var canInstall: Bool {
        FileManager.default.isWritableFile(atPath: "/Applications")
    }

    static func install(completion: ((String?) -> Void)? = nil) {
        let source = Bundle.main.bundleURL
        let fm = FileManager.default

        do {
            if fm.fileExists(atPath: installedURL.path) {
                try fm.removeItem(at: installedURL)
            }
            try fm.copyItem(at: source, to: installedURL)
            stripQuarantine(at: installedURL)

            NSWorkspace.shared.open(installedURL)
            // Give the new copy a moment to come up before quitting this one.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                NSApp.terminate(nil)
            }
            completion?(nil)
        } catch {
            completion?(error.localizedDescription)
        }
    }

    /// A copy made by the app still inherits the quarantine flag from the
    /// download, so it has to be removed recursively or Gatekeeper blocks it.
    private static func stripQuarantine(at url: URL) {
        removexattr(url.path, "com.apple.quarantine", 0)
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: nil,
            options: [],
            errorHandler: nil
        ) else { return }
        for case let item as URL in enumerator {
            removexattr(item.path, "com.apple.quarantine", 0)
        }
    }
}

// MARK: - Open at login

/// A user LaunchAgent rather than SMAppService: registration through
/// ServiceManagement needs a Developer ID signature, and this app is ad-hoc
/// signed, so the plist is the only route that works out of the box.
enum LoginItem {
    private static var label: String {
        Bundle.main.bundleIdentifier ?? "com.nixonshock.MacDay"
    }

    private static var plistURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    }

    static var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": ["/usr/bin/open", "-a", Bundle.main.bundleURL.path],
                "RunAtLoad": true,
                "ProcessType": "Interactive",
                "LimitLoadToSessionType": "Aqua"
            ]
            let data = try PropertyListSerialization.data(
                fromPropertyList: plist,
                format: .xml,
                options: 0
            )
            try FileManager.default.createDirectory(
                at: plistURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: plistURL)
        } else {
            try? FileManager.default.removeItem(at: plistURL)
        }
    }
}

// MARK: - UI state

final class PreferencesUIState: ObservableObject {
    @Published var launchAtLogin = LoginItem.isEnabled
    @Published var message: String?
    @Published var installed = AppInstaller.isInstalled
}

final class InstallUIState: ObservableObject {
    @Published var error: String?
}

// MARK: - Preferences

struct PreferencesView: View {
    @StateObject private var ui = PreferencesUIState()

    @AppStorage("menuBarEnabled") private var menuBarEnabled = true
    @AppStorage("menuBarShowsTitle") private var menuBarShowsTitle = true
    @AppStorage("menuBarShowsTime") private var menuBarShowsTime = true
    @AppStorage("menuBarMaxLength") private var menuBarMaxLength = 20
    @AppStorage("menuBarContent") private var menuBarContent = "auto"
    @AppStorage("menuBarIncludeAllDay") private var menuBarIncludeAllDay = false
    @AppStorage("menuBarFollowsView") private var menuBarFollowsView = false
    @AppStorage("desktopPanelVisible") private var desktopPanelVisible = false

    var body: some View {
        // A grouped Form rather than stacked GroupBoxes: macOS gives it the same
        // inset rows, label gutters and section spacing as System Settings, so
        // nothing has to be hand-spaced.
        Form {
            Section {
                Toggle("Open MacDay at login", isOn: $ui.launchAtLogin)
                    .onChange(of: ui.launchAtLogin) { wanted in
                        do {
                            try LoginItem.set(wanted)
                            ui.message = wanted
                                ? "MacDay will open the next time you log in."
                                : "MacDay will no longer open at login."
                        } catch {
                            ui.message = error.localizedDescription
                            ui.launchAtLogin = LoginItem.isEnabled
                        }
                    }
            } header: {
                Text("Startup")
            }

            Section {
                Toggle("Show MacDay in the menu bar", isOn: $menuBarEnabled)

                Toggle("Follow the current view", isOn: $menuBarFollowsView)
                    .help("Off: the menu bar shows your next appointment across every calendar. "
                          + "On: it only reads the calendars, list or tag you have selected \u{2014} "
                          + "and falls back to everything if that view leaves nothing.")
                    .disabled(!menuBarEnabled)

                Group {
                    Toggle("Show the time", isOn: $menuBarShowsTime)
                    Toggle("Show the title next to the icon", isOn: $menuBarShowsTitle)

                    LabeledContent("Max title length") {
                        HStack(spacing: 8) {
                            TextField("", value: $menuBarMaxLength, format: .number)
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 52)
                            Text("characters")
                                .foregroundStyle(.secondary)
                            Stepper("", value: $menuBarMaxLength, in: 6...60)
                                .labelsHidden()
                                .help("Type a number, or step between 6 and 60")
                        }
                    }
                    .disabled(!menuBarShowsTitle)

                    Picker("Show", selection: $menuBarContent) {
                        Text("Next appointment, else reminder").tag("auto")
                        Text("Reminders only").tag("reminders")
                        Text("Appointments only").tag("events")
                    }

                    Toggle("Include all-day events", isOn: $menuBarIncludeAllDay)
                        .disabled(menuBarContent == "reminders")
                }
                .disabled(!menuBarEnabled)
            } header: {
                Text("Menu bar")
            } footer: {
                Text("The panel behind the menu bar item always lists the next three items.")
            }

            Section {
                Toggle("Show the desktop panel", isOn: $desktopPanelVisible)
                    .help("A floating window with today's reminders and your next appointment. "
                          + "Drag it anywhere; it stays where you put it and shows on every Space.")
            } header: {
                Text("Desktop")
            } footer: {
                Text("Not a Notification Centre widget \u{2014} a real always-on-top window, "
                      + "so it needs no extra permissions and works on every Mac.")
            }

            Section {
                if ui.installed {
                    Label {
                        Text("Installed in Applications")
                    } icon: {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                    }
                } else if AppInstaller.canInstall {
                    LabeledContent("MacDay is running outside Applications") {
                        Button("Move to Applications") {
                            AppInstaller.install { error in
                                ui.message = error
                                ui.installed = AppInstaller.isInstalled
                            }
                        }
                    }
                } else {
                    Text("Move MacDay.app into Applications manually.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Installation")
            } footer: {
                if let message = ui.message {
                    Text(message)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .onChange(of: menuBarEnabled) { _ in StatusBarController.shared.refresh() }
        .onChange(of: menuBarShowsTime) { _ in StatusBarController.shared.refresh() }
        .onChange(of: menuBarShowsTitle) { _ in StatusBarController.shared.refresh() }
        .onChange(of: menuBarMaxLength) { _ in StatusBarController.shared.refresh() }
        .onChange(of: menuBarContent) { _ in StatusBarController.shared.refresh() }
        .onChange(of: menuBarIncludeAllDay) { _ in StatusBarController.shared.refresh() }
    }
}

// MARK: - Install banner

/// Shown above the board until the app lives in /Applications. A downloaded app
/// left in ~/Downloads stays quarantined and never appears in Launchpad, so this
/// offers the one-click fix instead of a terminal command.
struct InstallBanner: View {
    @StateObject private var ui = InstallUIState()
    var onInstalled: () -> Void = {}

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.app.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                Text("MacDay is running outside Applications")
                    .font(.system(size: 11, weight: .semibold))
                Text(ui.error ?? "Move it to Applications so it shows up in Launchpad and starts without warnings.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if AppInstaller.canInstall {
                Button("Move to Applications") {
                    AppInstaller.install { error in
                        ui.error = error
                        if error == nil { onInstalled() }
                    }
                }
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
        .background(Color.accentColor.opacity(0.10))
        .overlay(alignment: .bottom) { Divider() }
    }
}
