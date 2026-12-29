/// One change a call to the `tasks` tool asks for (ADR-0141), before it is planned: ids as written, values as sent.
public enum TaskEdit: Sendable, Equatable {
    case add(TaskDraft)
    /// One task; at least one of title, detail, tags, acceptance, or proof.
    case edit(
        ListRef,
        title: String?,
        detail: String?,
        tags: [String]?,
        acceptance: [String]? = nil,
        proof: TaskProof? = nil
    )
    case state([ListRef], TaskState, proof: TaskProof? = nil)
    case move(ListRef, TaskPlacement)
    /// At least one of blockedBy, related, or notes.
    case link([ListRef], blockedBy: [ListRef], related: [ListRef], notes: [ListRef] = [])
    case unlink([ListRef], blockedBy: [ListRef], related: [ListRef], notes: [ListRef] = [])
    case remove([ListRef])

    /// As the call names it, for a refusal to say which change it was.
    public var operation: String {
        switch self {
            case .add: "add"
            case .edit: "edit"
            case .state: "state"
            case .move: "move"
            case .link: "link"
            case .unlink: "unlink"
            case .remove: "remove"
        }
    }
}
