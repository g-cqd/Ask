internal import AskAgentCore
internal import Foundation

/// One entry of a notes (`list: "notes"`) or ideas (`list: "ideas"`) call's `changes`.
struct IdeaMarkInput: Decodable {
    let mark: IdeaPlanner.Mark

    init(from decoder: any Decoder) throws {
        try self.init(from: decoder, allowContentOps: false)
    }

    init(from decoder: any Decoder, allowContentOps: Bool) throws {
        let place = ToolInputError.entry
        let container = try decoder.container(keyedBy: RecordKey.self)
        let op = try container.field("op", String.self) ?? "state"
        if allowContentOps {
            switch op {
                case "add":
                    mark = try Self.decodeAdd(container, place: place)
                    return
                case "edit":
                    mark = try Self.decodeEdit(container, place: place)
                    return
                case "remove":
                    mark = try Self.decodeRemove(container, place: place)
                    return
                default: break
            }
        }
        guard op == "state" || op == "link" || op == "unlink" else {
            let why =
                allowContentOps
                ? "an idea takes op add, edit, state, link, unlink or remove."
                : "a note takes op state, link or unlink; notes are the person's to write."
            throw ToolInputError("\(place): \(why)")
        }
        try container.only(["op", "ids", "state", "task", "tasks", "related"], in: place, for: "a change to notes")
        guard let ids = try container.refs("ids", prefix: "n", in: place), !ids.isEmpty
        else {
            throw ToolInputError("\(place): \(op) needs ids.")
        }
        let action = try Self.decodeStateOrLinkAction(op: op, container: container, place: place)
        let singleTask = try container.refs("task", prefix: "t", in: place) ?? []
        let multiTasks = try container.refs("tasks", prefix: "t", in: place) ?? []
        let related = try container.refs("related", prefix: "n", in: place) ?? []
        mark = IdeaPlanner.Mark(ideas: ids, action: action, tasks: singleTask + multiTasks, related: related)
    }

    private static func decodeStateOrLinkAction(
        op: String,
        container: KeyedDecodingContainer<RecordKey>,
        place: String
    ) throws -> IdeaPlanner.Action {
        switch op {
            case "link":
                if container.contains(RecordKey("state")) {
                    throw ToolInputError("\(place): link does not take state.")
                }
                return .link
            case "unlink":
                if container.contains(RecordKey("state")) {
                    throw ToolInputError("\(place): unlink does not take state.")
                }
                return .unlink
            default:
                switch try container.field("state", String.self) {
                    case "acknowledged": return .state(.acknowledged)
                    case "fulfilled": return .state(.fulfilled)
                    case "dismissed": return .state(.dismissed)
                    default:
                        throw ToolInputError(
                            "\(place): state is acknowledged, fulfilled or dismissed; notes are the person's to write."
                        )
                }
        }
    }

    private static func decodeAdd(
        _ container: KeyedDecodingContainer<RecordKey>,
        place: String
    ) throws -> IdeaPlanner.Mark {
        try container.only(
            ["op", "title", "detail", "tags", "task", "tasks", "related"],
            in: place,
            for: "add on ideas"
        )
        let title = try container.field("title", String.self)
        let detail = try container.field("detail", String.self)
        let parts = [title, detail].compactMap { $0 }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !parts.isEmpty else { throw ToolInputError("\(place): add on ideas needs title or detail.") }
        let tags = try container.words("tags") ?? []
        let tasks =
            (try container.refs("task", prefix: "t", in: place) ?? [])
            + (try container.refs("tasks", prefix: "t", in: place) ?? [])
        let related = try container.refs("related", prefix: "n", in: place) ?? []
        return IdeaPlanner.Mark(
            ideas: [],
            action: .add(text: parts.joined(separator: "\n"), tags: tags),
            tasks: tasks,
            related: related
        )
    }

    private static func decodeEdit(
        _ container: KeyedDecodingContainer<RecordKey>,
        place: String
    ) throws -> IdeaPlanner.Mark {
        try container.only(["op", "ids", "title", "detail", "tags"], in: place, for: "edit on ideas")
        guard let ids = try container.refs("ids", prefix: "n", in: place), !ids.isEmpty else {
            throw ToolInputError("\(place): edit needs ids.")
        }
        let title = try container.field("title", String.self)
        let detail = try container.field("detail", String.self)
        let text: String? =
            (title != nil || detail != nil)
            ? [title, detail].compactMap { $0 }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .joined(separator: "\n")
            : nil
        let tags = try container.words("tags")
        guard text != nil || tags != nil else {
            throw ToolInputError("\(place): edit needs title, detail, or tags.")
        }
        return IdeaPlanner.Mark(ideas: ids, action: .edit(text: text, tags: tags))
    }

    private static func decodeRemove(
        _ container: KeyedDecodingContainer<RecordKey>,
        place: String
    ) throws -> IdeaPlanner.Mark {
        try container.only(["op", "ids"], in: place, for: "remove on ideas")
        guard let ids = try container.refs("ids", prefix: "n", in: place), !ids.isEmpty else {
            throw ToolInputError("\(place): remove needs ids.")
        }
        return IdeaPlanner.Mark(ideas: ids, action: .remove)
    }
}
