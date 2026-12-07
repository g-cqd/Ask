internal import Synchronization

/// Waiting for work that may never end, and may not end when cancelled either: a framework call that stalls.
enum BoundedWait {
    /// What `work` returns, or nil once `limit` has passed or the caller is cancelled. `work` is then cancelled and left to end on
    /// its own: the caller does not wait for it. Use ``withTimeLimit`` for work that ends when cancelled; this is for work that
    /// might not.
    static func value<T: Sendable>(atMost limit: Duration, of work: @escaping @Sendable () async -> T) async -> T? {
        let task = Task(operation: work)
        let answer = Answer<T>()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                answer.wait(continuation)
                let timer = Task {
                    try? await Task.sleep(for: limit)
                    task.cancel()
                    answer.give(nil)
                }
                Task {
                    let value = await task.value
                    timer.cancel()
                    answer.give(value)
                }
                if Task.isCancelled {
                    task.cancel()
                    answer.give(nil)
                }
            }
        } onCancel: {
            task.cancel()
            answer.give(nil)
        }
    }

    /// The one answer a wait gets: the first given, whoever gives it; the others are dropped.
    private final class Answer<T: Sendable>: Sendable {
        private let state = Mutex<(waiting: CheckedContinuation<T?, Never>?, given: T??)>((nil, nil))

        /// Starts waiting; an answer given before the wait began is the answer.
        func wait(_ continuation: CheckedContinuation<T?, Never>) {
            let early = state.withLock { state -> T?? in
                guard let given = state.given else {
                    state.waiting = continuation
                    return nil
                }
                return given
            }
            if let early { continuation.resume(returning: early) }
        }

        func give(_ value: T?) {
            let waiting = state.withLock { state -> CheckedContinuation<T?, Never>? in
                guard state.given == nil else { return nil }
                state.given = .some(value)
                defer { state.waiting = nil }
                return state.waiting
            }
            waiting?.resume(returning: value)
        }
    }
}
