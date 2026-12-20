internal import AskAI
internal import Foundation

/// The sign-ins that end in an account the provider keeps: Claude's, Codex's, Antigravity's and Copilot's.
extension AccountLogin {
    func claude() async throws -> ClaudeCredentials {
        // @dl:accept -- Claude's and Antigravity's sign-ins are twins over different credentials and endpoints: show a link, ask for the pasted code, exchange it
        let pending = PendingSignIn.begin()
        interaction.say("Open this URL and sign in:\n\n  \(pending.url)\n")
        guard let pasted = await interaction.ask("Then paste the code it shows (code#state):", secret: false) else {
            throw Failure.nothingEntered
        }
        return try await ClaudeAuthClient(transport: transport)
            .complete(pending, pasted: pasted, now: Date().timeIntervalSince1970)
    }

    func codex(device: Bool) async throws -> CodexCredentials {
        if device {
            return try await SignInRunner(clock: ContinuousClock())
                .run(CodexDeviceSignIn(transport: transport), show: self.show)
        }
        return try await CodexBrowserSignIn(transport: transport)
            .run(show: self.show, paste: { await interaction.ask("Paste the address here:", secret: false) })
    }

    /// The Antigravity sign-in, for the user's own Google account (ADR-0073). The application's client secret is decoded
    /// from the bundled obfuscated payload (falling back to any installed `agy` binary if rotated) and confirmed with Google
    /// before any URL is shown, so nobody signs in only to be refused afterwards. It is never printed.
    func agy() async throws -> AgyCredentials {
        let secret = try await resolvedClientSecret(transport: transport)
        let pending = AgyPendingSignIn.begin()
        interaction.say("Open this URL and sign in with the Google account to use:\n\n  \(pending.url)\n")
        guard let pasted = await interaction.ask("Then paste the code it shows:", secret: false) else {
            throw Failure.nothingEntered
        }
        return try await AgyAuthClient(transport: transport)
            .complete(pending, pasted: pasted, secret: secret, now: Date().timeIntervalSince1970)
    }

    /// GitHub's device approval for Copilot; `file` is where the client versions it names are kept.
    func copilot(file: CredentialFile) async throws -> CopilotCredentials {
        let versions = CopilotVersions(beside: file, transport: transport)
        let credentials = try await SignInRunner(clock: ContinuousClock())
            .run(CopilotDeviceSignIn(transport: transport, versions: versions), show: self.show)
        // A sign-in stored before logins were recorded is named first, so signing in to that account again refreshes it.
        await file.recordCopilotLogin(
            using: CopilotAuthClient(transport: transport),
            version: await versions.current(now: Date().timeIntervalSince1970)
        )
        return credentials
    }

    /// Mistral Vibe CLI OIDC subscription sign-in (`auth.mistral.ai` PKCE + `:8766` loopback/paste + workspace discovery).
    func mistralVibe() async throws -> MistralVibeCredentials {
        let wanted = environment["VIBE_CLI_OIDC_WORKSPACE_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await MistralVibeBrowserSignIn(
            transport: transport,
            wantedWorkspaceID: wanted?.isEmpty == false ? wanted : nil
        )
        .run(show: self.show, paste: { await interaction.ask("Paste the full redirect URL here:", secret: false) })
    }

    /// Stores `signIn` where its placement says (another account than the one signed in becomes its own connection), notes any
    /// other sign-in that holds the same account, and says who is signed in.
    func signedIn(
        _ signIn: SubscriptionSignIn,
        named connection: ConnectionRecord?,
        file: CredentialFile,
        replace: Bool
    )
        throws -> String
    {
        let placement = try store(signIn, named: connection, file: file, replace: replace)
        if let identity = signIn.identity {
            NamedConnections.reportSharedAccount(identity, connection: placement.connection)
        }
        let (service, who, hint): (String, String?, String) =
            switch signIn {
                case .claude(let credentials): ("Claude", credentials.accountEmail, "")
                case .codex: ("Codex", nil, "")
                case .agy(let credentials): ("Antigravity", credentials.accountEmail, "")
                case .copilot(let credentials):
                    ("Copilot (VS Code-style, experimental)", credentials.accountLogin, " Choose a model with /model.")
                case .mistralVibe(let credentials):
                    ("Mistral Vibe", credentials.accountEmail, " Choose a model with /model.")
            }
        return "Signed in to \(service)\(who.map { " as \($0)" } ?? "")." + hint + placement.note
    }
}
