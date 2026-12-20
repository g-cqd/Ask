internal import Foundation

extension ProviderSettings {
    /// Additional configured-provider wire protocols supported by `providers.json`.
    public static let anthropicMessages = "anthropic-messages"
    public static let googleGenerativeAI = "google-generative-ai"
    public static let azureOpenAICompletions = "azure-openai-completions"
    public static let azureOpenAIResponses = "azure-openai-responses"
    public static let bedrockConverse = "bedrock-converse"
    public static let vertexGemini = "vertex-gemini"
    public static let vertexAnthropic = "vertex-anthropic"

    func resolveAuthScheme(for target: Target) throws(ProviderSettingsError) -> ProviderAuthScheme {
        if let entry = target.entry.auth {
            guard let parsed = ProviderAuthScheme.parse(type: entry.type, header: entry.header, query: entry.query)
            else {
                throw .incomplete(provider: target.name, field: "auth")
            }
            return parsed
        }
        switch target.api {
            case Self.anthropicMessages: return .header("x-api-key")
            case Self.googleGenerativeAI: return .header("x-goog-api-key")
            case Self.azureOpenAICompletions, Self.azureOpenAIResponses: return .header("api-key")
            default: return .bearer
        }
    }

    func resolveConfiguredProvider(
        target: Target,
        url: URL,
        key: String?,
        auth: ProviderAuthScheme,
        headers: [String: String],
        compat: OpenAICompat
    ) -> ResolvedModel.Provider {
        if let cloud = resolveCloudProvider(
            target: target,
            url: url,
            key: key,
            auth: auth,
            headers: headers,
            compat: compat
        ) {
            return cloud
        }
        switch target.api {
            case Self.openAIResponses:
                return .openAIResponses(name: target.name, baseURL: url, apiKey: key, auth: auth, headers: headers)
            case Self.anthropicMessages:
                return .anthropicCustom(name: target.name, baseURL: url, apiKey: key, auth: auth, headers: headers)
            case Self.googleGenerativeAI:
                return .googleGenerativeAI(name: target.name, baseURL: url, apiKey: key, auth: auth, headers: headers)
            default:
                return .openAICompatible(
                    name: target.name,
                    baseURL: url,
                    apiKey: key,
                    auth: auth,
                    headers: headers,
                    compat: compat
                )
        }
    }

    private func resolveCloudProvider(
        target: Target,
        url: URL,
        key: String?,
        auth: ProviderAuthScheme,
        headers: [String: String],
        compat: OpenAICompat
    ) -> ResolvedModel.Provider? {
        switch target.api {
            case Self.azureOpenAICompletions, Self.azureOpenAIResponses:
                let responses = target.api == Self.azureOpenAIResponses
                let defaultVersion = responses ? "2025-03-01-preview" : "2024-10-21"
                return .azureOpenAI(
                    name: target.name,
                    baseURL: url,
                    apiKey: key,
                    auth: auth,
                    apiVersion: target.entry.apiVersion ?? defaultVersion,
                    responses: responses,
                    headers: headers,
                    compat: compat
                )
            case Self.bedrockConverse:
                return .bedrockConverse(
                    name: target.name,
                    region: target.entry.region ?? "us-east-1",
                    baseURL: url,
                    apiKey: key,
                    headers: headers
                )
            case Self.vertexGemini, Self.vertexAnthropic:
                let dialect: ResolvedModel.VertexDialect = target.api == Self.vertexAnthropic ? .anthropic : .gemini
                return .vertexAI(
                    name: target.name,
                    region: target.entry.region ?? (dialect == .anthropic ? "us-east5" : "global"),
                    project: target.entry.project ?? "",
                    baseURL: url,
                    apiKey: key,
                    dialect: dialect,
                    headers: headers
                )
            default:
                return nil
        }
    }
}
