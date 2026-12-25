public import AskCore
internal import TerminalKitText

/// The conversation as the screen shows it. Independent of the agent: the composition root translates agent
/// events into these calls, so AskTUI depends on TerminalKit only (ADR-0009).
public struct Transcript: Sendable, Equatable {
    /// How a tool call ended, as far as the screen is concerned.
    public enum ToolStatus: Sendable, Equatable {
        case running
        case succeeded
        case failed(String)
        /// The person stopped the turn while it ran (roadmap 0142): orange, not a failure's red.
        case interrupted
    }

    /// One thing in the conversation.
    public enum Item: Sendable, Equatable {
        case user(String)
        case assistant(String)
        /// A tool call. `output` is what it returned, shown when the block is unfolded.
        case tool(name: String, summary: String, status: ToolStatus, output: String, fullInput: String = "")
        /// What the model reasoned before answering, kept so it can be opened (ADR-0046: `ui.thinking`).
        case thinking(String)
        case notice(String, isError: Bool)
        /// A message sent while a turn runs, waiting for the model to take it (steering or a follow-up): drawn dim, with a spinner and no
        /// background, and replaced by the user's message once it is accepted (roadmap 0129).
        case queued(String)
        /// A completed background job, with status metadata drawn at the right edge.
        case jobEnded(label: String, status: ToolStatus, lines: Int)
        /// A block that left the screen past `ui.historyLimit` (note n29): nothing of it is kept here.
        case trimmed
    }

    public internal(set) var items: [Item] = []
    /// Bumped whenever an item changes, so layouts can cache each item's wrapped lines.
    public internal(set) var revisions: [Int] = []
    /// The rows of the Markdown messages' blocks, kept between layouts (roadmap 0152); shared by copies, equal to any other.
    let markdownRows = MarkdownRowCache()
    private var nextRevision = 0
    var progress = ProgressClocks()
    var history = HistoryTrim()  // `ui.historyLimit` (note n29): the blocks kept, and those let go.
    var toolBlocks: [String: Int] = [:]
    var commandBlocks: Set<Int> = []  // The tool blocks whose input is a command, which heads the block (roadmap 0080).
    var summaryBlocks: Set<Int> = []  // A compaction's and other summaries ask wrote: see Transcript+Summary.swift.
    var asideBlocks: Set<Int> = []  // `/btw` asides (roadmap 0194): open, in their own colour, not in the run.
    var personCommandBlocks: Set<Int> = []  // The person's own `!` commands (note n56): open from the start.
    /// Where threads started (roadmap 0195): each such block's thread, which a click on it opens.
    var forkBlocks: [Int: String] = [:]
    /// The block that holds the latest choice's summary, which the next one replaces while it is still the last (note n28).
    var choiceSummaryAt: Int?
    /// Whether a running block's header shimmers (`ui.shimmer`, roadmap 0171).
    public var shimmer = true
    /// The blocks still going when the person stopped the turn (roadmap 0142), drawn on the interruption tint.
    var interrupted: Set<Int> = []
    var jobBlocks: [String: Int] = [:]
    /// How many occurrences each edit block's tool reported replacing (roadmap 0078), drawn where a read counts its lines.
    var replacements: [Int: Int] = [:]
    /// The pictures each tool block's tool returned, by item (roadmap 0208).
    var toolImages: [Int: [ToolImage]] = [:]
    /// Where each block's pictures are placed as pixels, once the terminal draws them; a nil one has its line only.
    var imagePlacements: [Int: [ImagePlacement?]] = [:]
    /// The file each file tool's call names (roadmap 0152), whose language colours the file's text in its block.
    var toolPaths: [Int: String] = [:]
    /// The colours and links each tool block's output asked for with its escapes (note n30), by its kept output's hard line.
    var outputSpans: [Int: [[OutputEscapes.Span]]] = [:]
    var completedJobs: Set<String> = []
    /// Which tool blocks the user opened or closed, over the default for the kind (TerminalKit roadmap 0018).
    var folds = FoldStore<Int>()
    /// Whether a tool block with output starts folded, unless the user chose (ADR-0046: `ui.tools`).
    public internal(set) var toolsFoldedByDefault = true
    /// Whether a thinking block starts folded, unless the user chose.
    public internal(set) var thinkingFoldedByDefault = true
    /// Which long code blocks the user opened or closed, over ``codeFoldedByDefault``.
    var codeFolds = FoldStore<CodeBlockID>()
    /// Whether a long code block starts folded, unless the user chose (`ui.code`).
    public internal(set) var codeFoldedByDefault = true
    /// A code block with more lines than this can fold (ADR-0046: `ui.codeFoldLines`, never more than half the screen).
    public internal(set) var codeFoldLines = 20
    /// Output longer than either folds its middle (0078: `ui.fold.outputLines`, `ui.fold.outputBytes`).
    public internal(set) var outputFoldLines = 200
    public internal(set) var outputFoldBytes = 32 * 1024
    /// Whether messages are drawn as Markdown (0065: `ui.markdown`); the words a message may hold as a token (0185, 0186).
    public internal(set) var markdown = false
    public internal(set) var tokenNames: Set<String> = []
    /// Whether fenced code in Markdown is coloured by its language (roadmap 0152: `ui.highlight`).
    public internal(set) var highlight = false
    /// Which spinner style is used for progress indicators in live blocks.
    public var spinnerStyle: SpinnerStyle = .line
    /// Whether a command's limits are written in the locale's units or as a clock (`ui.localizedDurations`).
    public var localizedDurations = true
    /// When a command's timeout is written (`ui.timeout`, roadmap 0126).
    public var timeoutDisplay = TimeoutDisplay.auto
    /// The word in front of a command's timeout (`ui.timeoutLabel`).
    public var timeoutLabel = "timeout"
    /// The home folder that a tool's path is written without (roadmap 0128).
    public var home: String?
    /// The most lines of one tool's output kept; the rest is said, not stored, so one huge output cannot slow every frame.
    static let outputLineLimit = 400

