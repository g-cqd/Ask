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
        /// A server speaking OpenAI chat completions, at `baseURL`.
        case openAICompatible(name: String, baseURL: URL, apiKey: String?, headers: [String: String])
        /// A server speaking the Responses API, at `baseURL`.
        case openAIResponses(name: String, baseURL: URL, apiKey: String?, headers: [String: String])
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
