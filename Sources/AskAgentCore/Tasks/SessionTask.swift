/// One task of a session's list (ADR-0140, ADR-0141).
public struct SessionTask: Sendable, Equatable {
    /// `t1`, `t2`, … in the order tasks are made; never reused.
    public let id: Int
    /// One line, unique in its list (checked when a change is planned).
    public var title: String
    /// Shown on demand.
    public var detail: String
    public var state: TaskState
    public var blockedBy: [Int]
    public var related: [Int]
    /// Notes (`n1`, `n2`, …) that this task references or fulfills.
    public var notes: [Int]
    /// `[a-z0-9-]{1,24}`, at most 8, sorted.
    public var tags: [String]
    /// Explicit acceptance criteria checklist for this task.
    public var acceptance: [String]
    /// Optional verification command, proof/artifact path, and/or recorded outcome.
    public var proof: TaskProof?
    /// When it was made and last done, in seconds since 1970; nil in records from before ADR-0141.
    public var made: Int?
    public var closed: Int?
    /// When it last went in progress, and when it was then done, in milliseconds since 1970: its cost is what the session recorded
    /// between them (roadmap 0239). Nil when it never went in progress, in records from before it, and once it is open again.
    public var started: Int?
    public var finished: Int?

    public init(
        id: Int,
        title: String,
        detail: String,
        state: TaskState,
        blockedBy: [Int],
        related: [Int],
        notes: [Int] = [],
        tags: [String] = [],
        acceptance: [String] = [],
        proof: TaskProof? = nil,
        // @dl:accept -- a memberwise initialiser or a field table reads like any other of its kind; the fields are the data
        made: Int? = nil,
        closed: Int? = nil,
        started: Int? = nil,
        finished: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.state = state
        self.blockedBy = blockedBy
        self.related = related
        self.notes = notes
        self.tags = tags
        self.acceptance = acceptance
        self.proof = proof
        self.made = made
        self.closed = closed
        self.started = started
        self.finished = finished
    }

    /// How the task is named: `t5`.
    public var name: String { "t\(id)" }
}
