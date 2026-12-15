internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation
internal import Synchronization
internal import System

/// Runs prompts through the agent loop, recording them in one session.
///
/// The loop and the session are made on the first prompt, not at launch (building the loop measured about 1.2 ms of cold start).
///
/// Configuration is read again before every prompt (ADR-0031): a valid change applies and is reported, an invalid one is reported once.
final class AgentConversation: Conversation {
    /// Where settings are read from; `/model` replaces it with one carrying the run's selection.
    let sourceState: Mutex<ConfigurationSource>
    var source: ConfigurationSource { sourceState.withLock { $0 } }
    let makeLoop: @Sendable (RunSettings, LoopHooks) throws -> AgentLoop
    /// The sandbox the model narrowed this conversation to (it outlives loop rebuilds, not /new or /resume); its tasks and notes.
    let narrowing = SessionNarrowing(), lists = SessionTasks()
    /// Reply-path metadata is cached per conversation, never shared across policies or projects.
    let replyPaths = ReplyPathExistence()
    /// What the person's `!` commands printed since their last message, which goes with the next one (note n56).
    let shellReports = Mutex<[String]>([])
    /// The sessions whose naming from their first request was tried already (note n60), so a turn does not ask again.
    let namingTried = Mutex<Set<String>>([]), namer = Mutex<(@Sendable (String) async -> String?)?>(nil)
    /// Approval questions waiting for an answer, the grants for this session, and where to ask (roadmap 0019).
    let approvals = Mutex(Approvals())
    let directory: SessionDirectory
    let current: Mutex<Current>
    let session = Mutex<SessionRecorder?>(nil)
    /// The file the next new session will be, named ahead so its colour holds from launch (roadmap 0164).
    let plannedSession = Mutex<String?>(nil)
    /// Launch consent is consumed once, not reused to authorize an account replacement later in this process.
    let destinationSelected = Mutex(false)
    /// Keeps the Mac awake while a turn or a job runs (`keepAwake`, roadmap 0090).
    let keepAwake: KeepAwake
    let usage = Mutex(UsageTotals())
    let promptInput = Mutex<PromptQueue?>(nil)
    /// Whether the user was told about project skills waiting for trust: once, on the first prompt.
    let skillNoticeGiven = Mutex(false), skillTrust = SessionSkills()
    /// Jobs outlive turns, not a reload: `/reload` refuses while any run, or stops them when told to.
    let jobs: JobTable
    /// The MCP servers, which outlive the loop and follow the configuration (ADR-0099).
    let mcp: MCPHub
    /// The questions a command asked the person (a code, a key), waiting for an answer.
    let inputs = InputBroker()
    /// The build that is running (watching its install path across reloads), and the private staged build a successful `/reload`
    /// chose, which ``reExecute()`` starts.
    let startup: BinaryIdentity?
    let reloadTarget = Mutex<(stagedPath: String, watchedPath: String)?>(nil)
    /// Where a settings change made during a turn is offered to it, for its next request (roadmap 0113).
    let handover = LoopHandover()
    /// The threads `/thread` started (roadmap 0194), and the jobs they are listed beside.
    let threads = ThreadTable()
    /// The goal `/goal` sets (roadmap 0227), and `/loop`'s prompts with the task that sends them (0228).
    let goal = GoalState(), recurring = RecurringDriver()
    /// The status bar's git segment (roadmap 0186).
    let gitStatus = CoalescedRefresh()
    /// The `#` picker's pull requests and issues, and the branch's pull request (roadmap 0186).
    let forge = ForgeListing()
    /// The thread whose lane the screen shows, for `/reload` to show it again (roadmap 0195).
    let focusedThread = Mutex<String?>(nil)
    /// Brokerless XNU peer mesh state (`<stateRoot>/peers`) for inter-session discovery and messaging.
    let peers: PeerInbox

    /// The settings in force, the loop built from them, and the last reload error shown.
    struct Current {
        var settings: RunSettings
        var loop: AgentLoop?
        /// Threads' loop when `threads.model` names another model (roadmap 0195); dropped with `loop`.
        var threadLoop: AgentLoop?
        /// Subagents' loops and resolved models, by definition and parent model (roadmap 0063); dropped with `loop`.
        var subagentLoops: [String: (loop: AgentLoop, model: ResolvedModel)] = [:]
        var shownError: String?
        /// A turn is running (roadmap 0127): a change made during it is offered to it (roadmap 0113).
        var turnRunning = false
        /// What waits for the running turn's end (roadmap 0113).
        var turnEndWaiters: [CheckedContinuation<Void, Never>] = []
    }

