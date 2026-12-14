internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import Synchronization

extension AgentConversation {
    /// What `/model` was asked.
    enum ModelRequest: Equatable {
        case show
        case reset
        /// `provider` is nil for `/model MODEL`: the provider in force now.
        case choose(provider: String?, model: String)
    }

    /// Reads `/model`'s arguments. A model id may contain slashes and colons, so words are only split on spaces.
    static func parseModel(_ arguments: String) -> ModelRequest? {
        let words = arguments.split(whereSeparator: \.isWhitespace).map(String.init)
        switch words.count {
            case 0: return .show
            case 1 where words[0] == "reset" || words[0] == "--reset": return .reset
            case 1 where !words[0].hasPrefix("--"): return .choose(provider: nil, model: words[0])
            case 2 where !words[0].hasPrefix("--") && !words[1].hasPrefix("--"):
                return .choose(provider: words[0], model: words[1])
            default: return nil
        }
    }

    /// `/model`: shows the model, chooses one for this run, or goes back to what the configuration says.
    func model(arguments: String, update: @Sendable (ConversationUpdate) -> Void) async {
        guard let request = Self.parseModel(arguments) else {
            update(.notice("Usage: /model [CONNECTION] MODEL, or /model reset.", isError: true))
            return
        }
        switch request {
            case .show:
                let settings = current.withLock { $0.settings }
                let resolved = settings.model
                update(
                    .notice(
                        "Current model: \(resolved.label) (provider \(resolved.providerName), "
                            + "from \(settings.configuration.model.source))",
                        isError: false
                    )
                )
            case .reset: await select(nil, announcing: "From the configuration", update: update)
            case .choose(let provider, let model):
                if let refusal = modelRequired() {
                    update(.notice(refusal, isError: true))
                    return
                }
                let (named, id) = provider.map { ($0, model) } ?? serving(model)
                let chosen = await select(
                    ModelSelection(provider: named, model: id),
                    announcing: "For this run",
                    update: update
                )
                // An account named for a model is the one it is used with next time (roadmap 0092).
                if chosen, provider != nil { ModelAccounts.remember(named, for: id) }
        }
    }

    /// Why the model cannot be changed, when the organisation requires one (managed `model` or `provider`); nil when it may.
    func modelRequired() -> String? {
        let configuration = current.withLock { $0.settings.configuration }
        guard let path = configuration.requirement(of: "model") ?? configuration.requirement(of: "provider") else {
            return nil
        }
        return "Model not changed: your organisation requires it (\(path))."
    }

    /// The provider and model for `/model WORD`: `provider/model` as written; else the provider whose list holds the model, for the effort in force
    /// (ADR-0118); else the provider in force now.
    func serving(_ word: String) -> (provider: String, model: String) {
        let environment = LaunchEnvironment.values
        let (model, level) = current.withLock { ($0.settings.model, $0.settings.configuration.thinking.value) }
        let providers = (try? ProviderSettings.load(from: source.providersPath)) ?? .none
        let reference = ReferencedModel(
            word,
            providers: ModelQualifier.providerNames(providers, environment: environment)
        )
        if let said = reference.provider { return (said, reference.model) }
        let found = ModelQualifier.infer(model: word, thinking: level, providers: providers, environment: environment)
        let provider = found ?? model.providerName
        return (ModelAccounts.remembered(for: word, provider: provider, environment: environment) ?? provider, word)
    }

    /// Adopts `selection` only when the whole configuration, with it, resolves: a provider that is unknown, has no
    /// key, or is refused leaves the current model in force. Nothing is written to a file.
    ///
    /// A thinking level the new model does not take is put back to the provider's default, and said, rather than refusing the model; a model
    /// that takes levels then offers them (`/thinking`), so choosing a model and its effort is one movement.
    /// - Returns: whether `selection` is now in force.
    @discardableResult
    private func select(
        _ selection: ModelSelection?,
        announcing: String,
        update: @Sendable (ConversationUpdate) -> Void
    ) async -> Bool {
        var candidate = source
        candidate.flags.selected = selection
        var notes: [String] = []
        do { _ = try await candidate.load(allowNetwork: false) } catch let failure as ThinkingError {
            let was = candidate.flags.thinking.map(String.init(describing:)) ?? "the configured level"
            let selectedID = selection?.model ?? ""
            let base = AgyRequestEncoder.familyBase(of: selectedID)
            let pinned =
                base != selectedID
                ? ThinkingLevel(rawValue: String(selectedID.dropFirst(base.count + 1)))
                : nil
            candidate.flags.thinking = pinned ?? .providerDefault
            do { _ = try await candidate.load(allowNetwork: false) } catch {
                refused(selection, error, update)
                return false
            }
            if let pinned {
                notes.append("Thinking aligned to \(pinned) for pinned variant \(selectedID) (was \(was)).")
            } else {
                notes.append("Thinking went back to the provider's default: \(was) is not available here (\(failure)).")
            }
        } catch {
            refused(selection, error, update)
            return false
        }
        sourceState.withLock { $0 = candidate }
        await refreshSettings(update: update)
        // One summary for the choice, which a thinking level chosen next replaces (note n28).
        update(.choiceSummary(([choiceSummary(announcing)] + notes).joined(separator: "\n")))
        if selection != nil, await modelTakesThinking() { update(.fillDraft("/thinking ")) }
        return true
    }

    private func refused(
        _ selection: ModelSelection?,
        _ error: any Error,
        _ update: @Sendable (ConversationUpdate) -> Void
    ) {
        let what = selection.map { " (\($0.provider) \($0.model))" } ?? ""
        update(.notice("Model not changed\(what): \(error)", isError: true))
    }

    /// What is in force now, after `lead`: `For this run: claude-opus-5-5 on anthropic, thinking high.` (note n28).
    func choiceSummary(_ lead: String) -> String {
        let settings = current.withLock { $0.settings }
        // The model, then where it runs: the named connection, else the provider (`gpt-6 on codex-2`, not `codex-2/gpt-6 on codex`).
        let model = settings.model
        return "\(lead): \(model.model) on \(model.connection?.name ?? model.providerName), "
            + "thinking \(settings.configuration.thinking.value)."
    }
}
