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
    @AppStorage("menuBarShowsTitle") private var menuBarShowsTitle = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            GroupBox("Startup") {
                Toggle("Open MacDay at login", isOn: $ui.launchAtLogin)
                    .toggleStyle(.switch)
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
                    .padding(.vertical, 2)
            }

            GroupBox("Menu bar") {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("Show the next item next to the icon", isOn: $menuBarShowsTitle)
                        .toggleStyle(.switch)
                    Text("When off, the menu bar keeps the icon only. The panel still lists the next three items.")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 2)
            }

            GroupBox("Installation") {
                HStack(alignment: .center, spacing: 8) {
                    if ui.installed {
                        Image(systemName: "checkmark.seal.fill")
                            .foregroundStyle(.green)
                        Text("Installed in Applications")
                    } else if AppInstaller.canInstall {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("MacDay is running outside Applications")
                                .font(.system(size: 12, weight: .medium))
                            Button("Move to Applications") {
                                AppInstaller.install { error in
                                    ui.message = error
                                    ui.installed = AppInstaller.isInstalled
                                }
                            }
                        }
                    } else {
                        Text("Move MacDay.app into Applications manually.")
                            .font(.system(size: 12))
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }

            if let message = ui.message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 420, height: 230, alignment: .topLeading)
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
