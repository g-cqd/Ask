internal import AskAgentCore

/// A `tasks` call (ADR-0161, 4p-bSOTA umbrella): on `tasks`, person `notes`, agent `ideas`, or a unified read-only
/// `all` view across all three. One umbrella tool reaches the entire planning & knowledge board without schema bloat.
public enum ListsRequest: Decodable, Sendable {
    /// Unified read-only query spanning tasks, person notes, and agent ideas (`list: "all"`).
    public struct UnifiedRead: Sendable, Equatable {
        public let view: String
        public let text: String?
        public let limit: Int
    }

    case tasks(TaskRequest)
    case notes(IdeaRequest)
    case ideas(IdeaRequest)
    case all(UnifiedRead)

    /// What says which list a call is on when it does not say: read before either list's own decoder refuses what it does not take.
    private struct Hint: Decodable {
        struct Entry: Decodable {
            let ids: String?
            let view: String?
        }
        let changes: [Entry]?
        let read: Entry?

        /// A note's id, or the view only notes have: nothing of the tasks starts with `n` or is `new`.
        var meansNotes: Bool {
            read?.view == "new" || ((changes ?? []) + [read].compactMap(\.self)).contains { $0.ids?.first == "n" }
        }
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: RecordKey.self)
        let list = try container.field("list", String.self)
        switch list {
            case "notes":
                self = .notes(try IdeaRequest(from: decoder, scope: .notes))
            case "ideas":
                self = .ideas(try IdeaRequest(from: decoder, scope: .ideas))
            case "all":
                self = .all(try Self.decodeUnified(from: container))
            case "tasks":
                self = .tasks(try TaskRequest(from: decoder))
            // Not refused for leaving `list` out (ADR-0161): n3 can only be a note, and saying so costs the model a call.
            case nil where (try? Hint(from: decoder))?.meansNotes == true:
                self = .notes(try IdeaRequest(from: decoder, scope: .notes))
            case nil:
                self = .tasks(try TaskRequest(from: decoder))
            default:
                throw ToolInputError("the call: list is tasks, notes, ideas or all.")
        }
    }

    private static func decodeUnified(from container: KeyedDecodingContainer<RecordKey>) throws -> UnifiedRead {
        try container.only(["list", "read"], in: "the call", for: "list all (read-only)")
        guard container.contains(RecordKey("read")) else {
            return UnifiedRead(view: "open", text: nil, limit: ListLimits.defaultReadLimit)
        }
        let read = try container.nestedContainer(keyedBy: RecordKey.self, forKey: RecordKey("read"))
        try read.only(["view", "text", "limit"], in: "read", for: "a unified read")
        let view = try read.field("view", String.self) ?? "open"
        guard ["open", "ready", "all", "summary", "new"].contains(view) else {
            throw ToolInputError("read: view for list all is open, ready, new, all or summary.")
        }
        let limit = try read.field("limit") ?? ListLimits.defaultReadLimit
        guard (1 ... ListLimits.readLimit).contains(limit) else {
            throw ToolInputError("read: limit is 1 to \(ListLimits.readLimit).")
        }
        let text = try read.field("text", String.self)
        if let text, text.count > ListLimits.textLength {
            throw ToolInputError("read: text has at most \(ListLimits.textLength) characters.")
        }
        return UnifiedRead(view: view, text: text, limit: limit)
    }
}
