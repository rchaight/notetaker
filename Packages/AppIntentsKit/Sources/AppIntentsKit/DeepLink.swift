import Foundation

/// The one `notetaker://` route table. The widget uses it now; notifications, Control Center
/// and Share (Track C) reuse it. No surface invents its own URL.
///
/// The host is the route; the whole path after the first `/` is the payload, so ids keep their
/// own slashes. `URLComponents` percent-encodes `#`, `?`, `%` and spaces in the path and decodes
/// them again on the way back.
public enum DeepLink: Equatable, Sendable {
    case today
    case tasks
    /// `id` = `TaskRecord.id`, "<noteId>#<line>".
    case task(id: String)
    /// `id` = vault-relative path, "Projects/Q1 Plan.md".
    case note(id: String, line: Int?)
    case capture

    public static let scheme = "notetaker"

    public var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .today:
            components.host = "today"
        case .tasks:
            components.host = "tasks"
        case .capture:
            components.host = "capture"
        case let .task(id):
            components.host = "task"
            components.path = "/" + id
        case let .note(id, line):
            components.host = "note"
            components.path = "/" + id
            if let line {
                components.queryItems = [URLQueryItem(name: "line", value: String(line))]
            }
        }
        return components.url ?? URL(string: "\(Self.scheme)://today")!
    }

    public init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == Self.scheme,
              let host = components.host?.lowercased()
        else { return nil }

        // The decoded path without its leading slash; nil when empty.
        var payload: String? {
            let path = components.path
            guard path.hasPrefix("/") else { return nil }
            let rest = String(path.dropFirst())
            return rest.isEmpty ? nil : rest
        }

        switch host {
        case "today": self = .today
        case "tasks": self = .tasks
        case "capture": self = .capture
        case "task":
            guard let payload else { return nil }
            self = .task(id: payload)
        case "note":
            guard let payload else { return nil }
            let line = components.queryItems?
                .first(where: { $0.name == "line" })?.value
                .flatMap { Self.nonNegativeInt($0) }
            self = .note(id: payload, line: line)
        default:
            return nil
        }
    }

    /// "<noteId>#<line>" → (noteId, line); nil when there is no "#<int>" suffix.
    public static func splitTaskId(_ id: String) -> (noteId: String, line: Int)? {
        guard let hash = id.lastIndex(of: "#") else { return nil }
        let noteId = String(id[..<hash])
        guard !noteId.isEmpty,
              let line = nonNegativeInt(String(id[id.index(after: hash)...]))
        else { return nil }
        return (noteId, line)
    }

    private static func nonNegativeInt(_ text: String) -> Int? {
        guard !text.isEmpty, text.allSatisfy({ $0 >= "0" && $0 <= "9" }) else { return nil }
        return Int(text)
    }
}
