internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import Synchronization

/// `/thinking`: the effort the model is asked to think at, chosen from what the model's own list says it takes (ADR-0117).
extension AgentConversation {
    /// The rows for `/thinking `: the provider's own default, then each level the active lane's model takes, the current one marked.
    func thinkingRows(inLane lane: String? = nil) async -> [ChoiceRow] {
        let activeLane = lane ?? focusedThread.withLock { $0 }
        let (mainModel, mainLevel) = current.withLock {
            ($0.settings.model, $0.settings.configuration.thinking.value)
        }
        let model: ResolvedModel
        let level: ThinkingLevel
        if let activeLane, let thread = threads.thread(activeLane), !threads.isSubagent(activeLane) {
            model = await threadResolvedModel(thread.model)
            level = thread.thinking ?? mainLevel
        } else {
            model = mainModel
            level = mainLevel
        }
        let pinnedEffort = Self.pinnedAgyThinkingLevel(for: model)
        let effectiveLevel = level == .providerDefault ? (pinnedEffort ?? .providerDefault) : level
        let descriptor = await ThinkingDiscovery.descriptor(for: model, environment: LaunchEnvironment.values)
        guard let options = ThinkingOptions.choices(for: model.provider, descriptor: descriptor) else { return [] }
        var rows = [
            ChoiceRow(
                label: "default",
                detail: pinnedEffort.map { "pinned by variant (\($0.rawValue))" }
                    ?? "what the provider does when nothing is asked",
                arguments: "default",
                isCurrent: effectiveLevel == .providerDefault
            )
        ]
        for option in options.levels {
            var notes: [String] = []
            if option == pinnedEffort {
                notes.append("pinned by variant")
            } else if option == options.serverDefault {
                notes.append("the server's default")
            }
            if !options.verified { notes.append("unverified") }
            rows.append(
                ChoiceRow(
                    label: option.rawValue,
                    detail: notes.joined(separator: " · "),
                    arguments: option.rawValue,
                    isCurrent: effectiveLevel == option
                )
            )
        }
        return rows
    }

    /// Returns the fixed thinking effort baked into a pinned Antigravity variant ID (`<family>-<effort>`), or nil for a family/other model.
    static func pinnedAgyThinkingLevel(for model: ResolvedModel) -> ThinkingLevel? {
        guard model.provider == .agy else { return nil }
        let base = AgyRequestEncoder.familyBase(of: model.model)
        guard base != model.model else { return nil }
        let suffix = String(model.model.dropFirst(base.count + 1))
        return ThinkingLevel(rawValue: suffix)
    }

    /// Whether the model now in force takes a changeable thinking level, so a model choice can go on to ask for one.
    /// A pinned Antigravity variant (`claude-opus-5-5-high`) already carries its effort in its ID, so `/model` does not prompt again.
    func modelTakesThinking() async -> Bool {
        let model = current.withLock { $0.settings.model }
        if Self.pinnedAgyThinkingLevel(for: model) != nil { return false }
        let descriptor = await ThinkingDiscovery.descriptor(for: model, environment: LaunchEnvironment.values)
        return ThinkingOptions.choices(for: model.provider, descriptor: descriptor).map { !$0.levels.isEmpty } ?? false
    }

    /// `/thinking [LEVEL]`: shows the level, or sets it for this run. Nothing is written to a file.
    func thinking(arguments: String, update: @Sendable (ConversationUpdate) -> Void) async {
        let word = arguments.trimmingCharacters(in: .whitespaces)
        guard !word.isEmpty else {
            let settings = current.withLock { $0.settings }
            update(
                .notice(
                    "Thinking: \(settings.configuration.thinking.value) (\(settings.thinkingStatus)). /thinking LEVEL sets it; type /thinking to choose.",
                    isError: false
                )
            )
            return
        }
        if let path = current.withLock({ $0.settings.configuration.requirement(of: "thinking") }) {
            update(.notice("Thinking not changed: your organisation requires it (\(path)).", isError: true))
            return
        }
        guard let level = ThinkingLevel(rawValue: word) else {
            update(.notice("Thinking not changed: \(word) is not one of \(ThinkingLevel.choices).", isError: true))
            return
        }
        var candidate = source
        candidate.flags.thinking = level
        do { _ = try await candidate.load(allowNetwork: false) } catch {
            update(.notice("Thinking not changed: \(error)", isError: true))
            return
        }
        sourceState.withLock { $0 = candidate }
        await refreshSettings(update: update)
        // @dl:disable near-clone -- threadThinking and threadModel both open by guarding editableThread on the thread's id
        update(.choiceSummary(choiceSummary("For this run")))
    }

    /// `/thinking [LEVEL]` in thread `id`'s lane: inspects or sets thinking effort for that thread alone, keeping main's untouched.
    func threadThinking(
        _ id: String,
        arguments: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async {
        guard
            let (thread, say) = editableThread(
                id,
                subagentMessage: "its thinking follows its model.",
                update: update
            )
        else { return }
        // @dl:enable near-clone
        let word = arguments.trimmingCharacters(in: .whitespaces)
        let modelWord = thread.model ?? current.withLock { $0.settings.configuration.threads.value.threadModel }
        if word.isEmpty {
            let resolved =
                (try? await settings(forModel: modelWord, thinking: thread.thinking))
                ?? current.withLock { $0.settings }
            let whose = thread.thinking != nil ? "its own" : "the conversation's"
            say(
                "\(id) thinking: \(resolved.configuration.thinking.value) (\(whose)). /thinking LEVEL sets it; /thinking reset clears it.",
                false
            )
            return
        }
        if let path = current.withLock({ $0.settings.configuration.requirement(of: "thinking") }) {
            say("Thinking not changed: your organisation requires it (\(path)).", true)
            return
        }
        if word == "reset" {
            threads.setThinking(id, to: nil)
            recordThinking(id, nil)
            let fallback = current.withLock { $0.settings.configuration.thinking.value }
            let resolvedModel = await threadResolvedModel(thread.model)
            update(.thread(id: id, .labelVariants(resolvedModel.statusLabelForms(thinking: fallback))))
            say("\(id) thinking reset to the conversation's (\(fallback)); main keeps its thinking.", false)
            return
        }
        guard let level = ThinkingLevel(rawValue: word) else {
            say("Thinking not changed: \(word) is not one of \(ThinkingLevel.choices), or reset.", true)
            return
        }
        let resolved: RunSettings
        do {
            resolved = try await settings(forModel: modelWord, thinking: level)
        } catch {
            say("Thinking not changed: \(error)", true)
            return
        }
        threads.setThinking(id, to: level)
        recordThinking(id, level)
        update(.thread(id: id, .labelVariants(resolved.model.statusLabelForms(thinking: level))))
        let when = thread.state.isActive ? "from its next run" : "from its next message"
        say(
            "\(id) thinks at \(resolved.configuration.thinking.value) \(when); main keeps its thinking.",
            false
        )
    }
}
