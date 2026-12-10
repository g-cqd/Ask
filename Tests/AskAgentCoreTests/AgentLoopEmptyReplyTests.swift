import AemiIO
import AskAI
import Foundation
import System
import Testing

@testable import AskAgentCore

/// Empty or thinking-only `end_turn` replies must not pollute session history, while still reporting usage.
@Suite("An empty end_turn reply does not pollute session history")
struct AgentLoopEmptyReplyTests {
    @Test func `an empty end_turn reply is not recorded in history while its response event is still emitted`()
        async throws
    {
        struct EmptyProvider: ModelProvider {
            func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
                AsyncThrowingStream { continuation in
                    continuation.yield(.messageStarted(id: "m", model: "x", usage: TokenUsage(input: 5)))
                    continuation.yield(.blockStarted(index: 0, .thinking))
                    continuation.yield(.thinkingDelta(index: 0, "hmm"))
                    continuation.yield(.signatureDelta(index: 0, "sig"))
                    continuation.yield(.blockStopped(index: 0))
                    continuation.yield(.messageDelta(stopReason: .endTurn, usage: TokenUsage(output: 3)))
                    continuation.yield(.messageStopped)
                    continuation.finish()
                }
            }
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "ask-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = SessionRecorder(
            try SessionFile.create(at: .init(directory.appending(path: "s.jsonl").path), durability: .none)
        )
        let loop = AgentLoop(
            provider: EmptyProvider(),
            tools: try ToolRegistry([]),
            settings: AgentSettings(model: "claude-x", maximumTokens: 1024, systemPrompt: [], maximumTurns: 4),
            context: ToolContext(workingDirectory: directory.path)
        )
        var responded = 0
        try await loop.run("Hi", in: file) { event in
            if case .responded = event { responded += 1 }
        }
        #expect(responded == 1)
        #expect(file.tree.entries.map(\.payload) == [.user("Hi")])
    }
}
