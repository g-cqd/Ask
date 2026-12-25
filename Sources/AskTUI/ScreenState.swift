public import AskCore
internal import Foundation
internal import TerminalKitCodecs
internal import TerminalKitRender
internal import TerminalKitStyle
internal import TerminalKitText

/// What the interactive screen shows.
public struct ScreenState: Sendable, Equatable {
    public var transcript = Transcript()
    public var editor = PromptEditor()
    /// The pictures pasted into the input, by the number their `[image N]` token names (roadmap 0224).
    var pictures = PastedPictures()
    /// The requested input height; layout also caps it to a third of the screen (ADR-0046).
    public var promptRows = ScreenOptions().promptRows
    /// Shown at the left of the status line, such as the model.
    public var label: String
    /// The same label at shorter lengths, longest first, for a narrow status line; empty when there is only the one.
    public var labelVariants: [String] = []
    /// Whether a run is in progress: the status line says so and how to abort it.
    public var running = false
    /// Whether the conversation is being compacted, which the status bar's leading mark says (roadmap 0099).
    public var compacting = false
    /// Whether ask lost the connection and is waiting to try again (`Reconnecting...` in the status bar).
    public var reconnecting = false
    /// Whether the turn waits for MCP servers to connect (`Connecting MCP...` in the status bar, roadmap 0143).
    public var connectingMCP = false
    /// Whether ask waits for the network to come back (`Offline, waiting for the network...`, roadmap 0141).
    public var waitingForNetwork = false
    /// Live timestamped state of the active model connection (connecting, streaming, retry countdown, offline, restored).
    var connectionPhase: ConnectionPhaseState = .idle
    /// Monotonic clock snapshot sampled on progress ticks and status updates so status rendering stays pure.
    var statusNow: ContinuousClock.Instant = .now
    /// Whether the sandbox is active for this session (false if unrestricted).
    public var sandboxed = true
    /// Current animated frame index for the status line spinner.
    public var statusFrame = 0
    /// A concrete style selected once per turn, used until a tool/thinking block supplies its own clock.
    var statusSpinner: SpinnerStyle
    /// Set by a command that wants the screen closed with this reason once its run has ended.
    public var exitRequest: ScreenExit?
    /// Shown at the right of the status line, such as token usage; empty for none.
    public var detail = ""
    /// Latest measured context occupancy, distinct from session-wide spend.
    public var context = ""
    /// What the last turn cost, until the next turn (roadmap 0239).
    public var turnSpend: TurnSpend?
    /// The newest runner snapshot. Its cached preorder and counts feed every view.
    public private(set) var runnerTree = RunnerTree()
    /// The runners as the conversation listed them, a job's owner its parent.
    private var suppliedRunners: [RunnerInfo] = []
    /// Whether a thread's jobs sit under it (`ui.sidebarJobs`, `/sidebar jobs`); with every job in the Jobs section otherwise.
    var jobsInTree = true {
        didSet { runnerTree = RunnerTree(suppliedRunners, jobsUnderOwners: jobsInTree) }
    }
    /// Updating the runners rebuilds the tree once, not once per frame.
    public var runners: [RunnerInfo] {
        get { suppliedRunners }
        set {
            suppliedRunners = newValue
            runnerTree = RunnerTree(newValue, jobsUnderOwners: jobsInTree)
        }
    }
    /// Whether the runner strip is open below the input. It closes by itself when no runners remain.
    public var runnersOpen = false
    /// Only active jobs have a progress clock. Runner snapshots preserve clocks by stable id.
    var runnerProgress: [String: BlockProgress] = [:]
    /// The runner whose output the transcript shows, while one is focused; the main conversation waits inside it (roadmap 0062).
    var lane: LaneView?
    /// How many lanes were opened, so each one's transcript has revisions of its own.
    var laneSerial = 0
    /// Each thread's conversation (roadmap 0194), by its runner id, while its lane is not shown; the shown one is the lane's.
    var threads: [String: ThreadView] = [:]
    /// The model each thread works with, as its lane's status line names it (owner, 2026-11-26); main's is ``label``.
    var threadLabels: [String: [String]] = [:]
    /// Each thread's own context occupancy string (such as `24%/200k`), shown in its lane and in job lanes under it instead of main's.
    var threadContexts: [String: String] = [:]
    /// When each thread was first seen merged, and those merged long enough to leave the sidebar (`threads.mergedShownFor`).
    /// The pointer's shape the screen wants (note n13): a hand over what a click acts on.
    var pointer = PointerShape.default
    var mergedAt: [String: ContinuousClock.Instant] = [:]
    var expiredMerged: Set<String> = []
    /// When each runner last did something (note n15): a thread's last event, a job's last output as its owner reports it.
    var runnerActivity: [String: ContinuousClock.Instant] = [:]
    /// Where the open sidebar goes (`ui.sidebarLayout`).
    var sidebarLayout: SidebarLayout = .adaptive
    /// The thread whose question is shown where the person is (`threads.questions`), and when each thread last asked.
    var popped: String?
    var threadAskedAt: [String: ContinuousClock.Instant] = [:]
    /// The strip row the keys act on, by runner id, while the strip has the keys; nil while the input does.
    var stripSelection: String?
    /// Whether the runner sidebar is open: the same tree as the strip, beside the transcript when the screen is wide enough.
    var sidebarOpen = false
    /// The runners whose children are hidden in the strip.
    var collapsedRunners: Set<String> = []
    /// A question waiting for y, a or n: while it waits, those keys answer it and nothing is typed.
    public var pendingApproval: PendingApproval?
    /// The model's questions while they wait (roadmap 0117): they take the keys they use, and the input holds the note.
    public var pendingQuestions: PendingQuestions?
    /// What names this session for its colour (roadmap 0164); nil draws the status line as usual.
    var sessionIdentity: String?
    /// What the conversation is called (note n60), for the tab's title; nil before it has a name.
    var conversationName: String?
    /// The folder ask works in, as the status line says it, longest form first (`ui.statusPath`, notes n6 and n63); empty when it
    /// is off or not known.
    var statusPath: [String] = []
    /// The workspace's git state, longest form first (roadmap 0186).
    var gitStatus: [String] = []
    /// The open pull request of the workspace's branch (roadmap 0186).
    var branchPullRequest: Int?
    /// The `#123` that resolved when sent, drawn as tokens (roadmap 0186).
    var resolvedReferences: Set<String> = []
    var statusPathSide = StatusPathSide.leading
    /// Whether the terminal has focus, as it last reported (note n62); nil until it says, which counts as not focused.
    var focused: Bool?
    /// A line a running command asked for, while it waits: the keys go to ``inputAnswer`` until Enter or Esc.
    public var pendingInput: PendingInput?
    /// What is typed for ``pendingInput``; never drawn but as dots when the input is a secret.
    var inputAnswer = PromptEditor()
    /// Each command's list of choices, as the conversation last offered it, and when it was asked for.
    var choices: [String: ChoiceList] = [:]
    /// Whether details are shown, and the ones held back until `/verbose` asks for them.
    public var verbose = false
    var heldDetails: [String] = []
    /// The project's files for the `@` picker; nil until the first listing arrives (roadmap 0048).
    var files: ProjectFiles?
    /// When ``files`` arrived, so a listing that has aged is asked for again.
    var filesLoadedAt: ContinuousClock.Instant?
    /// Whether a listing was asked for and has not arrived.
    var filesLoading = false
    /// The skills for the `/` picker, as commands; nil until the first listing arrives (roadmap 0061).
    var skills: [SlashCommand]?
    /// Whether the skills were asked for. They are asked for once, when a command picker first opens, never at launch.
    var skillsRequested = false
    /// The picker for the word under the cursor: commands for a slash that starts the draft, files for an `@`; nil otherwise.
    var picker: CompletionPicker?
    /// Where the word the user closed the picker on starts. It stays closed until the cursor leaves that word.
    var pickerDismissedAt: Int?
    /// Where the transcript is scrolled to: up from the bottom, with TerminalKit's rules for moving it.
    var scroll = ScrollPosition()
    /// How many wrapped lines the transcript is scrolled up from the bottom.
    public var scrollback: Int {
        get { scroll.rowsFromEnd }
        set { scroll.rowsFromEnd = Swift.max(0, newValue) }
    }
    /// What the user has selected with the pointer, anchored in the conversation so it survives scrolling and streaming.
    /// What a click would act on under the pointer (roadmap 0172), brightened.
    var hover: Hover?
    var selection: ContentSelection<Int>?
    /// What is selected in the draft, as character offsets, while a selection in the input exists.
    var inputSelection: Range<Int>?
    /// The display row of the draft the wheel put at the top of the input, or nil while the window follows the cursor.
    var promptScroll: Int?
    /// Feedback from the last copy request. It reports routing or failure, never an unconfirmed clipboard acknowledgement.
    var clipboardNotice = ""
    /// When Ctrl+C was pressed on an empty, idle input: the status line asks for a second press, which quits while the window lasts.
    var quitArmedAt: ContinuousClock.Instant?
    /// Whether the idle mark is showing its word after a click (roadmap 0133), and which click, so an older timer cannot end a newer note.
    var sandboxNoteShown = false
    var sandboxNoteGeneration = 0
    /// When Right was last pressed on an empty input, which a second press soon after turns into "continue" (roadmap 0112).
    var rightTappedAt: ContinuousClock.Instant?
    /// When Esc/Ctrl+C was pressed while a turn was running: the status line asks for a second press to abort when confirmation is enabled.
    var abortArmedAt: ContinuousClock.Instant?
    var abortArmedAction: String?
    /// When Esc was pressed in an idle thread lane: a second press within two seconds leaves to main (or `/main` leaves at once).
    var leaveLaneArmedAt: ContinuousClock.Instant?
    /// Names the native-selection bypass while mouse reporting is enabled (ADR-0046).
    var nativeSelectionHint = ""

