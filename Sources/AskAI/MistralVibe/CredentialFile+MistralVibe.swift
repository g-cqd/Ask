// @dl:accept -- typed record accessors mirror the other providers' over the shared transactional key-path implementation
extension CredentialFile {
    public func loadMistralVibe(connection: ConnectionRecord? = nil)
        throws(CredentialFileError) -> MistralVibeCredentials?
    {
        try load(\.mistralVibe, connection: connection)
    }

    public func saveMistralVibe(_ value: MistralVibeCredentials) throws(CredentialFileError) {
        try save(\.mistralVibe, value)
    }

    public func saveMistralVibe(
        _ value: MistralVibeCredentials,
        ifStill expected: MistralVibeCredentials,
        connection: ConnectionRecord? = nil
    ) throws(CredentialFileError) -> Bool {
        try replace(\.mistralVibe, with: value, ifStill: expected, connection: connection)
    }
}
