internal import AemiKernel

/// Counts calls made from a `@Sendable` closure.
final class CallCounter: Sendable {
    private let value = Lock(0)
    var count: Int { value.withLock { $0 } }
    func bump() { value.withLock { $0 += 1 } }
}