    /// What the input starts with, and whether the screen is tinted and ruled: from the options, which decide the look (roadmap 0074).
    public var promptPrefix = ""
    public var theme = ScreenTheme()
    public var separator = true
    /// Where the session's colour shows (`ui.sessionTint`): the status line, the input's box, both or neither.
    public var sessionTint = SessionTint.both
    /// Whether blocks are padded, and the tints they take.
    public var blocks = BlockStyle()

    /// A screen with nothing in it yet.
    public init(label: String, options: ScreenOptions = ScreenOptions()) {
        self.label = label
        statusSpinner = options.spinner.resolved()
        promptPrefix = options.prompt
        separator = options.separator
        sessionTint = options.sessionTint
        theme = ScreenTheme(
            tinted: options.tint,
            page: options.appearance == .auto
                ? (options.lightBackground ? .light : .dark)
                : options.appearance == .light ? .light : .dark,
            known: options.appearance != .auto,
            dim: options.dim
        )
        blocks = BlockStyle(padded: options.padding, theme: theme, localizedDurations: options.localizedDurations)
        blocks.home = options.home
        statusPath =
            options.workspace.map { Self.statusPathForms(of: $0, options.statusPath, home: options.home) } ?? []
        statusPathSide = options.statusPathSide
        blocks.paths = options.workspace.map { workspace in
            PathDisplay(
                workspace: PathDisplay.normalized(workspace),
                home: options.home ?? NSHomeDirectory(),
                ancestors: options.pathAncestors,
                shortens: options.shortPaths,
                exists: { _ in false }
            )
        }
    }

    /// `workspace` as `form` says it, then as its last folder, which the status line shortens it to when narrow.
    static func statusPathForms(of workspace: String, _ form: StatusPathForm, home: String?) -> [String] {
        let path = PathDisplay.normalized(workspace)
        let folder = path.split(separator: "/").last.map(String.init) ?? path
        switch form {
            case .off: return []
            case .folder: return [folder]
            case .home:
                return Array(Set([HomePath.abbreviate(path, home: home), folder])).sorted { $0.count > $1.count }
            case .full: return path == folder ? [path] : [path, folder]
        }
    }

    /// Mixes the tints again from the terminal's own colours (roadmap 0108).
    mutating func adopt(_ page: TerminalPage) {
        theme = ScreenTheme(tinted: theme.tinted, page: page, dim: theme.dim)
        blocks.theme = theme
    }
}
