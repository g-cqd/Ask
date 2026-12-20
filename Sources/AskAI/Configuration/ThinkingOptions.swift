/// The thinking levels a model can be asked for, as far as its catalog entry says, so a list offers what will be accepted.
public enum ThinkingOptions {
    /// What the list for one model holds.
    public struct Choices: Sendable, Equatable {
        /// The levels, in the order to show them, without the provider's own default, which is always offered.
        public let levels: [ThinkingLevel]
        /// Whether the catalog said so: false means the model's entry did not list levels, so these are what ask knows how to send, unverified.
        public let verified: Bool
        /// The level the server uses when none is asked for, when it said.
        public let serverDefault: ThinkingLevel?
    }

    /// The levels for `model`, or nil when its protocol has no thinking control at all.
    /// - Parameters:
    ///   - provider: where the model is served.
    ///   - descriptor: the model's catalog entry, or nil when none is known.
    /// - Returns: the levels, or nil when the provider has no control.
    public static func choices(for provider: ResolvedModel.Provider, descriptor: CatalogModel?) -> Choices? {
        switch provider {
            case .copilot:
                if descriptor?.api == "/v1/messages" { return choices(for: .anthropic, descriptor: descriptor) }
                if descriptor?.api == "/responses" { return choices(for: .codex, descriptor: descriptor) }
                return nil
            case .openAICompatible, .mistralVibe, .bedrockConverse, .apple:
                return nil
            case .basalt:
                return descriptor?.supportsThinking == true ? choices(for: .anthropic, descriptor: descriptor) : nil
            case .anthropicCustom:
                return choices(for: .anthropic, descriptor: descriptor)
            case .googleGenerativeAI:
                return choices(for: .agy, descriptor: descriptor)
            case .azureOpenAI(_, _, _, _, _, let responses, _, _):
                return responses ? choices(for: .codex, descriptor: descriptor) : nil
            case .vertexAI(_, _, _, _, _, let dialect, _):
                return choices(for: dialect == .anthropic ? .anthropic : .agy, descriptor: descriptor)
            // An Antigravity family offers the efforts it has variants for; any other model is one effort, fixed by its id.
            case .agy:
                guard let descriptor, !descriptor.reasoningLevels.isEmpty else { return nil }
                return Choices(
                    levels: descriptor.reasoningLevels.compactMap(ThinkingLevel.init(rawValue:)),
                    verified: true,
                    serverDefault: descriptor.defaultReasoningLevel.flatMap(ThinkingLevel.init(rawValue:))
                )
            case .anthropic:
                guard let descriptor, descriptor.supportsThinking != false else {
                    return descriptor == nil ? Choices(levels: Self.every, verified: false, serverDefault: nil) : nil
                }
                var levels = descriptor.reasoningLevels.compactMap(ThinkingLevel.init(rawValue:))
                let modes = descriptor.thinkingModes
                if modes.contains(.enabled), levels.isEmpty {
                    levels = [.minimal, .low, .medium, .high, .xhigh, .max]
                }
                if modes.contains(.disabled) || modes.contains(.betweenTools) { levels.insert(.off, at: 0) }
                return Choices(levels: levels, verified: !modes.isEmpty, serverDefault: nil)
            case .codex, .openAIResponses:
                guard let descriptor, !descriptor.reasoningLevels.isEmpty else {
                    return Choices(levels: Self.every, verified: false, serverDefault: nil)
                }
                let levels = descriptor.reasoningLevels.compactMap {
                    $0 == "none" ? ThinkingLevel.off : ThinkingLevel(rawValue: $0)
                }
                return Choices(
                    levels: levels,
                    verified: true,
                    serverDefault: descriptor.defaultReasoningLevel.flatMap(ThinkingLevel.init(rawValue:))
                )
        }
    }

    /// Every level ask can send, for a model whose entry lists none.
    private static let every: [ThinkingLevel] = [.off, .minimal, .low, .medium, .high, .xhigh, .max]
}
