// @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import Contracts

/// Who authored an entry in ``IdeaList``: the person's verbatim notes remain strictly immutable to the model,
/// whereas agent-authored ideas (`list: "ideas"`) can be created, tagged, edited, and removed by the model.
public enum NoteAuthor: String, Codable, Sendable, Equatable {
    case person
    case agent
}

/// One note or idea (roadmap 0180, 4p-bSOTA umbrella consolidation).
/// Person-authored notes are kept verbatim and never edited or removed by the model; agent-authored ideas
/// share the same encrypted/compressed log without polluting the task list or person inbox.
public struct Idea: Sendable, Equatable {
    /// `n1`, `n2`, … in the order had; never reused.
    public let id: Int
    public var text: String
    /// When it was had, in seconds since 1970.
    public let made: Int
    /// When it was last edited.
    public var edited: Int?
    public var state: IdeaState
    /// The tasks it became or references (ADR-0141).
    public var tasks: [Int]
    /// Other notes or ideas (`n1`, `n2`, …) related to this entry.
    public var related: [Int]
    /// Author trust boundary (`.person` default for backward compatibility with all prior logs).
    public let author: NoteAuthor
    /// Structured lowercase tags (`[a-z0-9-]{1,24}`, max 8).
    public var tags: [String]

    public init(
        id: Int,
        text: String,
        made: Int,
        edited: Int?,
        state: IdeaState,
        tasks: [Int] = [],
        related: [Int] = [],
        author: NoteAuthor = .person,
        tags: [String] = []
    ) {
        self.id = id
        self.text = text
        self.made = made
        self.edited = edited
        self.state = state
        self.tasks = tasks
        self.related = related
        self.author = author
        self.tags = tags
    }

    public var name: String { "n\(id)" }

    /// Formally verified trust-boundary predicate (`TNI-C6`, `TNI-R2-3`): a model may mutate content
    /// (`add`/`edit`/`remove`/`tags`) ONLY when the entry is not person-authored (`isPersonAuthor == 0`).
    @Proof(.realizes, .smt2("canModelMutateNote"))
    @Spec(
        requires: [
            "isPersonAuthor >= 0", "isPersonAuthor <= 1",
            "isContentMutation >= 0", "isContentMutation <= 1"
        ],
        ensures: [
            "implies(isPersonAuthor == 1 && isContentMutation == 1, !result)",
            "implies(isPersonAuthor == 0 || isContentMutation == 0, result)"
        ]
    )
    public static func canModelMutateNote(isPersonAuthor: Int, isContentMutation: Int) -> Bool {
        isPersonAuthor == 0 || isContentMutation == 0
    }
}

/// Absent `tasks`, `related`, `author`, or `tags`, in records from before they existed, read as defaults.
extension Idea: Codable {
    private enum Key: String, CodingKey {
        // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their reads, inputs, tools and records share a shape over different fields
        case id, text, made, edited, state, tasks, related, author, tags
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        self.init(
            id: try container.decode(Int.self, forKey: .id),
            // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their records share a shape over different fields
            text: try container.decode(String.self, forKey: .text),
            made: try container.decode(Int.self, forKey: .made),
            edited: try container.decodeIfPresent(Int.self, forKey: .edited),
            state: try container.decode(IdeaState.self, forKey: .state),
            tasks: try container.decodeIfPresent([Int].self, forKey: .tasks) ?? [],
            related: try container.decodeIfPresent([Int].self, forKey: .related) ?? [],
            author: try container.decodeIfPresent(NoteAuthor.self, forKey: .author) ?? .person,
            tags: try container.decodeIfPresent([String].self, forKey: .tags) ?? []
                // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their reads, inputs, tools and records share a shape over different fields
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(id, forKey: .id)
        // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their reads, inputs, tools and records share a shape over different fields
        try container.encode(text, forKey: .text)
        try container.encode(made, forKey: .made)
        try container.encodeIfPresent(edited, forKey: .edited)
        try container.encode(state, forKey: .state)
        if !tasks.isEmpty { try container.encode(tasks, forKey: .tasks) }
        if !related.isEmpty { try container.encode(related, forKey: .related) }
        if author != .person { try container.encode(author, forKey: .author) }
        if !tags.isEmpty { try container.encode(tags, forKey: .tags) }
    }
}
