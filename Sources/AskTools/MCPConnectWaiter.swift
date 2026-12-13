internal import Contracts
internal import Synchronization

/// A continuation resumed once, by whichever comes first: the servers settling, the wait's limit, or the turn being cancelled
/// (``MCPHub/connect(waitingAtMost:)``).
///
/// Tracks `released` alongside `continuation` so `release()` happening before `hold(_:)` resumes immediately instead of
/// stranding the caller (``MCPFirstNeed`` TLA+ model).
final class MCPConnectWaiter: Sendable {
    private struct State {
        var continuation: CheckedContinuation<Void, Never>?
        var released = false
    }

    private let state = Mutex(State())

    @Proof(.realizes, .tla("MCPFirstNeed!NoLostWakeup"), note: "resumes immediately if release() already fired")
    @Proof(.realizes, .tla("MCPFirstNeed!NoDoubleResume"), note: "continuation resumed at most once")
    func hold(_ held: CheckedContinuation<Void, Never>) {
        let resumeNow = state.withLock { state -> Bool in
            if state.released { return true }
            state.continuation = held
            return false
        }
        if resumeNow { held.resume() }
    }

    @Proof(
        .realizes,
        .tla("MCPFirstNeed!WaiterSettledInvariant"),
        note: "sets released latch and takes continuation atomically"
    )
    func release() {
        let continuation = state.withLock { state -> CheckedContinuation<Void, Never>? in
            state.released = true
            return state.continuation.take()
        }
        continuation?.resume()
    }
}
