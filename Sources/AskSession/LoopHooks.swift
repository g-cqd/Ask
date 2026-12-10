internal import AskAgentCore
internal import AskTools

/// What an interactive loop asks the person through (roadmaps 0019, 0134, 0117, 0192): the sandbox's approver, the session's narrowing, a
/// server's destructive tools, the calls that change things, the model's own questions, how far a running call has got, and events
/// emitted by hooks such as `hooks.check`.
struct LoopHooks: Sendable {
    var approve: SandboxApprover?
    var narrowing: SessionNarrowing
    /// The conversation's task list and notes, which the `tasks` tool writes.
    var lists: SessionTasks
    var destructiveApprover: DestructiveApprover?
    var callGate: ToolCallGate?
    var askPerson: PersonQuestion.Asker?
    var progress: ToolProgressReporter?
    /// Who starts the model's subagents (roadmap 0063); nil for a subagent's own loop.
    var startSubagent: SubagentTask.Starter?
    var messenger: Messenger?
    /// The tools a definition's subagent keeps (roadmap 0063 phase 3); nil keeps them all.
    var keepTools: Set<String>?
    /// Tools explicitly denied by a definition (`disallowedTools`, `disabled_tools`, OpenCode `permission` denials).
    var dropTools: Set<String> = []
    var reportEvent: (@Sendable (AgentEvent) -> Void)?
    /// The current session's file, which `search_session` searches (t209); nil offers no search.
    var currentSession: (@Sendable () -> SessionRecorder?)?
    /// Hooks of the conversation's own, after the configured ones: the goal's (roadmap 0227), for the main loop only.
    var extraHooks: [any AgentHook] = []
    /// The conversation's skills, which the `skill` tool serves and the conversation refreshes when the person trusts more; nil
    /// serves what was read when the loop was made.
    var skillShelf: SkillShelf?
}
