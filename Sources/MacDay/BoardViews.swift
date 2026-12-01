import SwiftUI
import EventKit

// MARK: - Per-view UI state
// Plain ObservableObjects instead of @State: on the macOS 27 SDK @State is a macro,
// and the Command Line Tools toolchain doesn't ship the SwiftUI macro plugin.

final class ColumnUIState: ObservableObject {
    @Published var isTargeted = false
    @Published var isAdding = false
    @Published var newTitle = ""
}

final class CardUIState: ObservableObject {
    @Published var hovering = false
    @Published var checked = false
    @Published var renaming = false
    @Published var draft = ""
}

// MARK: - Root

struct RootView: View {
    @EnvironmentObject var store: PlannerStore

    var body: some View {
        Group {
            switch store.reminderAccess {
            case .unknown:
                ProgressView("Connecting to Reminders…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .denied:
                AccessNeededView()
            case .granted:
                workspace
            }
        }
        .background(Color.dynamic(light: 0xFCFAF7, dark: 0x1E1E20))
        .alert("Something went wrong", isPresented: Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    private var workspace: some View {
        HStack(spacing: 0) {
            if store.sidebarVisible {
                SidebarView()
                Divider()
            }
            main
            if let id = store.inspectedTaskID, let task = store.task(id) {
                Divider()
                InspectorView(task: task)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeInOut(duration: 0.16), value: store.inspectedTaskID)
        .onExitCommand {
            if store.inspectedTaskID != nil { store.closeInspector() }
        }
        .modifier(KeyboardMonitor())
    }

    private var main: some View {
        VStack(spacing: 0) {
            if !AppInstaller.isInstalled {
                InstallBanner()
            }
            if store.calendarAccess == .denied {
                calendarBanner
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("")
        .searchable(text: $store.searchText, placement: .toolbar, prompt: "Search tasks and tags")
        .toolbar {
            // Variant A: icon, app name, chevron, view name — plain text only.
            // No background anywhere: macOS draws its own capsule around
            // toolbar items, and any fill of ours becomes a pill inside it.
            ToolbarItem(placement: .navigation) {
                HStack(spacing: 6) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) { store.sidebarVisible.toggle() }
                    } label: {
                        Image(systemName: "sidebar.left")
                            .font(.system(size: 13, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .help("Show or hide the sidebar (⌃⌘S)")

                    Text("MacDay")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)

                    Text("\u{203A}")
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 1)

                    Text(store.title(for: store.selection))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Toolbar chips

/// A toolbar toggle drawn as a capsule instead of a system checkbox: the empty
/// checkbox renders as a dark hole on a dark toolbar, and its label greys out in
/// a way that reads as disabled rather than "off".
struct FilterChip: View {
    let title: String
    let tint: Color
    @Binding var isOn: Bool
    var help: String = ""

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isOn ? tint : Color.secondary.opacity(0.7))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(isOn ? tint.opacity(0.15) : Color.primary.opacity(0.05))
            )
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(isOn ? tint.opacity(0.35) : Color.primary.opacity(0.09))
            )
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(help)
    }
}
