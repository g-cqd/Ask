/// A task to add, as asked.
public struct TaskDraft: Sendable, Equatable {
    public var title: String
    public var detail: String
    public var state: TaskState
    public var tags: [String]
    public var blockedBy: [ListRef]
    public var related: [ListRef]
    public var notes: [ListRef]
    public var acceptance: [String]
    public var proof: TaskProof?

    // @dl:disable near-clone -- memberwise initialiser assigns stored properties directly
    public init(
        title: String,
        detail: String = "",
        state: TaskState = .open,
        // @dl:accept -- a memberwise initialiser or a field table reads like any other of its kind; the fields are the data
        tags: [String] = [],
        blockedBy: [ListRef] = [],
        related: [ListRef] = [],
        notes: [ListRef] = [],
        acceptance: [String] = [],
        proof: TaskProof? = nil
    ) {
        self.title = title
        self.detail = detail
        self.state = state
        self.tags = tags
        self.blockedBy = blockedBy
        self.related = related
        self.notes = notes
        self.acceptance = acceptance
        self.proof = proof
    }
    // @dl:enable near-clone
}
