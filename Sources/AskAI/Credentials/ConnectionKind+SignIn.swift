extension ConnectionKind {
    /// The word a person signs in with, which names the connections a second sign-in makes.
    var signInName: String {
        switch self {
            case .anthropic: "claude"
            case .codex: "codex"
            case .agy: "agy"
            case .copilot: CopilotProtocol.name
            case .mistralVibe: MistralVibeProtocol.name
        }
    }
}
