import Foundation

/// Which buttons the keyboard accessory bar carries.
public enum EditorAccessoryContent: Sendable, Equatable {
    /// iPhone: formatting and task tokens.
    case full
    /// iPad: the six task-token buttons only (the format cluster is in the header row).
    case tokens
}

/// One button on the keyboard accessory bar. Pure data, so the order and the commands are
/// testable on the Mac; `EditorAccessoryBar` (iOS) turns each item into a `UIButton`.
public struct EditorAccessoryItem: Equatable, Sendable, Identifiable {
    public struct Alternative: Equatable, Sendable {
        public let title: String
        public let command: EditorCommand

        public init(title: String, command: EditorCommand) {
            self.title = title
            self.command = command
        }
    }

    /// Stable key.
    public let id: String
    /// SF Symbol name.
    public let symbol: String
    /// VoiceOver label and large-content title.
    public let label: String
    /// What a tap does; nil when the menu is the tap action.
    public let command: EditorCommand?
    /// The button's menu; empty = no menu.
    public let alternatives: [Alternative]
    /// The menu ends with "Pick Date…" (only the due-date button).
    public let offersDatePicker: Bool

    public var menuIsPrimary: Bool {
        command == nil
    }

    public init(
        id: String, symbol: String, label: String, command: EditorCommand?,
        alternatives: [Alternative] = [], offersDatePicker: Bool = false
    ) {
        self.id = id
        self.symbol = symbol
        self.label = label
        self.command = command
        self.alternatives = alternatives
        self.offersDatePicker = offersDatePicker
    }
}

public enum EditorAccessoryItems {
    public static func items(for content: EditorAccessoryContent) -> [EditorAccessoryItem] {
        switch content {
        case .full: full
        case .tokens: tokens
        }
    }

    private static let tokenIDs = ["due", "priority", "tag", "mention", "kind", "repeat"]

    private static var tokens: [EditorAccessoryItem] {
        tokenIDs.compactMap { id in full.first { $0.id == id } }
    }

    private static func alternative(_ title: String, _ token: String) -> EditorAccessoryItem.Alternative {
        .init(title: title, command: .insertToken(token))
    }

    private static let weekdays = [
        "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday",
    ]

    /// Strings below are the ones `ShellCommand.editorCommand` uses (the app target, which
    /// EditorKit cannot import); keep the two in step.
    private static let full: [EditorAccessoryItem] = [
        .init(id: "todo", symbol: "checklist", label: "To-do", command: .toggleLinePrefix("- [ ] ")),
        .init(
            id: "due", symbol: "calendar", label: "Due date", command: .insertToken(">"),
            alternatives: [alternative("Today", ">today"), alternative("Tomorrow", ">tomorrow")]
                + weekdays.map { alternative($0, ">" + $0.lowercased()) },
            offersDatePicker: true
        ),
        .init(
            id: "priority", symbol: "exclamationmark", label: "Priority", command: .insertToken("!"),
            alternatives: (1 ... 4).map { alternative("P\($0)", "!p\($0)") }
        ),
        .init(id: "bold", symbol: "bold", label: "Bold", command: .wrap(prefix: "**", suffix: "**")),
        .init(id: "italic", symbol: "italic", label: "Italic", command: .wrap(prefix: "*", suffix: "*")),
        .init(id: "tag", symbol: "number", label: "Tag", command: .insertToken("#")),
        .init(id: "mention", symbol: "at", label: "Person", command: .insertToken("@")),
        .init(
            id: "kind", symbol: "questionmark", label: "Kind", command: .insertToken("?"),
            alternatives: AutocompleteContext.kindVocabulary.map { alternative($0.capitalized, "?" + $0) }
        ),
        .init(
            id: "repeat", symbol: "repeat", label: "Repeat", command: .insertToken("&"),
            alternatives: [
                alternative("Every day", "&every day"),
                alternative("Every week", "&every week"),
                alternative("Every 2 weeks", "&every 2 weeks"),
                alternative("Every month", "&every month"),
                alternative("After 1 week", "&after 1 week"),
            ]
        ),
        .init(
            id: "heading", symbol: "textformat.size", label: "Text style", command: nil,
            alternatives: [
                .init(title: "Title", command: .setHeading(1)),
                .init(title: "Heading", command: .setHeading(2)),
                .init(title: "Subheading", command: .setHeading(3)),
                .init(title: "Body", command: .setHeading(0)),
            ]
        ),
        .init(id: "bullet", symbol: "list.bullet", label: "Bullet list", command: .toggleLinePrefix("- ")),
        .init(id: "numbered", symbol: "list.number", label: "Numbered list", command: .toggleLinePrefix("1. ")),
        .init(id: "quote", symbol: "quote.opening", label: "Quote", command: .toggleLinePrefix("> ")),
        .init(id: "link", symbol: "link", label: "Link", command: .link),
        .init(
            id: "strikethrough", symbol: "strikethrough", label: "Strikethrough",
            command: .wrap(prefix: "~~", suffix: "~~")
        ),
        .init(
            id: "code", symbol: "chevron.left.forwardslash.chevron.right", label: "Code",
            command: .wrap(prefix: "`", suffix: "`")
        ),
        .init(
            id: "insert", symbol: "plus.square", label: "Insert", command: nil,
            alternatives: [
                .init(
                    title: "Table",
                    command: .insertBlock("| Column 1 | Column 2 |\n| --- | --- |\n|  |  |", cursorOffset: 2)
                ),
                .init(title: "Horizontal Rule", command: .insertBlock("---", cursorOffset: nil)),
                .init(title: "Add Row Below", command: .tableInsertRow),
                .init(title: "Add Column After", command: .tableInsertColumn),
                .init(title: "Delete Row", command: .tableDeleteRow),
                .init(title: "Delete Column", command: .tableDeleteColumn),
                .init(title: "Align Table", command: .tableAlign),
            ]
        ),
    ]
}
