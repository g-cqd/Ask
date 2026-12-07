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

    @Test(.timeLimit(.minutes(1)))
    func `work that ignores cancellation is given up on at the limit`() async {
        let stall = Stall()
        defer { stall.release() }
        let started = ContinuousClock.now
        let value = await BoundedWait.value(atMost: .milliseconds(200)) { await stall.run() }
        #expect(value == nil)
        #expect(ContinuousClock.now - started < .seconds(20), "the wait ended at its limit, not when the work did")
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
