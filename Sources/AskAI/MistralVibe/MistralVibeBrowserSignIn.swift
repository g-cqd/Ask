public import Foundation

/// Browser OIDC sign-in for Mistral Vibe: discovers `auth.mistral.ai` endpoints, binds `127.0.0.1:8766/callback`
/// (falling back to a pasted redirect URL when port 8766 is taken), exchanges PKCE + code, and discovers the tenant.
public struct MistralVibeBrowserSignIn: Sendable {
    private let auth: MistralVibeAuthClient
    private let now: @Sendable () -> Double
    private let bind: @Sendable (UInt16) throws(LoopbackError) -> LoopbackListener
    private let wantedWorkspaceID: String?

    public init(
        transport: any HTTPTransport,
        now: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 },
        bind: @escaping @Sendable (UInt16) throws(LoopbackError) -> LoopbackListener = {
            try LoopbackListener.bind(port: $0)
        },
        wantedWorkspaceID: String? = nil
    ) {
        auth = MistralVibeAuthClient(transport: transport)
        self.now = now
        self.bind = bind
        self.wantedWorkspaceID = wantedWorkspaceID
    }

    public func run(show: @Sendable (SignInPrompt) -> Void, paste: @Sendable () async -> String?)
        async throws(SignInError) -> MistralVibeCredentials
    {
        let endpoints = try await auth.discoverEndpoints()
        let pkce = PKCE.generate()
        let state = SignInState.random()
        let nonce = SignInState.random()
        let listener = try? bind(MistralVibeProtocol.callbackPort)
        guard
            let link = MistralVibeOAuth.authorizeURL(
                endpoints: endpoints,
                state: state,
                nonce: nonce,
                challenge: pkce.challenge
            )
        else { throw .invalidResponse("authorize address") }
        let how =
            listener == nil
            ? "Sign in, then paste the full redirect URL (starting with \(MistralVibeProtocol.redirectURI))."
            : "Open the address above in a browser and sign in; ask continues by itself when you are done."
        show(SignInPrompt(url: link, instructions: how))
        let code: String
        if let listener {
            code = try await listener.authorization(path: MistralVibeProtocol.callbackPath, state: state)
        } else {
            guard let pasted = await paste() else { throw .cancelled }
            guard let accepted = MistralVibeOAuth.authorizationCode(fromPasted: pasted, expectedState: state) else {
                throw .invalidResponse("pasted address")
            }
            code = accepted
        }
        return try await auth.exchange(
            endpoints: endpoints,
            code: code,
            verifier: pkce.verifier,
            nonce: nonce,
            now: now(),
            wantedWorkspaceID: wantedWorkspaceID
        )
    }
}
