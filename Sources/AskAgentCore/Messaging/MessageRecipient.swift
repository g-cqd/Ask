/// Another run a model can write to (ADR-0172).
public struct MessageRecipient: Sendable, Equatable {
    public enum Kind: String, Sendable { case main, thread, subagent }

    /// `main`, or a thread's id.
    public let id: String
    /// What it is called where it is shown, when it has a name besides its id.
    public let title: String?
    public let kind: Kind
    /// Running, done, stopped… as its lane shows it.
    public let state: String
    /// The run it was started from: `main` or a thread's id; nil for main.
    public let parent: String?
    /// The request that started it; nil for main.
    public let startedWith: String?

    public init(id: String, title: String?, kind: Kind, state: String, parent: String?, startedWith: String?) {
        self.id = id
        self.title = title
        self.kind = kind
        self.state = state
        self.parent = parent
        self.startedWith = startedWith
    }
}
