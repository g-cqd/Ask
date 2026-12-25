/// Timestamped connection phase held by ``ScreenState`` so the status bar renders live countdowns,
/// elapsed wait times, and explicit stall warnings deterministically from `state.statusNow`.
enum ConnectionPhaseState: Sendable, Equatable {
    case idle
    case connecting(attempt: Int, of: Int, since: ContinuousClock.Instant, reason: String?)
    case streaming(lastActivity: ContinuousClock.Instant)
    case retrying(attempt: Int, of: Int, retryAt: ContinuousClock.Instant, delay: Duration, reason: String)
    case offline(since: ContinuousClock.Instant, reason: String?)
    case networkRestored(attempt: Int, of: Int, since: ContinuousClock.Instant)
}
