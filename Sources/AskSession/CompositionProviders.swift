/// The providers `Composition.swift` builds for each kind of connection, apart from it to keep each file under the
/// 250-line ceiling.

internal import AemiJSON
internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskApple
internal import AskBasalt
internal import AskTools
internal import Foundation

/// Claude's provider, which says so once when a refreshed sign-in could not be saved (ADR-0091).
func claudeProvider(_ resolved: ResolvedModel, transport: any HTTPTransport) -> any ModelProvider {
    let file = NamedConnections.file(for: resolved.connection)
    let authorization = AnthropicAuthorization(
        file: file,
        connection: resolved.connection,
        transport: transport
    )
    let notice = RotationNotice(provider: "Claude")
    return NoticingProvider(
        base: ClaudeProvider(
            client: AnthropicClient(
                transport: transport,
                endpoint: AnthropicClient.endpoint(
                    environment: resolved.connection == nil ? LaunchEnvironment.values : [:]
                )
            ),
            auth: requestAuth(authorization),
            versions: ClaudeVersions.beside(file, transport: transport)
        ),
        notice: { notice.message(unsavedBecause: authorization.unsavedReason) }
    )
}

/// Codex's provider, which says so once when a refreshed sign-in could not be saved (ADR-0091).
func codexProvider(_ resolved: ResolvedModel, transport: any HTTPTransport) -> any ModelProvider {
    let file = NamedConnections.file(for: resolved.connection)
    let access = CodexAccess(
        file: file,
        client: CodexAuthClient(transport: transport),
        connection: resolved.connection
    )
    let notice = RotationNotice(provider: "Codex")
    return NoticingProvider(
        base: CodexProvider(
            access: access,
            transport: transport,
            session: UUID().uuidString,
            versions: CodexVersions.beside(file, transport: transport)
        ),
        notice: { notice.message(unsavedBecause: access.unsavedReason) }
    )
}

/// Antigravity's provider, which says so once when a refreshed sign-in could not be saved (ADR-0091).
func agyProvider(_ resolved: ResolvedModel, transport: any HTTPTransport) -> any ModelProvider {
    let file = NamedConnections.file(for: resolved.connection)
    let versions = AgyVersions.beside(file, transport: transport)
    let access = makeAgyAccess(transport: transport, connection: resolved.connection)
    let notice = RotationNotice(provider: "Antigravity")
    return NoticingProvider(
        base: AgyProvider(
            access: access,
            client: AgyClient(
                transport: transport,
                conversation: AgyConversation(writesACL: true),
                versions: versions
            ),
            versions: versions
        ),
        notice: { notice.message(unsavedBecause: access.unsavedReason) }
    )
}

/// The check hook for `section`'s `check` (roadmap 0192), or none: its command runs through `tools`' `bash`, in `context`'s sandbox,
/// without asking, since the person configured it, and shows a `check` block while it runs.
func checkHooks(
    _ section: HooksSection,
    tools: ToolRegistry,
    context: ToolContext,
    reportEvent: (@Sendable (AgentEvent) -> Void)? = nil
) -> [any AgentHook] {
    guard let command = section.check, let input = BashTool.checkInput(command: command, seconds: section.checkSeconds)
    else { return [] }
    let unasked = context.withoutCallGate()
    return [
        CheckHook(command: command) {
            let callID = "check-\(UUID().uuidString)"
            reportEvent?(.toolStarted(id: callID, name: "check", input: input))
            let output = await tools.run(name: "bash", input: input, in: unasked.during(call: callID))
            reportEvent?(.toolFinished(id: callID, name: "check", output: output))
            return BashTool.checkOutcome(of: output)
        }
    ]
}

/// The `codemode` tool (ADR-0156), unless the configuration turns it off: each JavaScript script runs in a child of this
/// executable, so there is none where the executable cannot be found; Python scripts run on the first `python3` of the `PATH`.
func codemodeTools(_ configuration: Configuration) -> [any Tool] {
    guard configuration.codemode.value, let executable = BinaryIdentity.running()?.path else { return [] }
    return [CodemodeTool(executable: executable, path: LaunchEnvironment.values["PATH"])]
}

