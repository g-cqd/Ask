internal import Foundation

/// The model's changes to notes and agent ideas (ADR-0141, 4p-bSOTA umbrella):
/// - Person-authored notes (`author == .person`) may only have their state or links changed, NEVER edited or removed.
/// - Agent-authored ideas (`list: "ideas"`, `author == .agent`) support `add`, `edit`, `state`, `link`, `unlink`, and `remove`.
public struct IdeaPlanner {
    /// Action performed by one change entry on the notes/ideas board.
    public enum Action: Sendable, Equatable {
        case add(text: String, tags: [String])
        case edit(text: String?, tags: [String]?)
        case state(IdeaState)
        case link
        case unlink
        case remove
    }

    /// One change entry on `IdeaList` (`ideas` ids/ranges, `action`, optional `tasks` and `related` links).
    public struct Mark: Sendable, Equatable {
        public var ideas: [ListRef]
        public var action: Action
        public var tasks: [ListRef]
        public var related: [ListRef]

        public init(ideas: [ListRef], state: IdeaState, task: ListRef? = nil) {
            self.ideas = ideas
            self.action = .state(state)
            self.tasks = task.map { [$0] } ?? []
            self.related = []
        }

        public init(ideas: [ListRef], action: Action, tasks: [ListRef] = [], related: [ListRef] = []) {
            self.ideas = ideas
            self.action = action
            self.tasks = tasks
            self.related = related
        }
    }

    /// Planned cross-list note <-> task link mutation to mirror symmetrically onto the tasks board.
    public struct TaskCrossLink: Sendable, Equatable {
        public let note: Int
        public let task: Int
        public let adding: Bool
    }

    struct Refusal: Error {
        let reason: String
    }

    var list: IdeaList
    let tasks: TaskList?
    let time: Int
    var changes: [IdeaChange] = []
    var added: [Int] = []
    var edited: [Int] = []
    var marked: [IdeaState: [Int]] = [:]
    var linked: [Int] = []
    var unlinked: [Int] = []
    var removed: [Int] = []
    var already: [Int] = []
    var crossLinks: [TaskCrossLink] = []
    var count = 0

    /// The change to keep (nil when everything was already so), what to answer, and cross-list links to mirror.
    public static func planWithLinks(
        _ marks: [Mark],
        on list: IdeaList,
        tasks: TaskList?,
        at time: Int = ListTime.now
    ) throws(ListPlanError) -> (change: IdeaChange?, answer: String, taskLinks: [TaskCrossLink]) {
        guard !marks.isEmpty, marks.count <= ListLimits.changesPerCall else {
            throw ListPlanError(
                index: 0,
                operation: "",
                reason: "a call holds 1 to \(ListLimits.changesPerCall) changes."
            )
        }
        var planner = IdeaPlanner(list: list, tasks: tasks, time: time)
        for (offset, mark) in marks.enumerated() {
            do {
                try planner.plan(mark)
            } catch {
                throw ListPlanError(index: offset + 1, operation: Self.opName(mark.action), reason: error.reason)
            }
        }
        let change = planner.changes.count > 1 ? IdeaChange.batch(planner.changes) : planner.changes.first
        return (change, planner.answer, planner.crossLinks)
    }

    /// Backward-compatible wrapper returning `(change, answer)`.
    public static func plan(
        _ marks: [Mark],
        on list: IdeaList,
        tasks: TaskList?
            // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their reads, inputs, tools and records share a shape over different fields
    ) throws(ListPlanError) -> (change: IdeaChange?, answer: String) {
        let planned = try planWithLinks(marks, on: list, tasks: tasks)
        return (planned.change, planned.answer)
    }

    private init(list: IdeaList, tasks: TaskList?, time: Int) {
        self.list = list
        self.tasks = tasks
        self.time = time
    }

    static func opName(_ action: Action) -> String {
        switch action {
            case .add: "add"
            case .edit: "edit"
            case .state: "mark"
            case .link: "link"
            case .unlink: "unlink"
            case .remove: "remove"
        }
    }

    private var answer: String {
        let createdOnly = added.filter { !already.contains($0) }
        let parts =
            (createdOnly.isEmpty ? [] : [ListRef.counted("added", createdOnly, prefix: "n")])
            + (edited.isEmpty ? [] : [ListRef.counted("edited", edited, prefix: "n")])
            + IdeaState.allCases.compactMap { state in
                marked[state].map { ListRef.counted(state.rawValue, $0, prefix: "n") }
            }
            + (linked.isEmpty ? [] : [ListRef.counted("linked", linked, prefix: "n")])
            + (unlinked.isEmpty ? [] : [ListRef.counted("unlinked", unlinked, prefix: "n")])
            + (removed.isEmpty ? [] : [ListRef.counted("removed", removed, prefix: "n")])
            + (already.isEmpty ? [] : [ListRef.counted("already so:", already, prefix: "n")])
        return parts.isEmpty ? "Nothing to change." : parts.joined(separator: " · ")
    }

    mutating func resolve(_ refs: [ListRef], allowRemoved: Bool = false) throws(Refusal) -> [Int] {
        let currentList = list
        let addedIDs = added
        return try resolveIDs(
            refs,
            adds: addedIDs,
            exists: { allowRemoved ? $0 < currentList.nextID : currentList.idea($0) != nil },
            missing: { "there is no note n\($0)." }
        )
    }

    mutating func resolveTasks(_ refs: [ListRef]) throws(Refusal) -> [Int] {
        let currentTasks = tasks
        return try resolveIDs(
            refs,
            adds: nil,
            exists: { currentTasks?.task($0) != nil },
            missing: { "there is no task t\($0)." }
        )
    }

    private mutating func resolveIDs(
        _ refs: [ListRef],
        adds: [Int]?,
        exists: (Int) -> Bool,
        missing: (Int) -> String
    ) throws(Refusal) -> [Int] {
        guard !refs.isEmpty else { return [] }
        let ids = try ListRef.expand(refs, adds: adds) { Refusal(reason: $0) }
        count += ids.count
        guard count <= ListLimits.idsPerCall else {
            throw Refusal(reason: "a call names at most \(ListLimits.idsPerCall) ids.")
        }
        if let bad = ids.first(where: { !exists($0) }) { throw Refusal(reason: missing(bad)) }
        var seen: Set<Int> = []
        return ids.filter { seen.insert($0).inserted }
    }
}
