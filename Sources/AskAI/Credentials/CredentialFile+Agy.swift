// @dl:disable near-clone -- typed record accessors mirror the other providers' over the shared transactional key-path implementation
/// Antigravity's sign-in beside the other providers' records, through the same transactions.
extension CredentialFile {
    /// The stored Antigravity credentials, or nil when there are none.
    /// - Throws: ``CredentialFileError/exposed(path:mode:)`` or ``CredentialFileError/damaged(path:)``.
    public func loadAgy(connection: ConnectionRecord? = nil) throws(CredentialFileError) -> AgyCredentials? {
        try load(\.agy, connection: connection)
    }

    /// Stores Antigravity credentials, replacing any, whole, and keeping every other provider's.
    /// - Throws: ``CredentialFileError/io(path:errno:)``, or ``CredentialFileError/damaged(path:)``, which is never overwritten.
    public func saveAgy(_ credentials: AgyCredentials) throws(CredentialFileError) { try save(\.agy, credentials) }

    /// Stores `credentials` only if the stored ones are still `expected`.
    /// - Returns: false when they changed or were removed meanwhile, and nothing was written.
    /// - Throws: as ``saveAgy(_:)``.
    public func saveAgy(
        _ credentials: AgyCredentials,
        ifStill expected: AgyCredentials,
        connection: ConnectionRecord? = nil
    ) throws(CredentialFileError) -> Bool {
        try replace(\.agy, with: credentials, ifStill: expected, connection: connection)
    }

    /// Removes Antigravity's credentials, keeping every other provider's. Nothing stored is not an error.
    /// - Throws: as ``saveAgy(_:)``.
    public func removeAgy() throws(CredentialFileError) { try clear(\.agy) }
}
// @dl:enable near-clone
