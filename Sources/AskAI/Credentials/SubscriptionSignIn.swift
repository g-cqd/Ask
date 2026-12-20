/// A finished sign-in to an account a provider keeps: what is stored, and whose account it is.
public enum SubscriptionSignIn: Sendable {
    case claude(ClaudeCredentials)
    case codex(CodexCredentials)
    case agy(AgyCredentials)
    case copilot(CopilotCredentials)
    case mistralVibe(MistralVibeCredentials)

    /// The account signed in to; nil when the provider did not report one.
    public var identity: AccountIdentity? {
        switch self {
            case .claude(let credentials): credentials.accountEmail.map { .claude($0) }
            case .codex(let credentials): .codex(credentials.accountID)
            case .agy(let credentials): credentials.accountEmail.map { .agy($0) }
            case .copilot(let credentials): credentials.accountLogin.map { .copilot($0) }
            case .mistralVibe(let credentials): .mistralVibe(credentials.subject)
        }
    }

    /// Puts these credentials in their provider's place among `stored`.
    func write(into stored: inout StoredCredentials) {
        switch self {
            // @dl:accept -- each case's payload goes to its own field; it shares only its shape with the screen's update switch
            case .claude(let credentials): stored.claude = credentials
            case .codex(let credentials): stored.codex = credentials
            case .agy(let credentials): stored.agy = credentials
            case .copilot(let credentials): stored.copilot = credentials
            case .mistralVibe(let credentials): stored.mistralVibe = credentials
        }
    }

    /// What a connection records as its account: the id, address or login the provider gave; nil when it gave none. Never a token.
    var recordedIdentity: String? {
        switch self {
            case .claude(let credentials): credentials.accountEmail
            case .codex(let credentials): credentials.accountID
            case .agy(let credentials): credentials.accountEmail
            case .copilot(let credentials): credentials.accountLogin
            case .mistralVibe(let credentials): credentials.accountEmail ?? credentials.subject
        }
    }

    /// The subscription it is.
    public var kind: ConnectionKind {
        switch self {
            case .claude: .anthropic
            case .codex: .codex
            case .agy: .agy
            case .copilot: .copilot
            case .mistralVibe: .mistralVibe
        }
    }
}
