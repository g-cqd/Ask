internal import AemiTesting
internal import Synchronization
internal import Testing

@testable import AskSession

/// Each lapse is a test clock advanced past the limit's sleeper: nothing here waits for real time.
@Suite(.timeLimit(.minutes(1)))
struct DeadlineTests {
    @Test func `work that ends in time is its result`() async throws {
        let result = await Deadline.run(.seconds(5), clock: TestClock()) { 7 }
        #expect(try result.get() == 7)
    }

    @Test func `work still running at the limit is cancelled, and the result says it timed out`() async throws {
        let clock = TestClock()
        let idle = TestClock()  // never advanced: its sleep ends only when cancelled
        let cancelled = Mutex(false)
        let running = Task {
            await Deadline.run(.seconds(5), clock: clock) {
                do { try await idle.sleep(for: .seconds(3_600)) } catch {
                    cancelled.withLock { $0 = true }
                    throw error
                }
            }
        }
        try await clock.waitForSleepers(atLeast: 1)
        clock.advance(by: .seconds(5))
        let result = await running.value
        #expect(throws: Deadline.TimedOut.self) { try result.get() }
        #expect(cancelled.withLock { $0 })
    }

    @Test func `what the work throws is the result's failure`() async {
        struct Refused: Error {}
        let result = await Deadline.run(.seconds(5), clock: TestClock()) { throw Refused() }
        #expect(throws: Refused.self) { try result.get() }
    }
}
