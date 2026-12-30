/// Who authored an entry in ``IdeaList``: the person's verbatim notes remain strictly immutable to the model,
/// whereas agent-authored ideas (`list: "ideas"`) can be created, tagged, edited, and removed by the model.
public enum NoteAuthor: String, Codable, Sendable, Equatable {
    case person
    case agent
}
