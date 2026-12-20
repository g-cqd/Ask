internal import AskAI

extension ResolvedModel {
    /// The name a configuration or `/model` uses for this model's provider.
    var providerName: String {
        switch provider {
            case .anthropic: ProviderSettings.anthropic
            case .codex: ProviderSettings.codex
            case .agy: ProviderSettings.agy
            case .copilot: CopilotProtocol.name
            case .mistralVibe: MistralVibeProtocol.name
            case .apple: ProviderSettings.apple
            case .basalt: ProviderSettings.basalt
            case .openAICompatible(let name, _, _, _, _, _),
                .openAIResponses(let name, _, _, _, _),
                .anthropicCustom(let name, _, _, _, _),
                .googleGenerativeAI(let name, _, _, _, _),
                .azureOpenAI(let name, _, _, _, _, _, _, _),
                .bedrockConverse(let name, _, _, _, _),
                .vertexAI(let name, _, _, _, _, _, _):
                name
        }
    }

    /// How a status line names this model, longest first: `provider/model[/effort]`, `provider/model`, then the model alone,
    /// suppressing a trailing `/effort` when `model` already ends with `-effort` (such as Antigravity pinned variants).
    func statusLabelForms(thinking: ThinkingLevel? = nil) -> [String] {
        let named = "\(connection?.name ?? providerName)/\(model)"
        var forms: [String] = []
        if let thinking, thinking != .providerDefault, !model.hasSuffix("-\(thinking.rawValue)") {
            forms.append("\(named)/\(thinking)")
        }
        forms.append(named)
        if named != model { forms.append(model) }
        return forms
    }

    var statusLabelForms: [String] { statusLabelForms(thinking: nil) }
}
