internal import AemiRuntime

/// Work with a time limit.
enum Deadline {
    struct TimedOut: Error, CustomStringConvertible { var description: String { "no answer in time" } }

    /// Runs `work`, giving up after `limit` on `clock`: its result, or ``TimedOut`` with `work` cancelled. A cancelled
    /// caller gets what `work` ends with when cancelled.
    static func run<T: Sendable>(
        _ limit: Duration,
        clock: some Clock<Duration> = ContinuousClock(),
        _ work: @escaping @Sendable () async throws -> T
    ) async -> Result<T, any Error> {
        do {
            return .success(try await withTimeLimit(limit, clock: clock, work))
        } catch is TimeLimitExceeded {
            return .failure(TimedOut())
        } catch {
            return .failure(error)
        }
    }
}
