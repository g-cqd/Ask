public import Foundation

/// A `read` of the notes or ideas (ADR-0141, 4p-bSOTA umbrella), in the shape of the tasks' read.
public struct IdeaQuery: Sendable, Equatable {
    public enum View: String, Sendable, CaseIterable {
        // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their reads, inputs, tools and records share a shape over different fields
        case new, open, all, summary
    }

    public var view: View
    public var ids: [ListRef]
    /// Words that must all appear in a note's text or tags.
    public var text: String?
    public var limit: Int
    /// Optional author filter (`.person` for notes, `.agent` for ideas, `nil` for all entries).
    public var author: NoteAuthor?

    public init(
        view: View = .open,
        ids: [ListRef] = [],
        text: String? = nil,
        limit: Int = ListLimits.defaultReadLimit,
        author: NoteAuthor? = nil
    ) {
        self.view = view
        self.ids = ids
        self.text = text
        self.limit = limit
        self.author = author
    }

    public func answer(_ list: IdeaList, in zone: TimeZone = .current) throws(ListPlanError) -> String {
        guard (1 ... ListLimits.readLimit).contains(limit) else {
            throw TaskQuery.refusal("limit is 1 to \(ListLimits.readLimit).")
        }
        if let text, text.count > ListLimits.textLength { throw TaskQuery.refusal("text has at most 80 characters.") }
        let noun = author == .agent ? "idea" : "note"
        guard !list.ideas.isEmpty else { return "No \(noun)s yet." }
        var chosen = try select(list)
        if let text { chosen = ListSearch.rank(chosen, words: text) { [$0.text, $0.tags.joined(separator: " ")] } }
        if view == .summary {
            return "\(chosen.count) \(noun)s: "
                + IdeaState.allCases.map { state in "\(chosen.count { $0.state == state }) \(state.rawValue)" }
                .joined(separator: ", ")
        }
        guard !chosen.isEmpty else { return "No \(noun) matches." }
        let shown = chosen.prefix(limit)
        let full = !ids.isEmpty
        var lines = shown.map { full ? list.whole($0, in: zone) : list.line($0, in: zone) }
        if chosen.count > shown.count {
            lines.append("(\(chosen.count - shown.count) more; raise limit, or narrow the read.)")
        }
        let unread = chosen.count { $0.state == .new }
        return (unread > 0 && ids.isEmpty && author != .agent ? "\(unread) new.\n" : "")
            + lines.joined(separator: full ? "\n\n" : "\n")
    }

    private func select(_ list: IdeaList) throws(ListPlanError) -> [Idea] {
        guard !ids.isEmpty else {
            return list.ideas.filter { idea in
                if let author, idea.author != author { return false }
                return switch view {
                    case .new: idea.state == .new
                    case .open: idea.state.isOpen
                    case .all, .summary: true
                }
            }
        }
        let wanted = try ListRef.expand(ids, adds: nil) { TaskQuery.refusal($0) }
        if let missing = wanted.first(where: { list.idea($0) == nil }) {
            throw TaskQuery.refusal("there is no note n\(missing).")
        }
        return list.ideas.filter { Set(wanted).contains($0.id) }
    }
}
