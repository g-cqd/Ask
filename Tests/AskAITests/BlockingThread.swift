internal import Darwin
internal import Foundation

/// Blocking socket work for loopback fixtures, run on a thread of its own and never on Swift's cooperative pool.
///
/// The pool has one thread per core. A fixture parked in `accept()` or `read()` on one of them holds it until a peer
/// arrives, and Swift Testing runs suites in parallel: on a three-core CI runner a few servers waiting for their clients
/// took every pool thread, so no client could run to connect, and the macOS test jobs hung until the 60-minute limit.
enum BlockingThread {
    /// Runs `body` on a new thread and returns its result to the caller.
    static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let thread = Thread { continuation.resume(with: Result { try body() }) }
            thread.name = "AskAITests.loopback"
            thread.start()
        }
    }

    /// As ``run(_:)`` for work that cannot fail.
    static func run<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            let thread = Thread { continuation.resume(returning: body()) }
            thread.name = "AskAITests.loopback"
            thread.start()
        }
    }

    /// Accepts one connection on `listenFD`, waiting at most `seconds`: a server no client reaches gives up instead of
    /// holding its thread for the rest of the run. The accepted socket's reads time out after `seconds` too.
    static func accept(_ listenFD: Int32, seconds: Int = 30) -> Int32? {
        var ready = pollfd(fd: listenFD, events: Int16(POLLIN), revents: 0)
        guard unsafe poll(&ready, 1, Int32(seconds * 1_000)) > 0, ready.revents & Int16(POLLIN) != 0 else { return nil }
        let client = Darwin.accept(listenFD, nil, nil)
        guard client >= 0 else { return nil }
        var limit = timeval(tv_sec: seconds, tv_usec: 0)
        unsafe setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
        return client
    }
}
