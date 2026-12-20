internal import AskAI
internal import AskAgentCore

/// Lightweight closure adapter wrapping any streaming client as a ``ModelProvider``.
struct ClosureModelProvider: ModelProvider {
    private let run: @Sendable (ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error>
    init(_ run: @escaping @Sendable (ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error>) { self.run = run }
    func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> { run(request) }
}
