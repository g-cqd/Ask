/// Copilot sign-ins stored before ask recorded the GitHub login, named after the fact.
extension CredentialFile {
    /// Records the GitHub login of a stored Copilot sign-in that has none, asking GitHub once with its own grant, so a later
    /// sign-in to the same account refreshes it instead of becoming a second connection. Nothing changes when the sign-in already
    /// has a login, when GitHub does not say, or when the sign-in changed meanwhile.
    /// - Returns: the stored sign-in's login, if it has or now has one.
    @discardableResult
    public func recordCopilotLogin(
        connection: ConnectionRecord? = nil,
        using client: CopilotAuthClient,
        version: CopilotClientVersion
    ) async -> String? {
        guard let stored = try? loadCopilot(connection: connection) else { return nil }
        if let login = stored.accountLogin { return login }
        guard let login = await client.accountLogin(grant: stored.githubToken, version: version) else { return nil }
        var named = stored
        named.accountLogin = login
        guard (try? saveCopilot(named, ifStill: stored, connection: connection)) == true else { return nil }
        return login
    }
}
