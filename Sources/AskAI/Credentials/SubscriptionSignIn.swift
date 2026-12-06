/// A finished sign-in to an account a provider keeps: what is stored, and whose account it is.
public enum SubscriptionSignIn: Sendable {
    case claude(ClaudeCredentials)
    case codex(CodexCredentials)
    case agy(AgyCredentials)
    case copilot(CopilotCredentials)

    /// The account signed in to; nil when the provider did not report one.
    public var identity: AccountIdentity? {
        switch self {
            case .claude(let credentials): credentials.accountEmail.map { .claude($0) }
            case .codex(let credentials): .codex(credentials.accountID)
            case .agy(let credentials): credentials.accountEmail.map { .agy($0) }
            case .copilot(let credentials): .copilot(credentials.githubToken)
        }
    }

    /// The subscription it is.
    public var kind: ConnectionKind {
        switch self {
            case .claude: .anthropic
            case .codex: .codex
            case .agy: .agy
            case .copilot: .copilot
        }
    }
}
