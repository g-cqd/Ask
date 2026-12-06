import Foundation

extension ConnectionRegistry {
    /// Stores `signIn` in the connection `record`, which must be of its kind, only while its registration still matches; a changed or
    /// unknown account needs `replaceAccount`.
    /// - Throws: ``ConnectionError`` when the connection changed or holds another account, or a file or lock error.
    public func save(_ signIn: SubscriptionSignIn, for record: ConnectionRecord, replaceAccount: Bool = false) throws {
        guard record.provider == signIn.kind else { throw ConnectionError.changed(record.name) }
        try install(record, identity: signIn.recordedIdentity, replaceAccount: replaceAccount) {
            signIn.write(into: &$0)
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
