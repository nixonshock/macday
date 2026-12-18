import SwiftUI
import WidgetKit
import AppKit

// MARK: - Data
// Mirrors WidgetSnapshot in the app. Same JSON keys, separate target: the widget
// extension is compiled on its own and cannot import the app executable.

struct Snapshot: Codable {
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

enum SnapshotFile {
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MacDay", isDirectory: true)
            .appendingPathComponent("widget.json")
    }

    static func load() -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }
}

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot?
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry {
        Entry(date: Date(), snapshot: Snapshot(
            generatedAt: Date(),
            dayLabel: "Fri 11 Dec",
            nextTitle: "Standup",
            nextTime: "9:30 AM",
            nextColorHex: "#4285F4",
            tasks: [
                Snapshot.Item(id: "1", title: "pay MBB platinum", time: nil, colorHex: "#EA4335", high: true),
                Snapshot.Item(id: "2", title: "Pay tax cp500", time: nil, colorHex: "#34A853", high: false),
                Snapshot.Item(id: "3", title: "Switch Whatsapp", time: nil, colorHex: "#FBBC05", high: false)
            ],
            total: 3))
    }

    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: Date(), snapshot: SnapshotFile.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let entry = Entry(date: Date(), snapshot: SnapshotFile.load())
        // The app reloads the timeline whenever the snapshot changes; this is the
        // floor, so a missed reload still refreshes inside a quarter hour.
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(900))))
    }
}

// MARK: - Colours

func widgetColor(_ hex: String?, fallback: Color = .accentColor) -> Color {
    guard let hex, hex.hasPrefix("#"), hex.count == 7,
          let value = Int(hex.dropFirst(), radix: 16) else { return fallback }
    return Color(.sRGB,
                 red: Double((value >> 16) & 0xFF) / 255,
                 green: Double((value >> 8) & 0xFF) / 255,
                 blue: Double(value & 0xFF) / 255)
}

// MARK: - View

struct MacDayWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: Entry

    var body: some View {
        Group {
            if let snapshot = entry.snapshot {
                switch family {
                case .systemSmall: small(snapshot)
                case .systemLarge: large(snapshot)
                default: medium(snapshot)
                }
            } else {
                empty
            }
        }
        .containerBackground(for: .widget) {
            Color(nsColor: .windowBackgroundColor)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("MacDay").font(.system(size: 12, weight: .semibold))
            Text("Open MacDay once to fill this widget")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var header: some View {
        HStack(spacing: 5) {
            Text("MacDay").font(.system(size: 12, weight: .semibold))
            Text(entry.snapshot?.dayLabel ?? "")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
    }

    private func nextRow(_ snapshot: Snapshot) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(widgetColor(snapshot.nextColorHex, fallback: .blue))
                .frame(width: 3, height: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(snapshot.nextTime ?? "")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(snapshot.nextTitle ?? "")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func taskRows(_ snapshot: Snapshot, limit: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(snapshot.tasks.prefix(limit)) { item in
                HStack(spacing: 6) {
                    Image(systemName: "circle")
                        .font(.system(size: 10))
                        .foregroundStyle(widgetColor(item.colorHex))
                    Text(item.title)
                        .font(.system(size: 11))
                        .lineLimit(1)
                    if let time = item.time {
                        Text(time)
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
            if snapshot.total > limit {
                Text("+\(snapshot.total - limit) more")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func small(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            Text("\(snapshot.total)")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .padding(.top, 2)
            Text(snapshot.total == 1 ? "task today" : "tasks today")
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            if snapshot.nextTitle != nil {
                nextRow(snapshot)
            } else if let first = snapshot.tasks.first {
                HStack(spacing: 6) {
                    Image(systemName: "circle")
                        .font(.system(size: 10))
                        .foregroundStyle(widgetColor(first.colorHex))
                    Text(first.title).font(.system(size: 11)).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func medium(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if snapshot.nextTitle != nil { nextRow(snapshot) }
            taskRows(snapshot, limit: 4)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func large(_ snapshot: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if snapshot.nextTitle != nil {
                nextRow(snapshot)
                Divider().opacity(0.4)
            }
            taskRows(snapshot, limit: 9)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Widget

struct MacDayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "MacDayToday", provider: Provider()) { entry in
            MacDayWidgetView(entry: entry)
        }
        .configurationDisplayName("Today")
        .description("Today's reminders and your next appointment.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

@main
struct MacDayWidgetBundle: WidgetBundle {
    var body: some Widget {
        MacDayWidget()
    }
}
