internal import Foundation

/// `/notes` and `/ideas` with their `:subcommands` (roadmap 0180, 4p-bSOTA umbrella): adding, listing, showing,
/// editing, deleting, searching, linking, and promoting notes and ideas.
extension IdeaList {
    public struct Edit: Equatable, Sendable {
        public let id: Int
        /// The new text, verbatim after the id and one space; nil to start editing.
        public let text: String?

        public init(id: Int, text: String?) {
            self.id = id
            self.text = text
        }
    }

    public enum Command: Equatable, Sendable {
        case list(all: Bool, author: NoteAuthor?)
        case show(Int)
        case edit(Edit)
        case delete(Int)
        case search(String, author: NoteAuthor?)
        case add(String, author: NoteAuthor)
        case link(note: Int, task: Int)
        case unlink(note: Int, task: Int)
        case promote(Int)
        case usage
    }

    /// Parses `/notes`, `/ideas`, or their `:subcommand` forms with `arguments`.
    public static func parse(command: String = "notes", arguments: String) -> Command {
        switch command {
            case "notes:all":
                return arguments.isBlank ? .list(all: true, author: nil) : .usage
            case "ideas:all":
                return arguments.isBlank ? .list(all: true, author: .agent) : .usage
            case "notes:show":
                guard let id = noteID(arguments) else { return .usage }
                return .show(id)
            case "notes:edit":
                guard let edit = editing(arguments) else { return .usage }
                return .edit(edit)
            case "notes:delete":
                guard let id = noteID(arguments) else { return .usage }
                return .delete(id)
            case "notes:search":
                let query = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return query.isEmpty ? .usage : .search(query, author: nil)
            case "ideas:search":
                let query = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
                return query.isEmpty ? .usage : .search(query, author: .agent)
            case "notes:add":
                return arguments.isBlank ? .usage : .add(arguments, author: .person)
            case "ideas:add":
                return arguments.isBlank ? .usage : .add(arguments, author: .agent)
            case "notes:link":
                return parseLink(arguments, adding: true)
            case "notes:unlink":
                return parseLink(arguments, adding: false)
            case "notes:promote", "ideas:promote":
                guard let id = noteID(arguments) else { return .usage }
                return .promote(id)
            case "notes":
                return parseBare(arguments, author: .person, listAuthor: nil)
            case "ideas":
                return parseBare(arguments, author: .agent, listAuthor: .agent)
            default:
                return .usage
        }
    }

    private static func parseBare(_ arguments: String, author: NoteAuthor, listAuthor: NoteAuthor?) -> Command {
        let trimmed = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .list(all: false, author: listAuthor) }
        if trimmed.lowercased() == "all" { return .list(all: true, author: listAuthor) }
        if let id = noteID(trimmed) { return .show(id) }
        return .add(arguments, author: author)
    }

    private static func parseLink(_ arguments: String, adding: Bool) -> Command {
        let parts = arguments.split(whereSeparator: \.isWhitespace).map(String.init)
        guard parts.count == 2, let n = noteID(parts[0]), let t = TaskList.taskID(parts[1]) else { return .usage }
        return adding ? .link(note: n, task: t) : .unlink(note: n, task: t)
    }

    /// Note ID from a single token such as `n8` (or `i8`).
    public static func noteID(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.contains(where: \.isWhitespace),
            let first = trimmed.first, first == "n" || first == "i",
            let id = Int(trimmed.dropFirst()), id > 0
        else { return nil }
        return id
    }

    /// What `/notes:edit ARGUMENTS` edits, when the arguments start with an id such as `n3` (or `i3`).
    public static func editing(_ arguments: String) -> Edit? {
        let trimmed = arguments.drop(while: \.isWhitespace)
        let head = trimmed.prefix { !$0.isWhitespace }
        guard let first = head.first, first == "n" || first == "i", let id = Int(head.dropFirst()), id > 0 else {
            return nil
        }
        let rest = trimmed.dropFirst(head.count)
        return Edit(id: id, text: rest.isEmpty ? nil : String(rest.dropFirst()))
    }

    /// The draft that edits note `id`: the command, its id, and its text to change.
    public func draft(editing id: Int) -> String? { idea(id).map { "/notes:edit \($0.name) \($0.text)" } }
}
