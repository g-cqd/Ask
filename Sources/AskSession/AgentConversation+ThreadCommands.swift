internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Contracts
internal import Foundation

/// Commands run from a thread's lane (`/compact`, `/notes`, `/tasks`, `/btw`, `/search`): they act on that thread's own session
/// (when session-scoped) and report back in that thread's lane instead of kicking the person out to main.
extension AgentConversation {
    func threadCommand(
        _ id: String,
        name: String,
        arguments: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        Task { await runThreadCommand(id, name: name, arguments: arguments, update: update) }
    }

    @Proof(
        .realizes,
        .tla("ThreadLaneIsolation!ListIsolation"),
        note: "thread lane commands mutate and read that thread's SessionTasks and thinking state"
    )
    func runThreadCommand(
        _ id: String,
        name: String,
        arguments: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        guard let thread = threads.thread(id) else { return }
        let laneUpdate: @Sendable (ConversationUpdate) -> Void = { item in
            switch item {
                case .choices, .choicesStale, .fillDraft, .editDraft, .status:
                    update(item)
                default:
                    update(.thread(id: id, item))
            }
        }
        switch name {
            case "thinking":
                await threadThinking(id, arguments: arguments, update: update)
            case "compact":
                await compactThread(id, thread: thread, update: update, laneUpdate: laneUpdate)
            case _ where Self.isNotesOrIdeasCommand(name):
                notes(command: name, arguments: arguments, in: thread.lists, update: laneUpdate)
            case "tasks":
                await runThreadTasksCommand(
                    id,
                    arguments: arguments,
                    lists: thread.lists,
                    update: update,
                    laneUpdate: laneUpdate
                )
            case "btw":
                let rec = loadedThreadRecorder(id, update: update)
                await runAside(
                    arguments,
                    tree: { rec?.tree },
                    loop: { try await self.loopForThread(thread) },
                    statusUpdate: update,
                    replyUpdate: laneUpdate
                )
            case "sync":
                await syncThread(id, arguments: arguments, update: update, laneUpdate: laneUpdate)
            case "search":
                if let rec = loadedThreadRecorder(id, update: update) {
                    laneUpdate(.notice(await SessionSearchCommand.answer(to: arguments, session: rec), isError: false))
                }
            case "config":
                await threadConfigCommand(arguments, update: update, laneUpdate: laneUpdate)
            case "mcp":
                mcpCommand(arguments, update: laneUpdate)
            case "login":
                await login(arguments: arguments, update: laneUpdate)
            case "logout":
                await logout(arguments: arguments, update: laneUpdate)
            case "encrypt":
                await encrypt(arguments: arguments, update: laneUpdate)
            case "threads":
                showThreads(arguments, update: laneUpdate)
            case "sessions":
                sessionsCommand(arguments, update: laneUpdate)
            case "tell":
                tellCommand(arguments, update: laneUpdate)
            default:
                if await !workCommand(name, arguments: arguments, update: laneUpdate) {
                    laneUpdate(.notice("There is no command /\(name).", isError: true))
                }
        }
    }

    private func runThreadTasksCommand(
        _ id: String,
        arguments: String,
        lists: SessionTasks,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        guard let rec = loadedThreadRecorder(id, update: update) else { return }
        await runTasksCommand(arguments: arguments, in: lists, tree: rec.tree, owner: id, update: laneUpdate)
    }

    private func threadConfigCommand(
        _ arguments: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        let scope = arguments.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if scope == "user" || scope == "project" {
            await openConfigEditor(ConfigEditor.Scope(rawValue: scope) ?? .user, update: update)
        } else if scope.hasPrefix("openers") {
            openersCommand(arguments, update: laneUpdate)
        } else {
            await showConfiguration(update: update, noticeUpdate: laneUpdate)
        }
    }

