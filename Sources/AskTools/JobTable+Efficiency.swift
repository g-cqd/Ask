internal import Synchronization

/// Idle `job(status)` poll streak tracking and recent `swift build` detection for build-once/test-many reminders.
extension JobTable {
    /// Records a `job(status)` poll on `id` (`printed == true` resets the idle streak) and returns the idle streak count.
    func recordStatusPoll(for id: String, printed: Bool) -> Int {
        statusPollStreaks.withLock { streaks in
            if printed {
                streaks[id] = 0
                return 0
            }
            let next = (streaks[id] ?? 0) + 1
            streaks[id] = next
            return next
        }
    }

    func resetStatusPolls(for id: String) {
        statusPollStreaks.withLock { $0[id] = nil }
    }

    func noteSwiftBuild(in directory: String, at instant: ContinuousClock.Instant) {
        recentSwiftBuilds.withLock { $0[directory] = instant }
    }

    func hadRecentSwiftBuild(in directory: String, now: ContinuousClock.Instant, within window: Duration = .seconds(90))
        -> Bool
    {
        recentSwiftBuilds.withLock { builds in
            guard let last = builds[directory] else { return false }
            return now - last <= window
        }
    }
}
