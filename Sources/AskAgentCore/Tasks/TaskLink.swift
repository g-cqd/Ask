/// How one task names another task or note (ADR-0140).
public enum TaskLink: String, Codable, Sendable {
    /// It waits on the other task; blocked while the other is not done.
    case blockedBy
    /// A loose link to another task, with no effect on either's state.
    case related
    /// A link to a note (`n1`, `n2`, …) in the session's notes list.
    case note
}
