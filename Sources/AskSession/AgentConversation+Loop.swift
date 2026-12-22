internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskBasalt
internal import AskTUI
internal import AskTools
internal import Foundation
internal import System

// The agent loop and the session recorder each run is given; apart from AgentConversation.swift to keep
// each file under the 250-line ceiling.
extension AgentConversation {
    func agentLoop() throws -> AgentLoop {
        try current.withLock { current throws -> AgentLoop in
            if let existing = current.loop { return existing }
            mcp.apply(current.settings.configuration.mcp.value.servers)
            var hooks = loopHooks(current.settings)
            hooks.extraHooks = [goalHook(current.settings)]
            let created = try makeLoop(current.settings, hooks).handing(over: handover)
            current.loop = created
            return created
        }
    }

    /// The loop threads run on (roadmap 0195): never main's `agentLoop()` (which carries main's handover and goal hook), so a
    /// `/model` or `/goal` in main cannot steal or trigger inside a running thread.
    /// `model`, `thinking` and `lists`: a thread's own overrides and session lists; when custom, the loop is built for that thread.
    func threadLoop(
        model: String? = nil,
        thinking: ThinkingLevel? = nil,
        lists: SessionTasks? = nil
    ) async throws -> AgentLoop {
        if model != nil || thinking != nil || lists != nil {
            let word = model ?? current.withLock { $0.settings.configuration.threads.value.threadModel }
            let settings: RunSettings
            if word != nil || thinking != nil {
                settings = try await self.settings(forModel: word, thinking: thinking)
            } else {
                settings = current.withLock { $0.settings }
            }
            mcp.apply(settings.configuration.mcp.value.servers)
            return try makeLoop(settings, loopHooks(settings, lists: lists))
        }
        let (word, cached, base) = current.withLock {
            ($0.settings.configuration.threads.value.threadModel, $0.threadLoop, $0.settings)
        }
        if let cached { return cached }
        let settings: RunSettings
        if let word {
            settings = try await self.settings(forModel: word)
        } else {
            settings = base
        }
        mcp.apply(settings.configuration.mcp.value.servers)
        let created = try makeLoop(settings, loopHooks(settings))
        return current.withLock { current in
            if current.threadLoop == nil { current.threadLoop = created }
            return current.threadLoop ?? created
        }
    }

    /// What a loop built for `settings` calls back into the conversation for.
    /// `subagents`: whether its model may start subagents; a subagent's loop may not (roadmap 0063: depth 1).
    func loopHooks(_ settings: RunSettings, subagents: Bool = true, lists: SessionTasks? = nil) -> LoopHooks {
        let subagentStarter: SubagentTask.Starter = { [weak self] task in
            await self?.startSubagent(task) ?? .refused("ask is closing.")
        }
        return LoopHooks(
            approve: { [weak self] in await self?.approve($0) ?? false },
            narrowing: narrowing,
            lists: lists ?? self.lists,
            destructiveApprover: { [weak self] in await self?.approveDestructive($0) ?? false },
            callGate: callGate(for: settings),
            askPerson: { [weak self] in await self?.askPerson($0) },
            // A running call's progress goes to the lane of the run it belongs to (roadmap 0067, 0195).
            progress: { [weak self] call, line in
                let send = ApprovalRoute.current?.send ?? self?.approvals.withLock { $0.ask }
                send?(.toolProgress(id: call, text: line))
            },
            startSubagent: subagents ? subagentStarter : nil,
            messenger: messenger,
            reportEvent: { [weak self] event in
                guard let self else { return }
                if let route = ApprovalRoute.current {
                    if let spent = event.usage {
                        self.usage.withLock { $0.addBeside(spent) }
                        route.screen(.status(self.usage.withLock { $0.compact }))
                    }
                    for shown in Self.updates(for: event) { route.send(shown) }
                    return
                }
                guard let ask = self.approvals.withLock({ $0.ask }) else { return }
                self.deliver(event, to: ask)
            },
            currentSession: { [weak self] in ApprovalRoute.current?.session ?? self?.session.withLock { $0 } },
            skillShelf: skillTrust.shelf
        )
    }

    /// The session, created on the first prompt so that opening and closing ask leaves no empty sessions.
    func recorder() throws -> SessionRecorder {
        let destination = current.withLock { SessionRouting.destination($0.settings.model) }
        return try destinationSelected.withLock { selected in
            try session.withLock { existing throws -> SessionRecorder in
                let recorder: SessionRecorder
                if let existing {
                    recorder = existing
                } else {
                    try directory.create()
                    let protection = SessionKeyAccess.protection
                    recorder = SessionRecorder(
                        try SessionFile.create(
                            at: FilePath(takePlannedSession()),
                            format: protection.format,
                            keyring: protection.keyring
                        )
                    )
                    let scope = current.withLock { $0.settings.configuration.taskScope.value }
                    _ = lists.follow(recorder, scope: scope)
                }
                try recorder.select(
                    destination,
                    explicitlySelected: source.flags.selected != nil || (!selected && source.flags.provider != nil)
                )
                selected = true
                existing = recorder
                return recorder
            }
        }
    }
}

