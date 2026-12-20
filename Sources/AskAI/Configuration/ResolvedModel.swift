public import Foundation

/// The provider and model one run uses, resolved from the command line and `providers.json`.
public struct ResolvedModel: Sendable, Equatable {
    /// Where requests go.
    public enum Provider: Sendable, Equatable {
        /// The built-in Anthropic provider, with ask's own sign-in.
        case anthropic
        /// The ChatGPT subscription's Codex backend, with ask's own Codex sign-in.
        case codex
        /// The Antigravity subscription's Cloud Code backend, with ask's own Antigravity sign-in.
        case agy
        /// Experimental VS Code-style GitHub Copilot account.
        case copilot
        /// Mistral Vibe OIDC subscription account.
        case mistralVibe
        /// Apple's on-device model, run in this process: no account, no key.
        case apple
        /// In-process Basalt local GGUF / MLX inference on Apple Silicon: no account, no key, no server.
        case basalt
        /// A server speaking OpenAI chat completions, at `baseURL`.
        case openAICompatible(
            name: String,
            baseURL: URL,
            apiKey: String?,
            auth: ProviderAuthScheme = .bearer,
            headers: [String: String],
            compat: OpenAICompat = .default
        )
        /// A server speaking the Responses API, at `baseURL`.
        case openAIResponses(
            name: String,
            baseURL: URL,
            apiKey: String?,
            auth: ProviderAuthScheme = .bearer,
            headers: [String: String]
        )
        /// A custom server speaking Anthropic Messages (`/v1/messages`), e.g. LiteLLM, Cloudflare AI Gateway, MiniMax/Kimi proxies.
        case anthropicCustom(
            name: String,
            baseURL: URL,
            apiKey: String?,
            auth: ProviderAuthScheme = .header("x-api-key"),
            headers: [String: String]
        )
        /// Native Google Gemini Developer API (`generativelanguage.googleapis.com/v1beta`).
        case googleGenerativeAI(
            name: String,
            baseURL: URL,
            apiKey: String?,
            auth: ProviderAuthScheme = .header("x-goog-api-key"),
            headers: [String: String]
        )
        /// Azure AI Foundry / Azure OpenAI deployment endpoint (chat completions or Responses API).
        case azureOpenAI(
            name: String,
            baseURL: URL,
            apiKey: String?,
            auth: ProviderAuthScheme = .header("api-key"),
            apiVersion: String,
            responses: Bool,
            headers: [String: String],
            compat: OpenAICompat = .default
        )
        /// AWS Bedrock Converse Stream (`bedrock-runtime.<region>.amazonaws.com`) via SigV4 or Bedrock bearer token.
        case bedrockConverse(
            name: String,
            region: String,
            baseURL: URL,
            apiKey: String?,
            headers: [String: String]
        )
        /// Google Vertex AI (Gemini or Anthropic rawPredict) authenticated via ADC / bearer token.
        case vertexAI(
            name: String,
            region: String,
            project: String,
            baseURL: URL,
            apiKey: String?,
            dialect: VertexDialect,
            headers: [String: String]
        )
    }

    /// Which model dialect a Vertex AI provider entry speaks.
    public enum VertexDialect: String, Sendable, Equatable {
        case gemini
        case anthropic
    }

    public let provider: Provider
    public let model: String
    /// A named subscription registration; nil retains the legacy default provider behavior.
    public var connection: ConnectionRecord?
    /// The alias the user typed, when the model came from one; `model` is then the server's id.
    public var alias: String?
    /// The thinking level that alias carries, when it carries one.
    public var thinking: ThinkingLevel?
    /// The model's context window in tokens, when the settings say.
    public var contextWindow: Int?
    /// The longest reply the model allows, when the settings say.
    // @dl:accept -- two plain value types that hold the same optional limits share a shape, not behaviour; a base type would only be a name for it
    public var maxOutputTokens: Int?
    /// Whether the model takes images: true, false, or nil when nothing says. The two first-party subscriptions' models are known to;
    /// for any other the catalogue or the user's `images` setting must say, as in other coding agents, which assume text only.
    public var acceptsImages: Bool?
    /// What the provider says it accepts of images in one request, when it says.
    public var imageLimits: ImageLimits?

    /// A resolved provider and model, with what is known of the model's limits.
    public init(
        provider: Provider,
        model: String,
        contextWindow: Int? = nil,
        maxOutputTokens: Int? = nil,
        acceptsImages: Bool? = nil,
        imageLimits: ImageLimits? = nil
    ) {
        self.imageLimits = imageLimits
        switch provider {
            case .anthropic, .codex: self.acceptsImages = acceptsImages ?? true
            case .agy: self.acceptsImages = acceptsImages ?? AgyImagePlacement.accepts(model: model)
            default: self.acceptsImages = acceptsImages
        }
        self.provider = provider
        self.model = model
        self.contextWindow = contextWindow
        self.maxOutputTokens = maxOutputTokens
    }
}
