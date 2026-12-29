internal import AskAgentCore

/// One entry of a notes call's `changes`.
struct IdeaMarkInput: Decodable {
    let mark: IdeaPlanner.Mark

    init(from decoder: any Decoder) throws {
        let place = ToolInputError.entry
        let container = try decoder.container(keyedBy: RecordKey.self)
        // Notes are the person's to write: the model may mark their state or link/unlink tasks (`t*`) and related
        // notes (`n*`), never write or edit note text.
        let op = try container.field("op", String.self) ?? "state"
        guard op == "state" || op == "link" || op == "unlink" else {
            throw ToolInputError("\(place): a note takes op state, link or unlink; notes are the person's to write.")
        }
        try container.only(["op", "ids", "state", "task", "tasks", "related"], in: place, for: "a change to notes")
        guard let ids = try container.refs("ids", prefix: "n", in: place), !ids.isEmpty else {
            throw ToolInputError("\(place): \(op) needs ids.")
        }
        let action: IdeaPlanner.Action
        switch op {
            case "link":
                if container.contains(RecordKey("state")) {
                    throw ToolInputError("\(place): link does not take state.")
                }
                action = .link
            case "unlink":
                if container.contains(RecordKey("state")) {
                    throw ToolInputError("\(place): unlink does not take state.")
                }
                action = .unlink
            default:
                let state: IdeaState
                switch try container.field("state", String.self) {
                    case "acknowledged": state = .acknowledged
                    case "fulfilled": state = .fulfilled
                    case "dismissed": state = .dismissed
                    default:
                        throw ToolInputError(
                            "\(place): state is acknowledged, fulfilled or dismissed; notes are the person's to write."
                        )
                }
                action = .state(state)
        }
        let singleTask = try container.refs("task", prefix: "t", in: place) ?? []
        let multiTasks = try container.refs("tasks", prefix: "t", in: place) ?? []
        let related = try container.refs("related", prefix: "n", in: place) ?? []
        mark = IdeaPlanner.Mark(ideas: ids, action: action, tasks: singleTask + multiTasks, related: related)
    }
}
