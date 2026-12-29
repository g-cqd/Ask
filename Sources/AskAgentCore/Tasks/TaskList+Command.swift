internal import Foundation

/// `/tasks` (ADR-0140, 4p-bSOTA umbrella): what the person reads and acts on in the task list.
extension TaskList {
    /// Parsed interactive `/tasks` command.
    public enum Command: Equatable, Sendable {
        case list(all: Bool)
        case ready
        case search(String)
        case show(Int)
        case link(task: Int, note: Int)
        case unlink(task: Int, note: Int)
        case verify(Int)
        case usage
    }

    public static let commandUsage =
        "Usage: /tasks, /tasks all, /tasks ready, /tasks search TEXT, /tasks t3, /tasks link t3 n1, /tasks unlink t3 n1, or /tasks verify t3."

    /// Parses `/tasks ARGUMENTS`.
    public static func parse(arguments: String) -> Command {
        let trimmed = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .list(all: false) }
        let parts = trimmed.split(maxSplits: 2, whereSeparator: \.isWhitespace).map(String.init)
        switch parts[0].lowercased() {
            case "all" where parts.count == 1:
                return .list(all: true)
            case "ready" where parts.count == 1:
                return .ready
            case "search" where parts.count >= 2:
                let query = trimmed.dropFirst("search".count).trimmingCharacters(in: .whitespacesAndNewlines)
                return query.isEmpty ? .usage : .search(query)
            case "verify" where parts.count == 2:
                guard let id = taskID(parts[1]) else { return .usage }
                return .verify(id)
            case "link" where parts.count == 3:
                guard let t = taskID(parts[1]), let n = IdeaList.noteID(parts[2]) else { return .usage }
                return .link(task: t, note: n)
            case "unlink" where parts.count == 3:
                guard let t = taskID(parts[1]), let n = IdeaList.noteID(parts[2]) else { return .usage }
                return .unlink(task: t, note: n)
            default:
                guard parts.count == 1, let id = taskID(parts[0]) else { return .usage }
                return .show(id)
        }
    }

    /// Parses a task id such as `t3` or `3`.
    public static func taskID(_ token: String) -> Int? {
        let raw = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let digits = raw.hasPrefix("t") ? String(raw.dropFirst()) : raw
        guard let id = Int(digits), id > 0 else { return nil }
        return id
    }

    /// The answer to read-only `/tasks ARGUMENTS`: open, `all`, `ready`, `search TEXT`, or one task `t3`.
    public func answer(to arguments: String, spent: (SessionTask) -> String? = { _ in nil }) -> String {
        switch Self.parse(arguments: arguments) {
            case .list(let all):
                return listing(all: all, spent: spent)
            case .ready:
                return (try? TaskQuery(view: .ready).answer(self)) ?? "No tasks yet."
            case .search(let query):
                return (try? TaskQuery(view: .all, text: query).answer(self)) ?? "No task matches."
            case .show(let id):
                guard let shown = showing(id) else { return "There is no task t\(id)." }
                return task(id).flatMap(spent).map { shown + "\nspent " + $0 } ?? shown
            case .link, .unlink, .verify, .usage:
                return Self.commandUsage
        }
    }
}
