internal import AskAI

extension ResolvedModel {
    /// The name a configuration or `/model` uses for this model's provider.
    var providerName: String {
        switch provider {
            case .anthropic: ProviderSettings.anthropic
            case .codex: ProviderSettings.codex
            case .agy: ProviderSettings.agy
            case .copilot: CopilotProtocol.name
            case .apple: ProviderSettings.apple
            case .openAICompatible(let name, _, _, _), .openAIResponses(let name, _, _, _): name
        }
    }

    /// How a status line names this model, longest first: `provider/model` (the connection's name for a named one), then the model
    /// alone, as main's label shrinks on a narrow line. A thread's lane names its model the way main's status line names main's.
    var statusLabelForms: [String] {
        let named = "\(connection?.name ?? providerName)/\(model)"
        return [named, model]
    }
}
