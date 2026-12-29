/// The `threads` section of a configuration file (roadmap 0195): how many threads may work at once, how deep they nest, and how they
/// are named.
public struct ThreadsSection: Sendable, Equatable, CustomStringConvertible, LayeredSection {
    /// How a thread is named.
    public enum Names: String, Sendable, Equatable, CaseIterable {
        /// By Apple's on-device model, from its task, where it is available; `thread-N` elsewhere.
        case onDevice
        /// `thread-N`.
        case numbered
        /// By a provider's model (`threads.namesModel`, else the conversation's own), from its task.
        case model
    }

    /// `threads.max`: how many threads may work at once; `/thread` past it is refused.
    public var max: Int?
    /// `threads.depth`: how deep threads may nest; `/thread` in a thread that deep is refused.
    public var depth: Int?
    /// `threads.names`: how a thread is named.
    public var names: Names?
    /// `threads.mergedShownFor`: how long a merged thread stays in the sidebar, as written (`"30m"`, `"2h"`, `"1d"`, `"always"`).
    public var mergedShownFor: String?
    /// `threads.questions`: where a thread's question appears while the person is elsewhere, as written.
    public var questions: String?
    /// `threads.questionsAfter`: how long `after` waits, as written (`"30s"`, `"2m"`).
    public var questionsAfter: String?
    /// `threads.namesModel`: the model `names` `"model"` asks, as `/model` takes it (`"provider/model"` or a model); nil for the conversation's.
    public var namesModel: String?
    /// `threads.summaryInstructions`: what a thread's merge asks for beside the standard summary instruction.
    public var summaryInstructions: String?
    /// `threads.model`: the model threads work with, as `/model` reads its word; nil for the conversation's.
    public var model: String?
    /// `threads.wakeOnMessage`: whether a message from a woken run wakes an idle thread, subagent, parent, child or main in this
    /// conversation; `true` by default.
    public var wakeOnMessage: Bool?
    /// `threads.acceptPeerMessages`: whether incoming inter-session messages from any other local verified `ask` process are
    /// accepted automatically across workspace/sandbox boundaries; `false` by default, user config file only.
    public var acceptPeerMessages: Bool?

    /// Where a thread's question appears while the person is elsewhere (note n19).
    public enum Questions: Sendable, Equatable {
        case focus
        case after(Duration)
        case lane
    }

    public static let noLimit = -1
    public static let defaultMax = Int.max
    public static let defaultDepth = Int.max

    public init(max: Int? = nil, depth: Int? = nil, names: Names? = nil) {
        self.max = max
        self.depth = depth
        self.names = names
    }

    /// The keys, in the order they are shown.
    public static let keys = settings.all.map(\.name)

    public var atOnce: Int {
        guard let max, max != Self.noLimit else { return Self.defaultMax }
        return max
    }
    public var nesting: Int {
        guard let depth, depth != Self.noLimit else { return Self.defaultDepth }
        return depth
    }
    public var naming: Names { names ?? .onDevice }
    /// What the merge asks beyond its standard instruction; nil when nothing is written.
    public var summaryAddition: String? { Self.written(summaryInstructions) }
    /// The model threads work with and write their summaries with; nil for the conversation's own.
    public var threadModel: String? { Self.written(model) }
    /// Whether a message from a woken run wakes an idle thread, subagent, parent, child or main in this conversation.
    public var wakesOnMessage: Bool { wakeOnMessage ?? true }
    /// Whether incoming inter-session messages from any verified local `ask` process are auto-accepted across boundaries.
    public var acceptsPeerMessages: Bool { acceptPeerMessages ?? false }

    /// The model that names threads under `names` `"model"`; nil for the conversation's own.
    public var namingModel: String? { Self.written(namesModel) }

    /// `text` without the white space around it; nil when nothing is left.
    private static func written(_ text: String?) -> String? {
        let kept = (text ?? "").drop { $0.isWhitespace }.reversed().drop { $0.isWhitespace }.reversed()
        return kept.isEmpty ? nil : String(kept)
    }
    /// Where a thread's question appears.
    public var whereQuestions: Questions {
        switch questions {
            case "lane": return .lane
            case "after":
                let wait = questionsAfter.flatMap { Self.duration($0) ?? nil } ?? .seconds(30)
                return .after(wait)
            default: return .focus
        }
    }

    /// The words `threads.questions` takes.
    static let questionWords = ["focus", "after", "lane"]

    /// How long a merged thread stays listed; `nil` (always) by default unless `threads.mergedShownFor` sets a duration.
    public var mergedListing: Duration? {
        guard let written = mergedShownFor else { return nil }
        return Self.duration(written) ?? nil
    }

    /// `"30s"`, `"30m"`, `"2h"` or `"1d"` as a duration, `"always"` as nil (`.some(nil)`); nil when it is neither.
    static func duration(_ written: String) -> Duration?? {
        if written == "always" { return .some(nil) }
        let units: [Character: Int64] = ["s": 1, "m": 60, "h": 3_600, "d": 86_400]
        guard let unit = written.last.flatMap({ units[$0] }), let count = Int64(written.dropLast()), count > 0 else {
            return nil
        }
        // @dl:accept -- every section layers its keys this way; the key lists are the data
        return .some(.seconds(count * unit))
    }

    // @dl:accept -- each section layers its keys the same way; the key lists are the data
    /// The value of `key` (one of `keys`) as a file writes it, or nil when this section does not set it.
    public var description: String { Self.settings.describe(self) }
}
