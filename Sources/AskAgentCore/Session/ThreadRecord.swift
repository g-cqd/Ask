/// A fact about a thread, kept in a session as a record of its own, outside the conversation (roadmap 0195, ADR-0144). Main's session
/// says where each thread started and where it merged, so a resume rebuilds the tree; a thread's own session says whose thread it is,
/// so `/resume` does not list it as a conversation.
public struct ThreadRecord: Sendable, Equatable {
    public enum Event: String, Sendable, Equatable {
        /// It was forked: `prompt`, `parent` (a thread, or main when nil), its session `file`, and `at`, main's leaf then.
        case started
        /// It merged into its parent: its `summary`, and `at`, main's leaf then.
        case merged
        /// In the thread's own session: whose thread it is (`file`, main's session) and its `id`.
        case identity
        /// It was named `title`, by the on-device model or with `/rename`.
        case renamed
        /// It works with `model` from here, as `/model` in its lane chose it; no `model` takes its own away (owner, 2026-11-27).
        case model
        /// It works with `thinking` from here, as `/thinking` in its lane chose it; nil when reset to the conversation's.
        case thinking
    }

    public var event: Event
    public var id: String
    public var parent: String?
    public var prompt: String?
    public var file: String?
    public var at: EntryID?
    public var summary: String?
    public var title: String?
    /// On a start: that it is a subagent (roadmap 0063), and the definition it runs as; empty for none. Nil for a thread.
    public var subagent: String?
    /// On a ``Event/model``: the word `/model` was given, such as `claude-opus-5-5` or `codex/gpt-6`; nil when it was reset.
    public var model: String?
    /// On a ``Event/thinking``: the effort's raw value (`low`, `medium`, `high`, `xhigh`, `max`, `none`, `default`); nil when reset.
    public var thinking: String?

    /// The id a ``Event/renamed`` record names the conversation itself by (note n60), which no thread has: threads are `thread-N`.
    public static let conversation = "conversation"

    public init(_ event: Event, id: String) {
        self.event = event
        self.id = id
    }

    /// `id` was forked from `parent` (main when nil), working on `prompt` in the session at `file`, at the leaf `at` of where it came from.
    public static func started(_ id: String, parent: String?, prompt: String, file: String, at: EntryID?)
        -> ThreadRecord
    {
        var record = ThreadRecord(.started, id: id)
        record.parent = parent
        record.prompt = prompt
        record.file = file
        record.at = at
        return record
    }

    /// `id` merged with `summary`, at the leaf `at` of the conversation it merged into.
    public static func merged(_ id: String, summary: String, at: EntryID?) -> ThreadRecord {
        var record = ThreadRecord(.merged, id: id)
        record.summary = summary
        record.at = at
        return record
    }

    /// `id` is now called `title`.
    public static func renamed(_ id: String, to title: String) -> ThreadRecord {
        var record = ThreadRecord(.renamed, id: id)
        record.title = title
        return record
    }

    /// `id` works with `model` from here; nil for back to `threads.model`, else the conversation's.
    public static func model(_ id: String, _ model: String?) -> ThreadRecord {
        var record = ThreadRecord(.model, id: id)
        record.model = model
        return record
    }

    /// `id` works with `thinking` from here; nil for back to the conversation's.
    public static func thinking(_ id: String, _ thinking: String?) -> ThreadRecord {
        var record = ThreadRecord(.thinking, id: id)
        record.thinking = thinking
        return record
    }

    /// In thread `id`'s own session: the main session at `file` is whose it is.
    public static func identity(_ id: String, of file: String) -> ThreadRecord {
        var record = ThreadRecord(.identity, id: id)
        record.file = file
        return record
    }
}
