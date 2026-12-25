internal import AemiKernel
internal import Contracts
internal import Foundation
internal import HTTPClient
internal import HTTPCore

extension AemiHTTPTransport {
    /// Stores the first transport-initiated abort reason (network change, offline, or mid-stream stall).
    final class AbortReasonBox: Sendable {
        private let reason = Lock<String?>(nil)
        var value: String? { reason.withLock { $0 } }
        func setIfUnset(_ text: String) {
            reason.withLock { if $0 == nil { $0 = text } }
        }
    }

    private final class ActivityClock: Sendable {
        private let state = Lock<(last: ContinuousClock.Instant, started: Bool)>((.now, false))

        func touch() { state.withLock { $0 = (.now, true) } }

        func snapshot() -> (last: ContinuousClock.Instant, started: Bool) { state.withLock { $0 } }
    }

    static func pump(
        _ response: HTTPClientStreamingResponse,
        coding: GzipStreamDecoder.Coding?,
        limit: Int,
        idleTimeout: Duration,
        onStall: @escaping @Sendable (String) -> Void,
        into continuation: AsyncThrowingStream<[UInt8], any Error>.Continuation
    ) async throws {
        let activity = ActivityClock()
        let watchdog = Self.startIdleWatchdog(activity: activity, idleTimeout: idleTimeout, onStall: onStall)
        defer { watchdog?.cancel() }
        if let coding {
            var decoder = GzipStreamDecoder(coding: coding, limit: limit)
            while let chunk = try await response.next() {
                try Task.checkCancellation()
                activity.touch()
                let decoded = try decoder.feed(chunk)
                if !decoded.isEmpty { continuation.yield(decoded) }
            }
            try decoder.finish()
        } else {
            while let chunk = try await response.next() {
                try Task.checkCancellation()
                activity.touch()
                if !chunk.isEmpty { continuation.yield(chunk) }
            }
        }
        continuation.finish()
    }

    private static func startIdleWatchdog(
        activity: ActivityClock,
        idleTimeout: Duration,
        onStall: @escaping @Sendable (String) -> Void
    ) -> Task<Void, Never>? {
        guard idleTimeout > .zero else { return nil }
        return Task {
            while !Task.isCancelled {
                let (last, started) = activity.snapshot()
                let wait: Duration
                if started {
                    let elapsed = last.duration(to: .now)
                    if elapsed >= idleTimeout {
                        onStall("stream stalled (no data for \(Self.formatTimeout(idleTimeout)))")
                        return
                    }
                    wait = idleTimeout - elapsed
                } else {
                    wait = idleTimeout
                }
                do { try await Task.sleep(for: wait) } catch { return }
            }
        }
    }

    /// Race-free single-shot handoff between the streaming task and `send(_:)` awaiting the response head.
    final class HeadGate: Sendable {
        private enum State {
            case pending
            case waiting(CheckedContinuation<(Int, [String: String]), any Error>)
            case ready(Result<(Int, [String: String]), any Error>)
            case delivered
        }

        private let state = Lock<State>(.pending)

        /// Single-shot resolution gate predicate for `HeadGate` state tags:
        /// `0 = pending`, `1 = waiting`, `2 = ready`, `3 = delivered`.
        /// Only `pending` (0) or `waiting` (1) accepts a resolution, guaranteeing at-most-once settlement.
        // @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
        @Proof(.realizes, .smt2("headGateAcceptsResolution"))
        @Proof(.realizes, .tla("TransportHeadGate!HeadGateSingleSettlement"))
        @Spec(
            requires: ["stateTag >= 0", "stateTag <= 3"],
            ensures: [
                "implies(stateTag <= 1, result)",
                "implies(stateTag >= 2, !result)"
            ]
        )
        static func headGateAcceptsResolution(stateTag: Int) -> Bool {
            stateTag <= 1
        }
        // @dl:enable near-clone

        @Proof(.realizes, .tla("TransportHeadGate!HeadGateSingleSettlement"))
        @discardableResult
        func resolve(_ result: Result<(Int, [String: String]), any Error>) -> Bool {
            let outcome: (accepted: Bool, waiting: CheckedContinuation<(Int, [String: String]), any Error>?) =
                state.withLock { current in
                    switch current {
                        case .pending:
                            guard Self.headGateAcceptsResolution(stateTag: 0) else { return (false, nil) }
                            current = .ready(result)
                            return (true, nil)
                        case .waiting(let continuation):
                            guard Self.headGateAcceptsResolution(stateTag: 1) else { return (false, nil) }
                            current = .delivered
                            return (true, continuation)
                        case .ready:
                            _ = Self.headGateAcceptsResolution(stateTag: 2)
                            return (false, nil)
                        case .delivered:
                            _ = Self.headGateAcceptsResolution(stateTag: 3)
                            return (false, nil)
                    }
                }
            if let waiting = outcome.waiting { waiting.resume(with: result) }
            return outcome.accepted
        }

        @Proof(.realizes, .tla("TransportHeadGate!HeadGateSingleSettlement"))
        func wait(_ continuation: CheckedContinuation<(Int, [String: String]), any Error>) {
            let ready: Result<(Int, [String: String]), any Error>? = state.withLock { current in
                switch current {
                    case .pending:
                        current = .waiting(continuation)
                        return nil
                    case .ready(let result):
                        current = .delivered
                        return result
                    case .waiting, .delivered:
                        return nil
                }
            }
            if let ready { continuation.resume(with: ready) }
        }
    }
}
