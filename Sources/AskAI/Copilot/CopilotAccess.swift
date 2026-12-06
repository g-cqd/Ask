internal import Foundation

/// Request-driven refresh under the cross-process lock. Sign-out or replacement during refresh wins the CAS.
public struct CopilotAccess: Sendable {
    public let file: CredentialFile
    public let connection: ConnectionRecord?
    let client: CopilotAuthClient
    let versions: CopilotVersions
    public init(
        file: CredentialFile,
        transport: any HTTPTransport,
        versions: CopilotVersions? = nil,
        connection: ConnectionRecord? = nil
    ) {
        self.file = file
        self.connection = connection
        client = CopilotAuthClient(transport: transport)
        self.versions = versions ?? CopilotVersions(beside: file, transport: transport)
    }

    public func credentials(now: Double) async throws -> CopilotCredentials {
        let stored = try load()
        if stored.expiresAt > now + 30 { return stored }
        let lock = try await CredentialLock.acquire(beside: file.url, wait: .seconds(30))
        defer { lock.release() }
        let current = try load()
        if current.expiresAt > now + 30 { return current }
        var fresh = try await client.exchange(
            githubToken: current.githubToken,
            machineID: current.machineID,
            deviceID: current.deviceID,
            now: now,
            version: await versions.current(now: now)
        )
        // The exchange names no account: the one this grant was signed in as stays.
        fresh.accountLogin = current.accountLogin
        guard try file.saveCopilot(fresh, ifStill: current, connection: connection) else {
            guard let latest = try file.loadCopilot(connection: connection), latest.expiresAt > now + 30 else {
                throw SignInError.invalidResponse("Copilot account changed during refresh")
            }
            return try latest.validated()
        }
        return fresh
    }

    private func load() throws -> CopilotCredentials {
        guard let stored = try file.loadCopilot(connection: connection) else {
            throw SignInError.invalidResponse("Sign in with ask login copilot-vscode")
        }
        return try stored.validated()
    }
}