/// What makes a conversation's loop from its settings and its hooks: the tools over `jobs`, the servers of `mcp`, a transport of
/// its own. The screen's conversation and a served one (ADR-0154) are made with the same. `asksPerson`: whether the model is
/// offered the tool that asks the person questions; a served client that shows no form has nobody to put them to.
func conversationLoop(
    instructions files: [ProjectInstructions.File],
    jobs: JobTable,
    mcp: MCPHub,
    asksPerson: Bool = true
) -> @Sendable (RunSettings, LoopHooks) throws -> AgentLoop {
    { settings, hooks in
        try makeLoop(
            settings,
            instructions: files,
            jobs: jobs,
            transport: AemiHTTPTransport.shared,
            // @dl:accept -- the hooks passed through, one argument per field
            approve: hooks.approve,
            narrowing: hooks.narrowing,
            lists: hooks.lists,
            live: mcp.live,
            destructiveApprover: hooks.destructiveApprover,
            callGate: hooks.callGate,
            askPerson: asksPerson ? hooks.askPerson : nil,
            progress: hooks.progress,
            startSubagent: hooks.startSubagent,
            messenger: hooks.messenger,
            keepTools: hooks.keepTools,
            dropTools: hooks.dropTools,
            currentSession: hooks.currentSession,
            extraHooks: hooks.extraHooks,
            reportEvent: hooks.reportEvent,
            skillShelf: hooks.skillShelf
        )
    }
}

/// The interactive screen in the working directory.
func runInteractive(
    source: ConfigurationSource,
    settings: RunSettings,
    resumed: SessionRecorder?,
    startupNotices: [String],
    reloaded: ReloadNotice?,
    pickSession: Bool = false
) async {
    // Before a new build can replace this one's file, which /reload compares against (roadmap 0153).
    LaunchSignature.start()
    let configDir = (ConfigurationSource.here.loader.trustPath as NSString).deletingLastPathComponent
    ReloadStaging.sweepPrevious(configDirectory: configDir, keeping: BinaryIdentity.running()?.path)
    let workingDirectory = source.workspace
    let directory = SessionDirectory(project: workingDirectory, environment: LaunchEnvironment.values)
    let details = startupDetails(resumed: resumed, reloaded: reloaded)
    let jobs = JobTable(environment: LaunchEnvironment.values)
    // Connected on the first message, not now (roadmap 0143): an idle ask holds no server's memory.
    let mcp = startMCPServers(settings, jobs: jobs, connectsOnFirstNeed: true)
    do {
        let files = instructionFiles(workingDirectory: workingDirectory)
        let conversation = AgentConversation(
            directory: directory,
            resumed: resumed,
            settings: settings,
            source: source,
            jobs: jobs,
            mcp: mcp,
            grants: reloaded?.grantsPath.flatMap(SessionGrants.take(from:)),
            reloadedSource: reloaded?.sourcePath,
            makeLoop: conversationLoop(instructions: files, jobs: jobs, mcp: mcp)
        )
        // Viewers through the gateway reach the screen here, when this computer shares its sessions (ADR-0170).
        var notices = startupNotices
        let viewers = ViewerEndpoint.start(
            settings,
            workspace: workingDirectory,
            environment: LaunchEnvironment.values
        ) { notices.append($0) }
        defer { viewers?.stop() }
        // A shutdown signal exits at once from the screen, so its jobs are signalled there; a normal quit
        // stops them gracefully below.
        // Standard error is the screen's terminal: kept in a file for the screen's life (the owner, 2026-11-14).
        let exit = try await keepingStandardErrorOffTheScreen {
            try await runInteractiveScreen(
                conversation: conversation,
                label: settings.label,
                history: conversation.openingUpdates(settings, reloaded: reloaded, pickSession: pickSession),
                notices: notices + settings.description,
                details: details + settings.detailLines + ProjectInstructions.describe(files),
                options: settings.screenOptions,
                beforeSignalExit: { jobs.terminateAllNow() }
            )
        }
        conversation.stopPeerMesh()
        await conversation.stopThreads()
        await BasaltModelHost.shared.unloadAll()
        await jobs.stopAll()
        await mcp.stop()
        if exit == .quit { conversation.printResumeCommand() }
        // The terminal is already restored: replace this process with the new build, resuming this session.
        if exit == .reload { conversation.reExecute() }
    } catch {
        await jobs.stopAll()
        await mcp.stop()
        // The screen has already restored the terminal by the time an error reaches here.
        fail("ask: \(error)", code: 70)
    }
}

extension AgentConversation {
    /// What the screen opens with: the model's label, whether the sandbox is on, the session's history and threads, the thread a
    /// reload left shown (roadmap 0195), and the session picker when it was asked for.
    func openingUpdates(_ settings: RunSettings, reloaded: ReloadNotice?, pickSession: Bool) -> [ConversationUpdate] {
        [.labelVariants(settings.labelVariants), .sandboxActive(!settings.sandbox.isUnrestricted)]
            + history() + restoreThreads(eagerlyFocusing: reloaded?.focusThread)
            + (reloaded?.focusThread.map { [.focusThread(id: $0)] } ?? [])
            + (pickSession ? sessionPickerOpening() : [])
    }
}