    /// An empty transcript.
    public init() {}

    /// An empty transcript whose revisions cannot equal another transcript's, so a layout cache never mistakes one for the other.
    init(revisionBase: Int) { nextRevision = revisionBase }

    public mutating func addUser(_ text: String) { append(.user(text)) }

    /// Appends streamed reasoning, continuing the current thinking block when it is the last item.
    public mutating func addThinkingText(_ text: String) { stream(text, as: Item.thinking) }

    /// Appends streamed assistant text, continuing the current assistant item when it is the last one.
    public mutating func addAssistantText(_ text: String) { stream(text, as: Item.assistant) }

    /// Continues the last item when it is of the kind `make` makes, or starts one.
    /// Streams `text` into the block being written. Messages queued meanwhile wait below it and do not cut it in two (owner,
    /// 2026-11-26): the reply goes on in its block, above them.
    private mutating func stream(_ text: String, as make: (String) -> Item) {
        let last = items.lastIndex { if case .queued = $0 { false } else { true } }
        switch (last.map { items[$0] }, make("")) {
            case (.thinking(let existing)?, .thinking) where last.flatMap({ progress[$0]?.ended }) == nil,
                (.assistant(let existing)?, .assistant):
                guard let last else { return }
                if last == items.count - 1 {
                    replaceLast(make(existing + text))
                } else {
                    replace(at: last, with: make(existing + text))
                }
            default: append(make(text))
        }
    }

    public mutating func startTool(
        name: String,
        summary: String,
        at now: ContinuousClock.Instant = .now,
        id: String? = nil,
        fullInput: String = "",
        command: ToolCommand? = nil,
        path: String? = nil
    ) {
        let summary =
            command.map { $0.parameters(localized: localizedDurations, display: timeoutDisplay, label: timeoutLabel) }
            ?? HomePath.abbreviate(summary, home: home)
        append(.tool(name: name, summary: summary, status: .running, output: "", fullInput: fullInput))
        progress[items.count - 1] = BlockProgress(at: now, spinner: spinnerStyle)
        if command != nil { commandBlocks.insert(items.count - 1) }
        if let path { toolPaths[items.count - 1] = path }
        if let id { toolBlocks[id] = items.count - 1 }
    }

