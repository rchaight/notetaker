import AppIntentsKit
import DesignKit
import SwiftUI
import WidgetKit

/// "Today's Tasks" widget: reads the snapshot the app publishes to the
/// app-group container on every reindex (`Shared/TaskSnapshot.swift`).
/// Tapping opens Today; on iPhone a row's circle completes the task in
/// the file, and (medium) the task text opens its detail.
struct TodayEntry: TimelineEntry {
    let date: Date
    let snapshot: TaskSnapshot?
}

struct TodayProvider: TimelineProvider {
    func placeholder(in _: Context) -> TodayEntry {
        TodayEntry(date: .now, snapshot: TaskSnapshot(
            updated: .now, todayCount: 3, overdueCount: 1,
            items: [
                .init(id: "1", text: "Review the design doc", priority: 1),
                .init(id: "2", text: "Email the dean", priority: nil),
            ]
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (TodayEntry) -> Void) {
        completion(TodayEntry(
            date: .now,
            snapshot: TaskSnapshot.load() ?? placeholder(in: context).snapshot
        ))
    }

    func getTimeline(in _: Context, completion: @escaping (Timeline<TodayEntry>) -> Void) {
        let entry = TodayEntry(date: .now, snapshot: TaskSnapshot.load())
        // The app pokes WidgetCenter on reindex; hourly fallback otherwise.
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }
}

struct TodayTasksWidgetView: View {
    let entry: TodayEntry
    @Environment(\.widgetFamily) private var family

    /// A check button needs a 28 pt row, so the iPhone widget lists three rows, not four.
    private var rowLimit: Int {
        #if os(iOS)
            3
        #else
            4
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Label("Today", systemImage: "checklist")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .widgetAccentable()
                Spacer()
                if let snapshot = entry.snapshot, snapshot.overdueCount > 0 {
                    Text("\(snapshot.overdueCount) overdue")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.red)
                }
            }
            if let snapshot = entry.snapshot, !snapshot.items.isEmpty {
                let shown = snapshot.items.prefix(rowLimit)
                ForEach(shown) { item in
                    HStack(spacing: 6) {
                        check(for: item)
                        title(for: item)
                    }
                }
                if snapshot.todayCount > shown.count {
                    Text("+\(snapshot.todayCount - shown.count) more")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            } else {
                Spacer()
                Label("All clear", systemImage: "checkmark.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .widgetURL(DeepLink.today.url)
        .containerBackground(.background, for: .widget)
    }

    /// The circle: a button that completes the task on iPhone when the snapshot carries the
    /// task's exact line; a plain image on the Mac or for an older snapshot.
    @ViewBuilder
    private func check(for item: TaskSnapshot.Item) -> some View {
        let circle = Image(systemName: "circle")
            .font(.caption2)
            .foregroundStyle(item.priority.map { DS.Palette.priority($0).fill } ?? Color.accentColor)
            .widgetAccentable()
        #if os(iOS)
            if let rawLine = item.rawLine {
                Button(intent: CompleteTaskIntent(taskId: item.id, rawLine: rawLine)) {
                    // 28 pt, not 44: a widget row cannot be taller (06 section 2's one documented exception).
                    circle
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Complete \(item.text)")
            } else {
                circle.accessibilityHidden(true)
            }
        #else
            circle.accessibilityHidden(true)
        #endif
    }

    /// The task text: a link to the task's detail in the medium widget; plain text in the small one,
    /// where `Link` is unsupported and the widget's own tap opens Today.
    @ViewBuilder
    private func title(for item: TaskSnapshot.Item) -> some View {
        let text = Text(item.text)
            .font(.caption)
            .lineLimit(1)
        if family == .systemMedium {
            Link(destination: DeepLink.task(id: item.id).url) {
                text.foregroundStyle(.primary)
            }
        } else {
            text
        }
    }
}

struct TodayTasksWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TodayTasks", provider: TodayProvider()) { entry in
            TodayTasksWidgetView(entry: entry)
        }
        .configurationDisplayName("Today's Tasks")
        .description("Open tasks due today from your Notetaker vault.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct NotetakerWidgets: WidgetBundle {
    var body: some Widget {
        TodayTasksWidget()
    }
}