/// The agent loop with the tools, rooted at `workingDirectory`, following `instructions` after ask's own. Jobs
/// live in `jobs`, which the caller stops when ask exits.
func makeLoop(
    _ run: RunSettings,
    instructions files: [ProjectInstructions.File],
    jobs: JobTable,
    transport: any HTTPTransport,
    approve: SandboxApprover? = nil,
    narrowing: SessionNarrowing = SessionNarrowing(),
    lists: SessionTasks,
    live: LiveTools? = nil,
    destructiveApprover: DestructiveApprover? = nil,
    callGate: ToolCallGate? = nil,
    askPerson: PersonQuestion.Asker? = nil,
    progress: ToolProgressReporter? = nil,
    startSubagent: SubagentTask.Starter? = nil,
    messenger: Messenger? = nil,
    keepTools: Set<String>? = nil,
    dropTools: Set<String> = [],
    currentSession: (@Sendable () -> SessionRecorder?)? = nil,
    extraHooks: [any AgentHook] = [],
    reportEvent: (@Sendable (AgentEvent) -> Void)? = nil,
    skillShelf: SkillShelf? = nil
) throws -> AgentLoop {
    let startSubagent = run.configuration.agents.value.isEnabled ? startSubagent : nil
    let skills = SkillBook(run.configuration, workingDirectory: run.workspace)
    skillShelf?.replace(skills.catalog, knownSources: skills.knownSources)
    let skillTool = skills.tool.map { tool in skillShelf.map { SkillTool(shelf: $0) } ?? tool }
    let agent = settings(
        for: run.model,
        workingDirectory: run.workspace,
        followedBy: (skills.block.map { [$0] } ?? []) + ProjectInstructions.promptBlocks(files),
        limits: run.limits,
        sandbox: run.sandbox,
        thinking: run.thinking
    )
    // The person's own agent definitions, then the project's they trusted, which a call may name (roadmap 0063 phase 3).
    let tools = try buildToolRegistry(
        ToolRegistryInputs(
            run: run,
            jobs: jobs,
            lists: lists,
            skillTool: skillTool,
            currentSession: currentSession,
            askPerson: askPerson,
            startSubagent: startSubagent,
            messenger: messenger,
            keepTools: keepTools,
            dropTools: dropTools,
            live: live
        )
    )
    let context = ToolContext(
        workingDirectory: run.workspace,
        outputDirectory: SessionDirectory(project: run.workspace, environment: LaunchEnvironment.values).outputPath,
        sandbox: run.sandbox,
        approve: approve,
        narrowing: narrowing,
        commandEnvironment: run.commandEnvironment,
        destructiveApprover: destructiveApprover,
        imageLimits: run.model.imageLimits,
        callGate: callGate,
        askPerson: askPerson,
        progress: progress,
        startSubagent: startSubagent,
        messenger: messenger
    )
    let hooks =
        checkHooks(run.configuration.hooks.value, tools: tools, context: context, reportEvent: reportEvent)
        + AskExtensionStore(configDirectory: askConfigDirectory()).activeHooks(workingDirectory: run.workspace)
        + extraHooks
    return assembleLoop(
        run: run,
        agent: agent,
        tools: tools,
        context: context,
        hooks: hooks,
        transport: transport
    )
}

private func assembleLoop(
    run: RunSettings,
    agent: AgentSettings,
    tools: ToolRegistry,
    context: ToolContext,
    hooks: [any AgentHook],
    transport: any HTTPTransport
) -> AgentLoop {
    let basalt = run.configuration.basalt.value
    let sink = Lock<(@Sendable (Int) -> Void)?>(nil)
    let primary = deferringThinking(
        makeProvider(run.model, transport: transport, basalt: basalt),
        run: run,
        limit: agent.maximumTokens
    ) { window in sink.withLock { $0 }?(window) }
    let loop = AgentLoop(
        provider: primary,
        tools: tools,
        settings: agent,
        context: context,
        hooks: hooks,
        network: SystemNetworkPath(),
        compactionProvider: localCompactionProvider(for: basalt),
        onConnectionReset: { transport.resetConnections() }
    )
    sink.withLock { $0 = { loop.learnContextWindow($0) } }
    return loop
}

/// Filters `offered` by a definition's optional allowlist and explicit deny list.
func filterTools(_ offered: [any Tool], keeping keep: Set<String>?, dropping drop: Set<String>) -> [any Tool] {
    offered.filter { tool in
        let name = tool.definition.name
        return (keep?.contains(name) ?? true) && !drop.contains(name)
    }
}

/// The agent definitions a call may name: the person's own, then (with `agents.otherHarnesses`) Claude's, Codex's and Copilot's, then
/// those of the project at `workspace` that they trusted; each name once, the first found winning.
func agentDefinitions(workspace: String, otherHarnesses: Bool = false) -> [AgentDefinition] {
    let environment = LaunchEnvironment.values
    let home = environment["HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? NSHomeDirectory()
    let own =
        [askConfigDirectory() + "/agents"]
        + (otherHarnesses ? ProjectAgentTrust.harnessFolders.map { home + "/" + $0.user } : [])
    var found = AgentDiscovery.definitions(in: own)
    var names = Set(found.map(\.name))
    for root in ProjectAgentTrust.roots(of: workspace, otherHarnesses: otherHarnesses) {
        for definition in AgentDiscovery.projectDefinitions(in: root, trust: SkillBook.trust()).trusted
        where names.insert(definition.name).inserted {
            found.append(definition)
        }
    }
    return found
}
