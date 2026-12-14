internal import Contracts

/// Token counts. A field the provider did not report is nil, never zero.
// @dl:accept -- four optional counts and their initializer; MCPToolAnnotations (four optional hints) resembles it by shape only
public struct TokenUsage: Sendable, Equatable {
    public var input: Int?
    public var output: Int?
    public var cacheRead: Int?  // @dl:accept -- a clone of MCPToolAnnotations by shape only
    public var cacheCreation: Int?

    /// Usage with these counts.
    // @dl:accept -- the same four optional assignments MCPToolAnnotations makes of its hints
    public init(input: Int? = nil, output: Int? = nil, cacheRead: Int? = nil, cacheCreation: Int? = nil) {
        self.input = input
        self.output = output
        self.cacheRead = cacheRead
        self.cacheCreation = cacheCreation
    }
}

// @dl:disable near-clone -- independent @Spec formal contract whose macro attribute list resembles other @Spec declarations
extension TokenUsage {
    /// Normalizes total prompt tokens by subtracting cached prompt tokens without underflowing below zero.
    @Proof(.realizes, .smt2("uncachedPromptTokens"))
    @Spec(
        requires: ["prompt >= 0", "prompt <= 1_000_000_000", "cached >= 0", "cached <= 1_000_000_000"],
        ensures: ["result >= 0", "result <= prompt"]
    )
    static func uncachedPromptTokens(prompt: Int, cached: Int) -> Int {
        prompt > cached ? prompt - cached : 0
    }
    // @dl:enable near-clone

    /// Usage as an OpenAI protocol reports it, in neutral terms: `input` counts only the prompt tokens the server did
    /// not read from its cache, as Anthropic reports it, so the two providers' figures mean the same thing.
    init(prompt: Int?, completion: Int?, cached: Int?) {
        self.init(
            input: prompt.map { Self.uncachedPromptTokens(prompt: $0, cached: cached ?? 0) },
            output: completion,
            cacheRead: cached
        )
    }
}
