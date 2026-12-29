/// One change to the notes, as it is kept (ADR-0140, ADR-0141).
public enum IdeaChange: Equatable, Sendable {
    case add(Idea)
    case edit(id: Int, text: String, at: Int)
    case state(id: Int, IdeaState)
    /// The note became or references task `task` (ADR-0141).
    case link(id: Int, task: Int)
    /// Removes task `task` reference from note `id`.
    case unlink(id: Int, task: Int)
    /// Links note `id` to another note `target`.
    case linkNote(id: Int, target: Int)
    /// Unlinks note `id` from note `target`.
    case unlinkNote(id: Int, target: Int)
    /// Sets structured tags on note/idea `id`.
    case tags(id: Int, [String])
    /// Removes note `id`.
    case remove(id: Int)
    /// A call's changes, kept or lost together; never nested.
    indirect case batch([IdeaChange])
}
