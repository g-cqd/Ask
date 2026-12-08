internal import AemiRuntime

/// Streams responses from Cloud Code for an Antigravity account through ``AgyExchange`` and ``ProviderStream``.
public struct AgyClient: Sendable {
    private let transport: any HTTPTransport
    private let conversation: AgyConversation
    private let versions: AgyVersions?

    /// A client sending through `transport`, tracking per-conversation trajectory state in `conversation`.
    public init(
        transport: any HTTPTransport,
        conversation: AgyConversation = AgyConversation(),
        versions: AgyVersions? = nil
    ) {
        self.transport = transport
        self.conversation = conversation
        self.versions = versions
    }

    /// Sends `request` under `session` and streams the response's events.
    public func stream(
        _ request: ModelRequest,
        session: AgySession,
        version: String = AgyVersions.known,
        modelEnum: String? = nil
    ) -> AsyncThrowingStream<ModelEvent, any Error> {
        if let thinking = request.thinking {
            switch thinking {
                case .effort: break
                case .disabled, .betweenTools, .budget, .adaptive:
                    return ThinkingError.unsupportedProtocol("Antigravity").failedStream
            }
        }
        let turn = conversation.nextTurn(model: request.model, modelEnum: modelEnum)
        let exchange = AgyExchange(session: session, turn: turn, version: version)
        guard let trajectoryID = conversation.claimACL() else {
            return ProviderStream.events(request, using: exchange, over: transport)
        }
        let transport = transport
        let versions = versions
        return .producing { yield in
            // Best-effort bounded trajectory ACL registration before the first turn; never stalls or blocks inference.
            _ = try? await withTimeLimit(.seconds(2)) {
                try await AgyCloudClient(transport: transport, versions: versions)
                    .writeTrajectoryACLs(accessToken: session.accessToken, trajectoryID: trajectoryID, version: version)
            }
            try Task.checkCancellation()
            for try await event in ProviderStream.events(request, using: exchange, over: transport) {
                yield(event)
            }
        }
    }
}
