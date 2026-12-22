internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation
internal import System

/// `/thread TEXT` (roadmap 0194, the owner's choices of 2026-11-03): a fork of the conversation as it stands, run beside it in this
/// process with everything main may use (its tools, sandbox and the session's grants), listed as a runner. Focusing its lane shows its
/// conversation, and what is typed there goes to it. When a run of it ends, its answer is shown in main and goes with the person's next
/// message, so the main model knows it.
extension AgentConversation {
    func startThread(_ text: String, update: @escaping @Sendable (ConversationUpdate) -> Void) async {
        await beginThread(text, parent: nil, update: update)
    }

    func startThread(_ text: String, from parent: String, update: @escaping @Sendable (ConversationUpdate) -> Void)
        async
    {
        await beginThread(text, parent: parent, update: update)
    }

    private func inheritParentOverrides(_ name: String, model: String?, thinking: ThinkingLevel?) {
        if let model {
            threads.setModel(name, to: model)
            recordModel(name, model)
        }
        if let thinking {
            threads.setThinking(name, to: thinking)
            recordThinking(name, thinking)
        }
    }

    /// From `parent`, a thread forked from that thread's conversation and listed under it, its notices in that thread's lane.
    private func beginThread(
        _ text: String,
        parent: String?,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let say: @Sendable (ConversationUpdate) -> Void = { shown in
            update(parent.map { .thread(id: $0, shown) } ?? shown)
        }
        guard !text.isEmpty else {
            say(
                .notice(
                    "Usage: /thread TEXT starts a thread beside this conversation, which it knows up to now.",
                    isError: true
                )
            )
            return
        }
        if let refusal = threadLimitReached(under: parent) {
            say(.notice(refusal, isError: true))
            return
        }
        // Resolve the loop before creating the thread: a model that does not resolve refuses it here, in what is shown.
        // A thread forked from another thread inherits its parent's own model if it has one.
        let inheritedModel = parent.flatMap { threads.thread($0)?.model }
        let inheritedThinking = parent.flatMap { threads.thread($0)?.thinking }
        let loop: AgentLoop
        do { loop = try await threadLoop(model: inheritedModel, thinking: inheritedThinking) } catch {
            // Say where the model came from: the parent thread's own, threads.model, or the conversation's.
            let configured = current.withLock { $0.settings.configuration.threads.value.threadModel }
            let which =
                if let inheritedModel {
                    "the parent thread's model \"\(inheritedModel)\""
                } else if let configured {
                    "threads.model \"\(configured)\""
                } else {
                    "the conversation's model"
                }
            say(.notice("Cannot start a thread: \(which) does not resolve: \(error)", isError: true))
            return
        }
        // The thread.start hook point: a hook may refuse it or rewrite its task.
        let prompt: String
        switch await loop.startingThread(ThreadStart(name: threads.nextName, parent: parent, prompt: text)) {
            case .refused(let reason):
                say(.notice(reason, isError: true))
                return
            case .start(let task): prompt = task
        }
        do {
            // Main's session first, so a thread started before any prompt is recorded there too (roadmap 0195).
            if parent == nil, session.withLock({ $0 == nil }) { _ = try recorder() }
            let recorder = try threadSession(from: parent)
            let scope = current.withLock { $0.settings.configuration.taskScope.value }
            let name = threads.add(prompt: prompt, recorder: recorder, parent: parent, scope: scope)
            let source = parent.flatMap { threads.thread($0)?.recorder } ?? session.withLock { $0 }
            recordStarted(name, parent: parent, prompt: prompt, recorder: recorder, source: source)
            inheritParentOverrides(name, model: inheritedModel, thinking: inheritedThinking)
            // Its conversation starts with its task as a system prompt so it never enters Up/Down arrow history;
            // what is typed in its lane later, the screen shows and records in that lane's history.
            update(.thread(id: name, .systemPrompt(prompt)))
            // Where it starts, in the conversation it was forked from (note n23).
            say(.threadStarted(id: "fork-\(name)", name: name, prompt: prompt))
            // And in its parent's conversation, a line where it started, which a /sync down tells what came after.
            place(ThreadSync.started(name, task: prompt), in: parent, update: update)
            // Its model is told that the history is its parent's and its task only this (ThreadScope); the lane shows the task.
            runThread(name, prompt + ThreadScope.note(name: name, parent: parent), update: update)
            nameThread(name, task: prompt, update: update)
        } catch {
            say(.notice("Cannot start a thread: \(error)", isError: true))
        }
    }

    /// Why a thread may not start under `parent` (main when nil), or nil when it may: `threads.max` at work, or `threads.depth` deep.
    func threadLimitReached(under parent: String?) -> String? {
        let limits = current.withLock { $0.settings.configuration.threads.value }
        // The more particular reason first: inside a thread that deep, no count of threads would let one start.
        if let parent, threads.depth(of: parent) >= limits.nesting {
            return "Threads nest at most \(limits.nesting) deep (threads.depth); \(parent) is that deep already."
        }
        let working = threads.working
        if working >= limits.atOnce {
            return
                "\(working) \(working == 1 ? "thread is" : "threads are") at work, as many as threads.max allows. Wait for "
                + "one to finish, or stop one (Ctrl+C in its lane)."
        }
        return nil
    }

