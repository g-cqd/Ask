import Synchronization
import Testing

@testable import AskTools

/// A wait that ends on time even when the work does not: a stalled framework call that ignores cancellation, as AVFoundation's
/// decoder did once on a CI runner and held a test past its run's limit.
@Suite("A bounded wait answers on time, whatever the work does")
struct BoundedWaitTests {
    /// Work that ignores cancellation until the test lets it go.
    private final class Stall: Sendable {
        private let held = Mutex<UnsafeContinuation<Void, Never>?>(nil)
        private let released = Mutex(false)
        /// Yields once the work has begun, for a test to wait on instead of on a clock.
        let started: AsyncStream<Void>
        private let start: AsyncStream<Void>.Continuation

        init() { (started, start) = AsyncStream<Void>.makeStream() }

        deinit { start.finish() }

        func run() async -> Int {
            start.yield()
            await withUnsafeContinuation { continuation in
                let free = released.withLock { released -> Bool in
                    if !released { held.withLock { $0 = continuation } }
                    return released
                }
                if free { continuation.resume() }
            }
            return 7
        }

        func release() {
            let waiting = released.withLock { released -> UnsafeContinuation<Void, Never>? in
                released = true
                return held.withLock { held in
                    defer { held = nil }
                    return held
                }
            }
            waiting?.resume()
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func `work that ends in time gives its value`() async {
        #expect(await BoundedWait.value(atMost: .seconds(30)) { 42 } == 42)
    }

    /// The timer was stopped before the work's value was given, and a stopped timer still answered nil: one decode in a few hundred
    /// that ended in time was reported as not decoded within the limit, under load (the mutation run of 2026-12-07).
    @Test(.timeLimit(.minutes(1)))
    func `work that ends in time is never taken for work that ran out of time`() async {
        let timedOut = await withTaskGroup(of: Bool.self) { group in
            for _ in 0 ..< 10_000 {
                group.addTask { await BoundedWait.value(atMost: .seconds(3_600)) { 42 } == nil }
            }
            var count = 0
            for await answeredNil in group where answeredNil { count += 1 }
            return count
        }
        #expect(timedOut == 0)
    }

    @Test(.timeLimit(.minutes(1)))
    func `work that ignores cancellation is given up on at the limit`() async {
        let stall = Stall()
        defer { stall.release() }
        // The work is released only after the test: answering at all is answering without it.
        let value = await BoundedWait.value(atMost: .milliseconds(200)) { await stall.run() }
        #expect(value == nil)
    }

    @Test(.timeLimit(.minutes(1)))
    func `a cancelled caller stops waiting for work that ignores cancellation`() async {
        let stall = Stall()
        defer { stall.release() }
        let waiter = Task { await BoundedWait.value(atMost: .seconds(3_600)) { await stall.run() } }
        var began = stall.started.makeAsyncIterator()
        _ = await began.next()
        waiter.cancel()
        #expect(await waiter.value == nil)
    }
}
