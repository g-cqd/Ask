internal import Foundation

/// Request-driven OIDC refresh for Mistral Vibe under the cross-process lock, preserving rotated tokens on save failure.
public struct MistralVibeAccess: Sendable {
    private let unsaved = UnsavedRotation<MistralVibeCredentials>()
    public let file: CredentialFile
    public let connection: ConnectionRecord?
    private let client: MistralVibeAuthClient
    private let lockWait: Duration

    public init(
        file: CredentialFile,
        transport: any HTTPTransport,
        lockWait: Duration = .seconds(30),
        connection: ConnectionRecord? = nil
    ) {
        self.file = file
        self.connection = connection
        client = MistralVibeAuthClient(transport: transport)
        self.lockWait = lockWait
    }

    public func credentials(now: Double) async throws -> MistralVibeCredentials {
        settleUnsaved()
        let stored = try held()
        if !stored.needsRefresh(now: now) { return stored }
        let lock = try await CredentialLock.acquire(beside: file.url, wait: lockWait)
        defer { lock.release() }
        let current = try held()
        if !current.needsRefresh(now: now) { return current }
        let fresh = try await client.refresh(current, now: now)
        if connection != nil, fresh.subject != current.subject {
            throw SignInError.invalidResponse("Mistral Vibe account changed during refresh")
        }
        let onFile = unsaved.value?.stored ?? current
        do {
            let kept = try file.saveMistralVibe(fresh, ifStill: onFile, connection: connection)
            unsaved.clear()
            if kept { return fresh }
        } catch {
            unsaved.hold(fresh, replacing: onFile, because: "\(error)")
            return fresh
        }
        guard let latest = try file.loadMistralVibe(connection: connection), !latest.needsRefresh(now: now) else {
            throw SignInError.invalidResponse("Mistral Vibe account changed during refresh")
        }
        return try latest.validated()
    }

    private func held() throws -> MistralVibeCredentials {
        if let held = unsaved.value { return try held.current.validated() }
        guard let stored = try file.loadMistralVibe(connection: connection) else {
            throw SignInError.invalidResponse("Sign in with ask login mistral-vibe")
        }
        return try stored.validated()
    }

    private func settleUnsaved() {
        guard let held = unsaved.value else { return }
        if (try? file.saveMistralVibe(held.current, ifStill: held.stored, connection: connection)) != nil {
            unsaved.clear()
        }
    }
}