    /// Names thread `name` from its task by the model `threads.names` asks for, when it answers in time; a name given by `/rename` first
    /// stays.
    private func nameThread(_ name: String, task: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        guard namingEnabled else { return }
        Task {
            guard let title = await chosenName(for: task), threads.thread(name)?.title == nil else { return }
            renameThread(name, to: title, update: update)
        }
    }

    /// Names thread `id` `title` where it is shown, and records it for a resume.
    func renameThread(_ id: String, to title: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard threads.thread(id) != nil, !title.isEmpty else { return }
        threads.rename(id, to: title)
        saveThreadRecord(.renamed(id, to: title), in: session.withLock { $0 }, as: "the thread's name")
        update(.runners(threads.runners))
    }

    /// Ctrl+C in thread `id`'s lane (roadmap 0195): it stops with the threads under it, and asks once whether to merge them back in.
    func stopThread(_ id: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        Task { await stopThread(id, update: update) }
    }

    /// Keeps which thread's lane is shown, for `/reload`; a job's lane, or main, is none.
    /// If the shown thread is a deferred merged thread whose session file has not been opened yet, opens and replays it on demand.
    func laneShown(_ id: String?) {
        let valid = id.flatMap { threads.thread($0) == nil ? nil : $0 }
        focusedThread.withLock { $0 = valid }
        guard let valid, threads.thread(valid)?.recorder == nil else { return }
        let updates = ensureThreadLoaded(valid).updates
        guard !updates.isEmpty, let send = approvals.withLock({ $0.ask }) else { return }
        send(.batch(updates))
    }

    func sendToThread(_ id: String, text: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        sendToThread(id, text: text, images: [], update: update)
    }

    func sendToThread(
        _ id: String,
        text: String,
        images: [ToolImage],
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        sendToThread(id, text: text, images: images, followUp: false, update: update)
    }

    func sendToThread(
        _ id: String,
        text: String,
        images: [ToolImage],
        followUp: Bool,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) {
        // A merged thread is read-only (roadmap 0195, ADR-0146). A stopped subagent, resumed or not, is told to go on and stays a
        // subagent: its definition's tools and sandbox, no agent tool (owner, 2026-12-03).
        switch threads.thread(id)?.state {
            case .merged?:
                let shown =
                    "\(id) has merged; it is read-only now. /thread TEXT here starts a new thread from where it ended."
                update(.thread(id: id, .notice(shown, isError: false)))
                return
            case .merging?:
                update(.thread(id: id, .notice("\(id) is writing its summary to merge.", isError: false)))
                return
            default: break
        }
        guard let expanded = expandingSkill(text, update: { update(.thread(id: id, $0)) }) else { return }
        let parts = images.map(\.part)
        let delivery: QueuedPrompt.Delivery = followUp ? .followUp : .steering
        guard !threads.steer(id, with: expanded, images: parts, delivery: delivery) else { return }
        runThread(id, expanded, images: parts, update: update)
    }

    func stopThreads() async { await threads.stopAll() }

    /// The thread's session: `parent`'s, or this one, forked as it stands (what a running turn has written so far); or a new one
    /// before any prompt.
    private func threadSession(from parent: String?) throws -> SessionRecorder {
        if let parent, let parentRecorder = ensureThreadLoaded(parent).recorder {
            return try forked(parentRecorder, upTo: parentRecorder.tree.leaf)
        }
        if let original = session.withLock({ $0 }) { return try forked(original, upTo: original.tree.leaf) }
        return try newSession()
    }

    /// The threads as picker rows, in the order they started: name, state and task.
    func threadRows() -> [ChoiceRow] {
        threads.runners.filter { $0.kind == .agent }
            .map { ChoiceRow(label: $0.name, detail: "\($0.state.rawValue) · \($0.detail)", arguments: $0.id) }
    }

    /// With no argument the picker; with a thread's id or name, its lane.
    func showThreads(_ arguments: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        let asked = arguments.trimmingCharacters(in: .whitespaces)
        let rows = threadRows()
        guard !asked.isEmpty else {
            update(
                rows.isEmpty
                    ? .notice("No threads in this session yet: /thread TEXT starts one.", isError: false)
                    : .batch([.choices(command: "threads", rows: rows), .fillDraft("/threads ")])
            )
            return
        }
        guard let row = rows.first(where: { $0.arguments == asked || $0.label == asked }) else {
            update(.notice("No thread \(asked) in this session; /threads lists them.", isError: true))
            return
        }
        let loaded = ensureThreadLoaded(row.arguments).updates
        if !loaded.isEmpty { update(.batch(loaded)) }
        update(.focusThread(id: row.arguments))
    }
}
