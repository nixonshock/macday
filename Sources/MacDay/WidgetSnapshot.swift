import Foundation
import SwiftUI
import AppKit
import Combine
import WidgetKit

/// The slice of MacDay the desktop widget draws.
///
/// The widget extension is its own process with its own TCC identity, so it
/// cannot ask for Reminders access and cannot be handed the store object. The app
/// writes this JSON and the widget reads it. Keep the shape in sync with
/// Sources/MacDayWidget/MacDayWidget.swift — same keys, two targets.
struct WidgetSnapshot: Codable {
    struct Item: Codable, Identifiable {
        var id: String
        var title: String
        var time: String?
        var colorHex: String?
        var high: Bool
    }
    var generatedAt: Date
    var dayLabel: String
    var nextTitle: String?
    var nextTime: String?
    var nextColorHex: String?
    var tasks: [Item]
    var total: Int
}

/// Writes the snapshot after every store change, debounced, then tells WidgetKit
/// to redraw. Attached once at launch.
final class WidgetSnapshotWriter {
    static let shared = WidgetSnapshotWriter()

    private var cancellable: AnyCancellable?
    private var pending: DispatchWorkItem?

    /// /Users/Shared, not Application Support: the widget extension is sandboxed
    /// (macOS refuses an unsandboxed widget) and can only read a path named in its
    /// entitlement file, which must be the same on every Mac. A path under the
    /// user's home would have to hardcode the user name.
    static var fileURL: URL {
        URL(fileURLWithPath: "/Users/Shared/MacDay/widget.json")
    }

    func attach(to store: PlannerStore) {
        // objectWillChange fires before the value lands, so write on a delay: by
        // then the pull-from-store read sees the new state.
        cancellable = store.objectWillChange.sink { [weak self] _ in
            self?.schedule(store)
        }
        write(store)
    }

    private func schedule(_ store: PlannerStore) {
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.write(store) }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    private func write(_ store: PlannerStore) {
        let now = Date()
        let day = Calendar.current.startOfDay(for: now)
        let tasks = store.sortedForList(store.calendarTasksOn(day))
        let next = store.timedEventsOn(day)
            .filter { $0.end > now }
            .sorted { $0.start < $1.start }
            .first

        let snapshot = WidgetSnapshot(
            generatedAt: now,
            dayLabel: now.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)),
            nextTitle: next?.title,
            nextTime: next.map { $0.start <= now ? "Now" : $0.start.formatted(date: .omitted, time: .shortened) },
            nextColorHex: next.flatMap { Self.hex($0.color) },
            tasks: tasks.prefix(12).map { task in
                WidgetSnapshot.Item(
                    id: task.id,
                    title: task.title,
                    time: task.hasTime ? task.due?.formatted(date: .omitted, time: .shortened) : nil,
                    colorHex: Self.hex(task.listColor),
                    high: task.priority == .high
                )
            },
            total: tasks.count
        )

        do {
            let directory = Self.fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: Self.fileURL, options: .atomic)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // A widget showing yesterday's list beats an app that crashes on write.
            print("MacDay: widget snapshot write failed \(error.localizedDescription)")
        }
    }

    private static func hex(_ color: Color) -> String? {
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return String(format: "#%02X%02X%02X",
                      Int(round(ns.redComponent * 255)),
                      Int(round(ns.greenComponent * 255)),
                      Int(round(ns.blueComponent * 255)))
    }
}
