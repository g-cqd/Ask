internal import AemiRuntime

/// Detached POSIX thread helper delegating to `AemiRuntime.LargeStack.spawn(stackSize:_:)` (which wraps
/// `AemiKernel.DetachedThread.start`).
enum DetachedThread {
    static func start(stackBytes: Int, _ work: @escaping @Sendable () -> Void) {
        _ = LargeStack.spawn(stackSize: stackBytes, work)
    }
}
