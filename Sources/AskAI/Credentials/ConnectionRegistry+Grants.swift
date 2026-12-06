import Foundation

extension ConnectionRegistry {
    /// Commits a new Codex grant only while registration still matches; a changed remote account needs consent.
    public func saveCodex(_ credentials: CodexCredentials, for record: ConnectionRecord, replaceAccount: Bool = false)
        throws
    {
        guard record.provider == .codex else { throw ConnectionError.changed(record.name) }
        try install(record, identity: credentials.accountID, replaceAccount: replaceAccount) { $0.codex = credentials }
    }

    /// Commits a new Claude grant only while registration still matches; a changed or unknown account needs consent.
    public func saveClaude(_ credentials: ClaudeCredentials, for record: ConnectionRecord, replaceAccount: Bool = false)
        throws
    {
        guard record.provider == .anthropic else { throw ConnectionError.changed(record.name) }
        try install(record, identity: credentials.accountEmail, replaceAccount: replaceAccount) {
            $0.claude = credentials
        }
    }

    /// Commits a new Antigravity grant only while registration still matches; a changed or unknown account needs consent.
    public func saveAgy(_ credentials: AgyCredentials, for record: ConnectionRecord, replaceAccount: Bool = false)
        throws
    {
        guard record.provider == .agy else { throw ConnectionError.changed(record.name) }
        try install(record, identity: credentials.accountEmail, replaceAccount: replaceAccount) {
            $0.agy = credentials
        }
    }

    /// Commits a new Copilot grant only while registration still matches; a changed account needs consent.
    public func saveCopilot(
        _ credentials: CopilotCredentials,
        for record: ConnectionRecord,
        replaceAccount: Bool = false
    ) throws {
        guard record.provider == .copilot else { throw ConnectionError.changed(record.name) }
        try install(record, identity: credentials.githubToken, replaceAccount: replaceAccount) {
            $0.copilot = credentials
        }
    }

    private func install(
        _ record: ConnectionRecord,
        identity: String?,
        replaceAccount: Bool,
        _ grant: (inout StoredCredentials) -> Void
    ) throws {
        try locked {
            let error: ConnectionError? = try credentials(for: record)
                .transact(creating: false) { stored in
                    guard var current = stored.connection, current.id == record.id, !current.removed,
                        current.authorizationID == record.authorizationID, current.provider == record.provider
                    else { return (.changed(record.name), false) }
                    let changesAccount =
                        current.authenticatedBefore && (identity == nil || current.accountIdentity != identity)
                    guard !changesAccount || replaceAccount else { return (.replacementRequired(current.name), false) }
                    if changesAccount { current.authorizationID = UUID() }
                    current.accountIdentity = identity
                    current.authenticatedBefore = true
                    stored.connection = current
                    grant(&stored)
                    return (nil, true)
                }
            if let error { throw error }
        }
    }
}