    /// Ends the most recent running tool, keeping what it returned.
    public mutating func finishTool(
        _ status: ToolStatus,
        output: String = "",
        at now: ContinuousClock.Instant = .now,
        id: String? = nil,
        backgroundJob: String? = nil,
        replacements: Int? = nil,
        images: [ToolImage] = []
    ) {
        guard
            let index = id.flatMap({ toolBlocks[$0] }) ?? (id == nil ? latestForegroundTool : nil),
            case .tool(let name, let summary, _, _, let input) = items[index]
        else { return }
        finishProgress(at: index, now: now)
        // A tool the person interrupted stays orange whatever it returned, unless it finished its work.
        let status = interrupted.contains(index) && status != .succeeded ? .interrupted : status
        let cleaned = TranscriptDisplayDeduplication.sanitize(
            toolName: name,
            summary: summary,
            status: status,
            input: input,
            keptOutput: keep(output, at: index)
        )
        items[index] = .tool(
            name: name,
            summary: cleaned.updatedSummary ?? summary,
            status: status,
            output: cleaned.output,
            fullInput: input
        )
        self.replacements[index] = replacements
        toolImages[index] = images.isEmpty ? nil : images
        revisions[index] = bump()
        if let backgroundJob { jobBlocks[backgroundJob] = index }
    }

    /// Whether reasoning says anything: a block of white space, or nothing at all, does not (roadmap 0081).
    static func saysSomething(_ text: String) -> Bool { text.contains { !$0.isWhitespace } }

    // MARK: - Folding

    /// Whether the item at `index` can fold: a tool that returned something, or reasoning that says something.
    public func isFoldable(_ index: Int) -> Bool {
        guard items.indices.contains(index) else { return false }
        switch items[index] {
            case .tool(_, _, _, let output, let input): return !output.isEmpty || !input.isEmpty
            case .thinking(let text): return Self.saysSomething(text)
            default: return false
        }
    }

    /// Whether blocks of the item's kind start folded: tools and thinking apart, and a summary ask wrote always (owner, 2026-11-02).
    private func foldsByDefault(_ index: Int) -> Bool {
        if case .thinking = items[index] { return thinkingFoldedByDefault }
        if asideBlocks.contains(index) || personCommandBlocks.contains(index) { return false }
        if summaryBlocks.contains(index) { return true }
        // A picture shows at once (the owner, 2026-11-06), so its block starts open; a click folds it to one line.
        if toolImages[index]?.isEmpty == false { return false }
        return toolsFoldedByDefault
    }

    /// Whether the item is folded to its placeholder. Only a foldable item ever is.
    public func isFolded(_ index: Int) -> Bool {
        isFoldable(index) && folds.isFolded(index, default: foldsByDefault(index))
    }

    /// Flips one block and says which way it went, or nil if it cannot fold.
    @discardableResult
    public mutating func toggleFold(_ index: Int) -> Bool? {
        guard isFoldable(index) else { return nil }
        let folded = folds.toggle(index, default: foldsByDefault(index))
        revisions[index] = bump()
        return folded
    }

    public mutating func addNotice(_ text: String, isError: Bool) { append(.notice(text, isError: isError)) }

    mutating func append(_ item: Item) {
        finishThinking()
        items.append(item)
        if case .thinking = item { progress[items.count - 1] = BlockProgress(at: .now, spinner: spinnerStyle) }
        revisions.append(bump())
        trimHistory()
    }

    private mutating func replaceLast(_ item: Item) {
        items[items.count - 1] = item
        revisions[revisions.count - 1] = bump()
    }

    mutating func bump() -> Int {
        nextRevision += 1
        return nextRevision
    }
}
