import SwiftUI
import AppKit

/// A desktop panel: borderless, always-on-top, today's reminders and the next
/// appointment. It is a real window rather than a WidgetKit widget — a widget
/// needs an Xcode project, an app extension and an app group, and this app is a
/// SwiftPM executable that ships ad-hoc signed. A floating panel behaves the same
/// on every Mac, needs no signing changes, and ships in the existing pipeline.
final class DesktopPanelController: NSObject {
    static let shared = DesktopPanelController()

    private var panel: NSPanel?
    private weak var store: PlannerStore?

    private var shouldShow: Bool {
        UserDefaults.standard.bool(forKey: "desktopPanelVisible")
    }

    func start(with store: PlannerStore) {
        self.store = store
        if shouldShow { show() }
        // The switch lives in Settings, so react to the defaults change instead of
        // asking the settings view to call us.
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.shouldShow ? self.show() : self.hide()
        }
    }

    private func makePanel(_ store: PlannerStore) -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 272, height: 372),
                        styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered,
                        defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.hidesOnDeactivate = false
        // Visible on every Space, stays put when Mission Control sweeps through.
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        p.contentView = NSHostingView(rootView: DesktopPanelView().environmentObject(store))

        // Remember where it was dragged. On the first run there is nothing to
        // restore, so park it in the top-right corner, clear of the menu bar.
        if !p.setFrameUsingName("MacDayDesktopPanel") {
            if let screen = NSScreen.main {
                let visible = screen.visibleFrame
                p.setFrameOrigin(NSPoint(x: visible.maxX - 272 - 24,
                                         y: visible.maxY - 372 - 24))
            }
        }
        p.setFrameAutosaveName("MacDayDesktopPanel")
        return p
    }

    func show() {
        guard let store else { return }
        if panel == nil { panel = makePanel(store) }
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }
}

// MARK: - Content

private struct DesktopPanelView: View {
    @EnvironmentObject var store: PlannerStore

    private var today: Date { Date() }

    /// The next appointment still running or yet to start today.
    private var nextEvent: EventCard? {
        let now = Date()
        return store.timedEventsOn(today)
            .filter { $0.end > now }
            .sorted { $0.start < $1.start }
            .first
    }

    private var tasks: [TaskCard] {
        store.sortedForList(store.calendarTasksOn(today))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider().opacity(0.35)

            if let event = nextEvent {
                eventRow(event)
                Divider().opacity(0.35)
            }

            if tasks.isEmpty {
                Text("Nothing due today")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(tasks) { task in
                            taskRow(task)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(width: 272, height: 372, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10))
        )
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text("MacDay")
                .font(.system(size: 12, weight: .semibold))
            Text(today.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Button {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.windows.first { $0.title == "MacDay" }?.makeKeyAndOrderFront(nil)
            } label: {
                Image(systemName: "macwindow")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Open the MacDay window")

            Button {
                UserDefaults.standard.set(false, forKey: "desktopPanelVisible")
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Hide the panel (Settings brings it back)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private func eventRow(_ event: EventCard) -> some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(event.color)
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(event.start <= Date() ? "Now" : event.start.formatted(date: .omitted, time: .shortened))
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(event.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func taskRow(_ task: TaskCard) -> some View {
        HStack(spacing: 7) {
            Button {
                store.complete(task.id)
            } label: {
                Image(systemName: "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(task.listColor.opacity(0.9))
            }
            .buttonStyle(.plain)
            .help("Mark complete")

            VStack(alignment: .leading, spacing: 1) {
                Text(task.title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                if task.hasTime, let due = task.due {
                    Text(due.formatted(date: .omitted, time: .shortened))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if task.priority == .high {
                Image(systemName: "exclamationmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { store.openTaskDialog(task.id) }
    }
}
