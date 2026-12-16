import Foundation

/// The Today's Tasks widget's data, published by the app to the app-group container on every
/// settle (`VaultIndexService.publishWidgetSnapshot`) and read by the widget. Derived: rebuilt on
/// every index pass, never a source of truth.
struct TaskSnapshot: Codable {
    struct Item: Codable, Identifiable {
        var id: String
        var text: String
        var priority: Int?
        /// The exact source line. nil in snapshots written by older builds: the row then has no check button.
        var rawLine: String?
    }

    var updated: Date
    var todayCount: Int
    var overdueCount: Int
    var items: [Item]

    static let fileName = "today-tasks.json"

    static func load() -> TaskSnapshot? {
        guard let container = AppGroup.containerURL else { return nil }
        let url = container.appendingPathComponent(fileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TaskSnapshot.self, from: data)
    }

    /// Atomic write into the app-group container; a no-op without one (ad-hoc dev builds).
    func save() {
        guard let container = AppGroup.containerURL,
              let data = try? JSONEncoder().encode(self) else { return }
        try? data.write(to: container.appendingPathComponent(Self.fileName), options: .atomic)
    }

    /// This snapshot without the item `id`, with `todayCount` reduced by one (floor 0);
    /// nil when the id is absent.
    func removing(id: String) -> TaskSnapshot? {
        guard items.contains(where: { $0.id == id }) else { return nil }
        var copy = self
        copy.items.removeAll { $0.id == id }
        copy.todayCount = max(0, todayCount - 1)
        return copy
    }
}
