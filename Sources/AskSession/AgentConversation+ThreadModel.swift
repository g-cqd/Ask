internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation
internal import Synchronization
internal import System

/// A thread's own model (owner, 2026-11-26).
extension AgentConversation {
    /// The model a thread works with, as the status line names it in its lane: its own, `threads.model`, or the conversation's.
    func threadModelLabel(_ own: String?) async -> String { await threadResolvedModel(own).label }

    /// The model a thread works with: its own, `threads.model`, or the conversation's.
    func threadResolvedModel(_ own: String?) async -> ResolvedModel {
        let word = own ?? current.withLock { $0.settings.configuration.threads.value.threadModel }
        guard let word, let settings = try? await settings(forModel: word) else {
            return current.withLock { $0.settings.model }
        }
        return settings.model
    }

    /// The display label for `destination`, matching ``ResolvedModel/label``: `model` for built-in Anthropic, else `name/model`.
    static func destinationLabel(_ destination: SessionDestination) -> String {
        destination.name == ProviderSettings.anthropic && !destination.isNamed
            ? destination.model : "\(destination.name)/\(destination.model)"
    }

    /// The status line's forms for a ``ResolvedModel/label``-style word (`model` for built-in Anthropic, else `name/model`), as
    /// ``ResolvedModel/statusLabelForms`` gives them for a resolved model: for a thread replayed before its model resolves again.
    static func statusForms(ofLabel label: String) -> [String] {
        guard let slash = label.firstIndex(of: "/") else { return ["\(ProviderSettings.anthropic)/\(label)", label] }
        return [label, String(label[label.index(after: slash)...])]
    }

    /// The model a thread should keep across resumes when no `.model` record overrides it: the destination recorded in its own
    /// session, if that differs from the conversation's current model, so a thread keeps the model it actually worked with.
    func restoredThreadModel(for recorder: SessionRecorder, recorded: ThreadRecord?) -> String? {
        if let recorded { return recorded.model }
        guard let destination = recorder.destination else { return nil }
        let main = current.withLock { SessionRouting.destination($0.settings.model) }
        guard destination != main else { return nil }
        return Self.destinationLabel(destination)
    }

    /// The model of the thread whose lane is shown; nil in main's, or a subagent's.
    func focusedThreadModel() async -> ResolvedModel? {
        await threadModelForLane(focusedThread.withLock { $0 })
    }

    func threadModelForLane(_ id: String?) async -> ResolvedModel? {
        guard let id, let thread = threads.thread(id), !threads.isSubagent(id) else {
            return nil
        }
        return await threadResolvedModel(thread.model)
    }

    /// The settings in force with `word` as the model (or the conversation's when nil) and `thinking` as the effort (when given).
    /// An inherited thinking level that `word` does not take falls back to the provider's default rather than failing the thread;
    /// an explicit `thinking` level requested for this thread is validated and throws `ThinkingError` if unsupported.
    func settings(forModel word: String?, thinking: ThinkingLevel? = nil) async throws -> RunSettings {
        var candidate = source
        if let word {
            let (provider, model) = serving(word)
            candidate.flags.selected = ModelSelection(provider: provider, model: model)
        }
        if let thinking {
            candidate.flags.thinking = thinking
            return try await candidate.load(allowNetwork: false)
        }
        do {
            return try await candidate.load(allowNetwork: false)
        } catch is ThinkingError {
            candidate.flags.thinking = .providerDefault
            return try await candidate.load(allowNetwork: false)
        }
    }

    /// `/model` in thread `id`'s lane (owner, 2026-11-26): says the model it works with; `/model WORD` gives it its own from its next
    /// run, as `/model` reads its word, refused when it does not resolve or the organisation requires one; `/model reset` takes it away.
    func threadModel(_ id: String, arguments: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        Task { await threadModel(id, arguments: arguments, update: update) }
    }

    func editableThread(
        _ id: String,
        subagentMessage: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) -> (thread: ThreadTable.Thread, say: @Sendable (String, Bool) -> Void)? {
        guard let thread = threads.thread(id) else { return nil }
        let say: @Sendable (String, Bool) -> Void = { update(.thread(id: id, .notice($0, isError: $1))) }
        guard !threads.isSubagent(id) else {
            say("\(id) is a subagent; \(subagentMessage)", true)
            return nil
        }
        // @dl:disable near-clone -- threadModel and threadThinking both open by guarding editableThread on the thread's id
        return (thread, say)
    }
    func threadModel(_ id: String, arguments: String, update: @escaping @Sendable (ConversationUpdate) -> Void) async {
        guard
            let (thread, say) = editableThread(
                id,
                subagentMessage: "its model comes from its definition or threads.model.",
                update: update
            )
        else { return }
        // @dl:enable near-clone
        guard let request = Self.parseModel(arguments) else {
            say("Usage, in a thread's lane: /model [CONNECTION] MODEL, or /model reset.", true)
            return
        }
        let word: String?
        switch request {
            case .show:
                let label = await threadModelLabel(thread.model)
                let whose = thread.model != nil ? "its own" : "threads.model or the conversation's"
                say("\(id) works with \(label) (\(whose)).", false)
                return
            case .reset: word = nil
            case .choose(let provider, let model):
                if let refusal = modelRequired() {
                    say(refusal, true)
                    return
                }
                word = provider.map { "\($0)/\(model)" } ?? model
        }
        let resolved: RunSettings?
        if let word {
            guard
                let loaded = await resolveThreadModelSettings(
                    id: id,
                    word: word,
                    thinking: thread.thinking,
                    say: say
                )
            else { return }
            resolved = loaded
        } else {
            resolved = nil
        }
        // Keep the qualified provider/model (resolved.model.label) when chosen so a later main provider change cannot drift this thread.
        let stored = resolved?.model.label
        threads.setModel(id, to: stored)
        recordModel(id, stored)
        let model: ResolvedModel
        if let chosen = resolved?.model {
            model = chosen
        } else {
            model = await threadResolvedModel(nil)
        }
        let currentThinking =
            threads.thread(id)?.thinking
            ?? current.withLock { $0.settings.configuration.thinking.value }
        let when = thread.state.isActive ? "from its next run" : "from its next message"
        say("\(id) works with \(model.label) \(when); main keeps its model.", false)
        update(.thread(id: id, .labelVariants(model.statusLabelForms(thinking: currentThinking))))
        if let ctx = await threadContextUpdate(for: id, model: model) {
            update(.thread(id: id, ctx))
        }
    }

    private func resolveThreadModelSettings(
        id: String,
        word: String,
        thinking: ThinkingLevel?,
        say: @Sendable (String, Bool) -> Void
    ) async -> RunSettings? {
        do {
            return try await settings(forModel: word, thinking: thinking)
        } catch is ThinkingError {
            do {
                let fallback = try await settings(forModel: word, thinking: nil)
                threads.setThinking(id, to: nil)
                recordThinking(id, nil)
                return fallback
            } catch {
                say("Model not changed: \(word) does not resolve: \(error)", true)
                return nil
            }
        } catch {
            say("Model not changed: \(word) does not resolve: \(error)", true)
            return nil
        }
    }
}