    // @dl:disable near-clone -- a table of commands is data: each entry a name, a sentence and when it runs
    // @dl:disable structural-clone -- SlashCommand rows match main's command table by constructor shape
    /// The commands about threads, in the order the screen lists them.
    var threadCommands: [SlashCommand] {
        [
            // @dl:accept -- the conversation's list reads alike entry to entry because every entry is a name and a sentence
            SlashCommand(
                name: "threads",
                summary: "Pick a thread of this session, merged or not, and show its lane: /threads, or /threads NAME.",
                takesChoices: true,
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "main",
                summary: "Return to main from a thread or job lane.",
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "sessions",
                summary: "List live ask sessions on this Mac, or accept/drop held cross-workspace messages.",
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "tell",
                summary: "Send a message to another live ask session on this Mac: /tell @session TEXT.",
                takesChoices: true,
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "merge",
                summary:
                    // @dl:accept -- the command list is a table: each entry a name, a sentence and when it runs
                    "In a thread's lane, merge the thread back now, with a summary, and the threads under it: /merge.",
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "sync",
                summary:
                    "In a thread's lane, share without merging: /sync reports its work to its parent, /sync down tells it "
                    + "what happened there, /sync both.",
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "close",
                summary: "The same as /merge: a merged thread is closed, read-only.",
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "rename",
                summary: "In a thread's lane, name the thread: /rename TITLE.",
                duringTurn: .atOnce
            ),
            SlashCommand(
                name: "thread",
                summary:
                    "Start a thread beside the conversation, which it knows: /thread TEXT. Its answer comes back to main.",
                category: .model,
                duringTurn: .atOnce
            )
        ]
    }
    // @dl:enable structural-clone
    // @dl:enable near-clone

    /// The agent loop for `thread`, whether a subagent or an ordinary thread.
    func loopForThread(_ thread: ThreadTable.Thread) async throws -> AgentLoop {
        if threads.isSubagent(thread.name) {
            return try await subagentLoop(for: threads.subagentDefinition(thread.name), parentModel: thread.model).loop
        }
        return try await threadLoop(model: thread.model, thinking: thread.thinking, lists: thread.lists)
    }

    /// Forwards one agent event from a thread's loop to its lane and accumulates beside-turn token usage.
    func deliverThreadEvent(
        _ event: AgentEvent,
        thread: ThreadTable.Thread? = nil,
        update: @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        if let spent = event.usage {
            usage.withLock { $0.addBeside(spent) }
            update(.status(usage.withLock { $0.compact }))
            if let thread {
                Task { [weak self] in
                    if let ctx = await self?.threadContextUpdate(for: thread.name) {
                        laneUpdate(ctx)
                    }
                }
            }
        }
        for shown in Self.updates(for: event) { laneUpdate(shown) }
        if let thread, let threadRecorder = thread.recorder, case .toolFinished(_, "tasks", _) = event {
            sayTaskSpend(in: thread.lists, tree: threadRecorder.tree, update: laneUpdate)
        }
    }

    private func loadedThreadRecorder(
        _ id: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> SessionRecorder? {
        let loaded = ensureThreadLoaded(id)
        if !loaded.updates.isEmpty { update(.batch(loaded.updates)) }
        return loaded.recorder
    }

    /// Compacts thread `id`'s own session on its own loop, keeping main's session and transcript untouched.
    private func compactThread(
        _ id: String,
        thread: ThreadTable.Thread,
        update: @escaping @Sendable (ConversationUpdate) -> Void,
        laneUpdate: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        guard !thread.state.isActive else {
            laneUpdate(
                .notice("\(id) is still working. Let it finish, or stop it first, then /compact.", isError: true)
            )
            return
        }
        guard thread.state != .merged else {
            laneUpdate(.notice("\(id) has merged; it is read-only now.", isError: false))
            return
        }
        guard let threadRecorder = thread.recorder, !threadRecorder.tree.entries.isEmpty else {
            laneUpdate(.notice("Nothing to compact yet.", isError: false))
            return
        }
        keepAwake.turnStarted()
        defer { keepAwake.turnEnded() }
        do {
            let loop = try await loopForThread(thread)
            var compacted = false
            try await loop.compactNow(in: threadRecorder) { event in
                if case .compacted = event { compacted = true }
                self.deliverThreadEvent(event, update: update, laneUpdate: laneUpdate)
            }
            if compacted {
                sayCompactionSpend(in: threadRecorder.tree, update: laneUpdate)
                if let ctx = await threadContextUpdate(for: id) { laneUpdate(ctx) }
            }
        } catch {
            report(error, to: laneUpdate)
        }
    }
}