    /// - Parameters:
    ///   - directory: where a new session is created on the first prompt.
    ///   - resumed: a session already open, which prompts continue instead.
    ///   - settings: what the run starts with.
    ///   - source: where the settings come from, read again before each prompt, all or nothing.
    ///   - jobs: the jobs `/reload` must not orphan.
    ///   - mcp: the MCP servers, started with the settings and kept across loop rebuilds.
    ///   - grants: what the person allowed for the session before a reload (roadmap 0159).
    ///   - reloadedSource: the executable path `/reload` watches across private-staged reloads (HIGH-10).
    ///   - makeLoop: builds the loop for some settings, on the first prompt and after a change.
    init(
        directory: SessionDirectory,
        resumed: SessionRecorder? = nil,
        settings: RunSettings,
        source: ConfigurationSource,
        jobs: JobTable,
        mcp: MCPHub,
        grants: SessionGrants? = nil,
        reloadedSource: String? = nil,
        makeLoop: @escaping @Sendable (RunSettings, LoopHooks) throws -> AgentLoop
    ) {
        let running = BinaryIdentity.running()
        startup =
            if let running, let reloadedSource {
                BinaryIdentity.watching(reloadedSource, running: running)
            } else {
                running
            }
        sourceState = Mutex(source)
        self.jobs = jobs
        self.mcp = mcp
        self.makeLoop = makeLoop
        self.directory = directory
        let stateRoot = (directory.outputPath as NSString).deletingLastPathComponent
        let rootDir = (stateRoot as NSString).deletingLastPathComponent
        peers = PeerInbox(
            stateRoot: stateRoot.hasSuffix("/output")
                ? rootDir : SessionDirectory.stateRoot(environment: LaunchEnvironment.values)
        )
        current = Mutex(Current(settings: settings))
        session.withLock { $0 = resumed }
        _ = lists.follow(resumed, scope: settings.configuration.taskScope.value)
        keepAwake = KeepAwake(
            mode: settings.configuration.keepAwake.value,
            display: settings.configuration.keepDisplayAwake.value
        )
        Self.follow(jobs, with: keepAwake)
        jobs.keepFinished = settings.configuration.jobs.value.limit
        if let grants { approvals.withLock { $0.restore(grants) } }
    }

    func enqueue(_ text: String, id: Int, followUp: Bool) { enqueue(text, images: [], id: id, followUp: followUp) }

    func enqueue(_ text: String, images: [ToolImage], id: Int, followUp: Bool) {
        // A skill asked for during a turn is expanded as at a turn's start; a skill that cannot be loaded sends the message back to the
        // input. The queue attaches @server:uri, #t3 and #i2 when the loop takes it (0067, 0186).
        let update = approvals.withLock { $0.ask }
        guard let sent = expandingSkill(text, update: update ?? { _ in }) else {
            update?(.promptRefused(id: id))
            return
        }
        promptInput.withLock { $0 }?
            .append(
                QueuedPrompt(
                    id: id,
                    text: sent,
                    delivery: followUp ? .followUp : .steering,
                    images: images.map(\.part)
                )
            )
    }

    func sendCommandToBackground() -> Bool { jobs.sendForegroundToBackground() }

    func sendCommandToBackground(inThread id: String?) -> Bool { jobs.sendForegroundToBackground(owner: id) }

    func withdraw(_ id: Int) -> Bool {
        promptInput.withLock { $0 }?.withdraw(id: id) ?? false
    }

    func start(_ prompt: String, update: @escaping @Sendable (ConversationUpdate) -> Void) -> Task<Void, Never> {
        start(prompt, images: [], update: update)
    }

    func start(_ prompt: String, images: [ToolImage], update: @escaping @Sendable (ConversationUpdate) -> Void)
        -> Task<Void, Never>
    {
        // A message typed during the turn has its @server:uri read when the loop takes it, then #t3 and #i2, as at the turn's start.
        let input = PromptQueue { [mcp, threads, self] text in
            threads.attachReports(
                await self.attachingForgeReferences(
                    lists.attachReferences(await mcp.attachResources(self.attachingShellReports(text))),
                    update: update
                )
            )
        }
        promptInput.withLock { $0 = input }
        // Approval questions during this run go to this run's screen updates.
        approvals.withLock { $0.ask = update }
        // A run a message started wakes no one (ADR-0172).
        threads.beginRun(nil, prompt: prompt)
        return Task {
            self.beginTurn()
            defer { self.endTurn(update: update) }
            update(.turnSpent(nil))
            do {
                await self.refreshSettings(update: update)
                self.noticeUntrustedSkills(update: update)
                guard let asked = self.expandingSkill(prompt, update: update) else {
                    update(.runEnded)
                    return
                }
                // After the expansion, which reads a `skill:name` at the prompt's start.
                let expanded = self.attachingNewlyTrustedSkills(asked, update: update)
                try await self.connectMCP(update: update)
                // Each @server:uri read from its server once it is connected (roadmap 0067), then #t3 and #i2 (0186).
                // A thread that ended since the last message: its answer goes with this one (roadmap 0194).
                let prompt = self.threads.attachReports(
                    await self.attachingForgeReferences(
                        lists.attachReferences(
                            await self.mcp.attachResources(self.attachingShellReports(expanded))
                        ),
                        update: update
                    )
                )
                let loop = try self.agentLoop()
                // A new session waits for how it is to be kept, when the screen is still asking (idea i1).
                if self.session.withLock({ $0 == nil }) { try await SessionKeyAccess.settled() }
                let recorder = try self.recorder(noting: update)
                self.saveHeldIdeas(update: update)
                self.nameConversation(startingWith: prompt, update: update)
                try self.current.withLock { $0.settings }.record(in: recorder)
                // What the turn cost, said when it ends, however it ends (roadmap 0239).
                let start = recorder.tree.leaf
                defer { self.showTurnSpend(in: recorder, since: start, update: update) }
                try await loop.run(prompt, images: images.map(\.part), in: recorder, input: input) {
                    self.deliver($0, to: update)
                }
            } catch AgentError.promptBlocked(let reason) {
                // A hook kept the message out (roadmap 0192): nothing was recorded; it goes back to the input with the reason.
                update(.notice(reason, isError: true))
                update(.fillDraft(prompt))
                update(.returnQueuedPrompts)
            } catch {
                self.report(error, to: update)
                update(.returnQueuedPrompts)
            }
            update(.runEnded)
            self.refreshGitStatus(update)
            self.refreshForge(update)
        }
    }
}
