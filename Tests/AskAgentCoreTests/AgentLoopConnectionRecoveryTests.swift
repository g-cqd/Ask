import AemiIO
import AemiKernel
import AskAI
import Foundation
import System
import Testing

@testable import AskAgentCore

/// Regression tests for fast network-change recovery, explicit ConnectionActivity lifecycle events,
/// early backoff wake on network path change, and accurate drop attempt numbering.
@Suite("Connection recovery, fast reconnect, and explicit connection phases")
struct AgentLoopConnectionRecoveryTests {
    private let directory = FileManager.default.temporaryDirectory.appending(
        path: "ask-conn-recovery-\(UUID().uuidString)"
    )

    private struct NetworkSwitchError: RetryAdvice, CustomStringConvertible {
        let text: String
        var isRetryable: Bool { true }
        var retryAfter: Duration? { nil }
        var isFastReconnect: Bool { true }
        var description: String { text }
    }

    private final class CustomErrorProvider: ModelProvider {
        private let state: Lock<[@Sendable () -> AsyncThrowingStream<ModelEvent, any Error>]>

        init(_ handlers: [@Sendable () -> AsyncThrowingStream<ModelEvent, any Error>]) {
            state = Lock(handlers)
        }

        func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
            let next = state.withLock { list in list.isEmpty ? nil : list.removeFirst() }
            return next?() ?? AsyncThrowingStream { $0.finish() }
        }
    }

    private final class PathChangeNetwork: NetworkPath {
        private let online: Bool
        private let waiter = Lock<CheckedContinuation<Void, Never>?>(nil)
        private let triggered = Lock(false)
        private let waitingSignal: AsyncStream<Void>.Continuation

        init(online: Bool = true, waitingSignal: AsyncStream<Void>.Continuation) {
            self.online = online
            self.waitingSignal = waitingSignal
        }

        func isSatisfied() async -> Bool { online }
        func waitUntilSatisfied(atMost limit: Duration) async -> Bool { true }

        func triggerChange() {
            let cont = waiter.withLock { $0.take() }
            triggered.withLock { $0 = true }
            cont?.resume()
        }

        func waitForPathChange() async {
            if triggered.withLock({ $0 }) { return }
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    let already = triggered.withLock { $0 }
                    if already {
                        continuation.resume()
                    } else {
                        waiter.withLock { $0 = continuation }
                        waitingSignal.yield()
                    }
                }
            } onCancel: {
                waiter.withLock { $0.take() }?.resume()
            }
        }
    }

    private func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func session() throws -> SessionRecorder {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return SessionRecorder(
            try SessionFile.create(at: .init(directory.appending(path: "s.jsonl").path), durability: .none)
        )
    }

    @Test func `network switch uses fast reconnect delay, resets connections, and emits explicit lifecycle phases`()
        async throws
    {
        defer { cleanup() }
        let clock = ImmediateClock()
        let resetCount = Lock(0)
        let provider = CustomErrorProvider([
            {
                AsyncThrowingStream {
                    $0.finish(throwing: NetworkSwitchError(text: "network changed (en0 → utun4)"))
                }
            },
            {
                AsyncThrowingStream {
                    $0.yield(.messageStarted(id: "m1", model: "m", usage: TokenUsage()))
                    $0.yield(.blockStarted(index: 0, .text))
                    $0.yield(.textDelta(index: 0, "back online"))
                    $0.yield(.blockStopped(index: 0))
                    $0.yield(.messageDelta(stopReason: .endTurn, usage: TokenUsage(output: 2)))
                    $0.yield(.messageStopped)
                    $0.finish()
                }
            }
        ])
        let loop = AgentLoop(
            provider: provider,
            tools: try ToolRegistry([]),
            settings: AgentSettings(model: "m", maximumTokens: 64, systemPrompt: [], maximumTurns: 4),
            context: ToolContext(workingDirectory: directory.path),
            retry: .standard,
            clock: clock,
            onConnectionReset: { resetCount.withLock { $0 += 1 } }
        )
        let events = Lock<[AgentEvent]>([])
        try await loop.run("go", in: try session()) { event in events.withLock { $0.append(event) } }

        #expect(clock.sleeps == [RetryPolicy.fastReconnectDelay])
        #expect(resetCount.withLock { $0 } == 1)
        let phases = events.withLock { $0 }
            .compactMap { event -> ConnectionActivity? in
                if case .connection(let activity) = event { return activity }
                return nil
            }
        #expect(
            phases == [
                .connecting(attempt: 1, of: 5, reason: nil),
                .connecting(attempt: 2, of: 5, reason: "network changed (en0 → utun4)"),
                .active
            ]
        )
    }

    @Test func `backoff sleep wakes early when network path changes instead of waiting out long delay`() async throws {
        defer { cleanup() }
        let waiting = AsyncStream<Void>.makeStream()
        let network = PathChangeNetwork(online: true, waitingSignal: waiting.continuation)
        let provider = ScriptedProvider([.transient(retryAfter: nil), .reply("recovered fast")])
        let loop = AgentLoop(
            provider: provider,
            tools: try ToolRegistry([]),
            settings: AgentSettings(model: "m", maximumTokens: 64, systemPrompt: [], maximumTurns: 4),
            context: ToolContext(workingDirectory: directory.path),
            retry: RetryPolicy(
                maximumAttempts: 3,
                baseDelay: .seconds(60),
                maximumDelay: .seconds(60),
                maximumRequestedDelay: .seconds(60)
            ),
            clock: ContinuousClock(),
            network: network
        )
        let started = ContinuousClock.now
        let trigger = Task {
            for await _ in waiting.stream {
                network.triggerChange()
                break
            }
        }
        try await loop.run("go", in: try session()) { _ in }
        trigger.cancel()
        waiting.continuation.finish()
        let elapsed = started.duration(to: .now)
        #expect(elapsed < .seconds(25), "expected early wake on path change, took \(elapsed)")
    }

    @Test func `recovering from offline resets connections and emits networkRestored before dialing`() async throws {
        defer { cleanup() }
        let network = FakeNetworkPath(online: [false, true])
        let resetCount = Lock(0)
        let provider = ScriptedProvider([.transient(retryAfter: nil), .reply("ok")])
        let loop = AgentLoop(
            provider: provider,
            tools: try ToolRegistry([]),
            settings: AgentSettings(model: "m", maximumTokens: 64, systemPrompt: [], maximumTurns: 4),
            context: ToolContext(workingDirectory: directory.path),
            retry: .standard,
            clock: ImmediateClock(),
            network: network,
            onConnectionReset: { resetCount.withLock { $0 += 1 } }
        )
        let events = Lock<[AgentEvent]>([])
        try await loop.run("go", in: try session()) { event in events.withLock { $0.append(event) } }

        #expect(resetCount.withLock { $0 } == 1)
        let phases = events.withLock { $0 }
            .compactMap { event -> ConnectionActivity? in
                if case .connection(let activity) = event { return activity }
                return nil
            }
        #expect(
            phases == [
                .connecting(attempt: 1, of: 5, reason: nil),
                .offline(reason: "overloaded"),
                .networkRestored(attempt: 1, of: 5),
                .connecting(attempt: 1, of: 5, reason: "network restored"),
                .active
            ]
        )
    }

    @Test func `repeated mid-stream drops report incrementing attempt numbers instead of repeating attempt 2`()
        async throws
    {
        defer { cleanup() }
        let provider = ScriptedProvider([
            .textThenTransient("part1 "),
            .textThenTransient("part2 "),
            .reply("done")
        ])
        let loop = AgentLoop(
            provider: provider,
            tools: try ToolRegistry([]),
            settings: AgentSettings(model: "m", maximumTokens: 64, systemPrompt: [], maximumTurns: 8),
            context: ToolContext(workingDirectory: directory.path),
            retry: .standard,
            clock: ImmediateClock()
        )
        let attempts = Lock<[Int]>([])
        try await loop.run("go", in: try session()) { event in
            if case .retrying(let attempt, _, _, _) = event {
                attempts.withLock { $0.append(attempt) }
            }
        }
        #expect(attempts.withLock { $0 } == [2, 3])
    }
}
