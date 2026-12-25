internal import AemiKernel
internal import Contracts
internal import HTTPClient
internal import Network

extension AemiHTTPTransport {
    /// Generation-tracked `HTTPClient` pool that recycles dead connections on transport failures
    /// and reacts to macOS network path changes (`NWPathMonitor`) by immediately aborting sockets
    /// bound to the old route rather than waiting for long TCP or stream idle timeouts.
    final class ClientPool: Sendable {
        private struct InFlightEntry {
            let generation: UInt64
            let abort: @Sendable (String) -> Void
        }

        private struct State {
            var generation: UInt64 = 1
            var client: HTTPClient?
            var nextRequestID: UInt64 = 1
            var inFlight: [UInt64: InFlightEntry] = [:]
            var monitor: NWPathMonitor?
            var lastPath: NetworkPathSnapshot?
        }

        private let state = Lock(State())
        private let makeClient: @Sendable () -> HTTPClient
        private let monitorsNetwork: Bool

        init(monitorsNetwork: Bool = true, makeClient: @escaping @Sendable () -> HTTPClient) {
            self.monitorsNetwork = monitorsNetwork
            self.makeClient = makeClient
        }

        private func detachResources() -> (HTTPClient?, NWPathMonitor?) {
            state.withLock { current -> (HTTPClient?, NWPathMonitor?) in
                defer {
                    current.client = nil
                    current.monitor = nil
                    current.inFlight.removeAll()
                }
                return (current.client, current.monitor)
            }
        }

        deinit {
            let (client, monitor) = detachResources()
            monitor?.cancel()
            if let client { Task { await client.shutdown() } }
        }

        /// Whether a transport failure observed on `requestGeneration` should recycle the pool at `currentGeneration`.
        /// Only a failure on the active generation recycles the pool; stale concurrent failures from an
        /// already-recycled generation are no-ops, preventing redundant pool teardown.
        // @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
        @Proof(.realizes, .smt2("shouldRecyclePoolGeneration"))
        @Proof(.realizes, .tla("TransportHeadGate!NoZombieReuseAfterRecycle"))
        @Spec(
            requires: ["requestGeneration >= 1", "currentGeneration >= 1", "requestGeneration <= currentGeneration"],
            ensures: [
                "implies(requestGeneration == currentGeneration, result)",
                "implies(requestGeneration < currentGeneration, !result)"
            ]
        )
        static func shouldRecyclePoolGeneration(requestGeneration: Int, currentGeneration: Int) -> Bool {
            requestGeneration == currentGeneration
        }
        // @dl:enable near-clone

        /// Current pool generation (1-based, monotonically increasing on every recycle).
        var currentGeneration: UInt64 { state.withLock { $0.generation } }

        /// Acquires the current `HTTPClient` and its generation, lazily initializing the client and network monitor.
        func acquire() -> (client: HTTPClient, generation: UInt64) {
            let (result, monitorToStart) = state.withLock {
                current -> ((HTTPClient, UInt64), NWPathMonitor?) in
                let client: HTTPClient
                if let existing = current.client {
                    client = existing
                } else {
                    client = makeClient()
                    current.client = client
                }
                var started: NWPathMonitor?
                if monitorsNetwork, current.monitor == nil {
                    let monitor = NWPathMonitor()
                    current.monitor = monitor
                    started = monitor
                }
                return ((client, current.generation), started)
            }
            if let monitorToStart {
                monitorToStart.pathUpdateHandler = { [weak self] path in
                    self?.handlePathUpdate(.from(path))
                }
                monitorToStart.start(queue: .global(qos: .utility))
            }
            return result
        }

        /// Registers an in-flight request so network-path transitions can abort it immediately with a retryable reason.
        func register(generation: UInt64, abort: @escaping @Sendable (String) -> Void) -> UInt64 {
            state.withLock { current in
                let id = current.nextRequestID
                current.nextRequestID &+= 1
                current.inFlight[id] = InFlightEntry(generation: generation, abort: abort)
                return id
            }
        }

        /// Removes a finished in-flight request registration.
        func unregister(_ id: UInt64) {
            state.withLock { _ = $0.inFlight.removeValue(forKey: id) }
        }

        /// Recycles the pooled `HTTPClient`, rotating to a fresh generation and shutting down the old client.
        /// - Parameters:
        ///   - failedGeneration: When non-nil, only recycles if the pool is still on that generation (idempotent).
        ///   - abortReason: When non-nil, immediately aborts all in-flight requests from the retired generation(s).
        @Proof(.realizes, .tla("TransportHeadGate!NoZombieReuseAfterRecycle"))
        @Proof(.realizes, .tla("TransportHeadGate!NetworkChangeAbortsStaleInFlight"))
        func recycle(ifOnGeneration failedGeneration: UInt64? = nil, abortReason: String? = nil) {
            let (retiredClient, aborts) = state.withLock {
                current -> (HTTPClient?, [@Sendable (String) -> Void]) in
                if let failedGeneration {
                    let req = Int(clamping: failedGeneration)
                    let cur = Int(clamping: current.generation)
                    guard req <= cur, Self.shouldRecyclePoolGeneration(requestGeneration: req, currentGeneration: cur)
                    else { return (nil, []) }
                }
                let retiredGeneration = current.generation
                current.generation &+= 1
                let oldClient = current.client
                current.client = nil
                var victims: [@Sendable (String) -> Void] = []
                if abortReason != nil {
                    for (id, entry) in current.inFlight where entry.generation <= retiredGeneration {
                        victims.append(entry.abort)
                        current.inFlight.removeValue(forKey: id)
                    }
                }
                return (oldClient, victims)
            }
            if let abortReason {
                for abort in aborts { abort(abortReason) }
            }
            if let retiredClient {
                Task { await retiredClient.shutdown() }
            }
        }

        /// Processes a network path snapshot update, recycling connections and aborting stale streams when the route breaks.
        func handlePathUpdate(_ snapshot: NetworkPathSnapshot) {
            let transition = state.withLock { current -> NetworkPathTransition in
                let change = NetworkPathChange.transition(from: current.lastPath, to: snapshot)
                current.lastPath = snapshot
                return change
            }
            switch transition {
                case .unchanged: break
                case .lost:
                    recycle(abortReason: "network offline")
                case .restored:
                    recycle(abortReason: nil)
                case .switched(let from, let to):
                    recycle(abortReason: "network changed (\(from) → \(to))")
            }
        }

        /// Stops network monitoring and shuts down the active client cleanly.
        func shutdown() async {
            let (oldClient, monitor) = detachResources()
            monitor?.cancel()
            if let oldClient { await oldClient.shutdown() }
        }
    }
}
