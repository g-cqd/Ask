// @dl:accept -- typed record accessors intentionally mirror other providers over the shared transactional key-path implementation
extension CredentialFile {
    // @dl:accept -- typed record accessors mirror the other providers' over the shared transactional key-path implementation
    public func loadCopilot(connection: ConnectionRecord? = nil) throws(CredentialFileError) -> CopilotCredentials? {
        try load(\.copilot, connection: connection)
    }
    public func saveCopilot(_ value: CopilotCredentials) throws(CredentialFileError) { try save(\.copilot, value) }
    public func saveCopilot(
        _ value: CopilotCredentials,
        ifStill expected: CopilotCredentials,
        connection: ConnectionRecord? = nil
    )
        throws(CredentialFileError) -> Bool
    {
        try replace(\.copilot, with: value, ifStill: expected, connection: connection)
    }
}
