internal import AskAI
internal import AskAgentCore
internal import AskBasalt
internal import AskTools

/// Inputs for assembling a run's ``ToolRegistry``.
struct ToolRegistryInputs {
    let run: RunSettings
    let jobs: JobTable
    let lists: SessionTasks
    let skillTool: (any Tool)?
    let currentSession: (@Sendable () -> SessionRecorder?)?
    let askPerson: PersonQuestion.Asker?
    let startSubagent: SubagentTask.Starter?
    let messenger: Messenger?
    let keepTools: Set<String>?
    let dropTools: Set<String>
    let live: LiveTools?
}

/// Resolves optional local Basalt compaction handoff from `config.json`.
func localCompactionProvider(for basalt: BasaltSection) -> (provider: any ModelProvider, model: String)? {
    guard let modelID = basalt.compaction, BasaltCatalog.resolve(modelID, in: basalt) != nil else { return nil }
    return (BasaltProvider(section: basalt), modelID)
}

func buildToolRegistry(_ inputs: ToolRegistryInputs) throws -> ToolRegistry {
    let definitions =
        inputs.startSubagent == nil
        ? []
        : agentDefinitions(
            workspace: inputs.run.workspace,
            otherHarnesses: inputs.run.configuration.agents.value.readsOtherHarnesses
        )
    let offered: [any Tool] =
        FileTools.all(mediaDecoderExecutable: BinaryIdentity.running()?.path) + [
            BashTool(jobs: inputs.jobs, commandEnvironment: inputs.run.commandEnvironment),
            JobActionTool(jobs: inputs.jobs),
            TasksTool(board: inputs.lists.board, notes: inputs.lists.ideas), FetchTool()
        ]
        + (inputs.currentSession.map { [SessionSearchTool(currentSession: $0)] } ?? [])
        + (inputs.skillTool.map { [$0] } ?? [])
        + (inputs.askPerson == nil ? [] : [QuestionTool()]) + codemodeTools(inputs.run.configuration)
        + (inputs.startSubagent == nil ? [] : [AgentTool(definitions: definitions)])
    let kept = filterTools(offered, keeping: inputs.keepTools, dropping: inputs.dropTools)
    let jobs = inputs.jobs
    return try ToolRegistry(
        kept + (inputs.messenger == nil ? [] : [MessageTool()]),
        live: inputs.keepTools == nil ? inputs.live : nil,
        busy: { !jobs.running.isEmpty }
    )
}
