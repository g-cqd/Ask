internal import AemiJSON
internal import AemiKernel
internal import AskAgentCore
internal import AskGateway
internal import Contracts
internal import Darwin
internal import Foundation
internal import Synchronization

/// Non-blocking, kernel-authenticated (`LOCAL_PEERTOKEN`) `AF_UNIX` RPC endpoint for inter-session messaging.
final class PeerEndpoint: Sendable {
    struct Envelope: Codable, Sendable, Equatable {
        let senderPeerID: String
        let senderTitle: String?
        let senderWorkspace: String
        let senderGitCommonDir: String?
        let senderEncrypted: Bool
        let senderSandbox: PeerSecurityGate.SandboxSummary
        let targetRun: String
        let text: String
        let isPerson: Bool
        let hopCount: Int
    }

    struct SendFailure: Error, Sendable, Equatable {
        let reason: String
    }

    struct Receipt: Codable, Sendable, Equatable {
        let accepted: Bool
        let recipientID: String
        let recipientTitle: String?
        let recipientState: String
        let delivery: MessageOutcome.Delivery?
        let refusal: String?
    }

    private final class InFlightCounter: Sendable {
        let count = Lock<Int>(0)
    }

    static let maxFrameBytes = 16_384
    static let socketBufferBytes: Int32 = 65_536
    static let rpcTimeoutMilliseconds: Int32 = 250
    static let maxInFlight: Int = 4

    let peerID: String
    let directory: PeerDirectory
    private let leaseFD: Int32
    private let acceptor: SocketAcceptor
    private let inFlight = InFlightCounter()
    private let stopped = Atomic<Bool>(false)

    @Proof(.realizes, .tla("InterSessionMesh!ZeroDescriptorLeak"))
    init?(
        peerID: String,
        directory: PeerDirectory,
        handle: @escaping @Sendable (Envelope, PeerAuditToken.VerifiedPeer) -> Receipt
    ) {
        guard let lease = directory.acquireLease(peerID: peerID) else { return nil }
        let sockPath = directory.socketPath(for: peerID)
        guard let listener = try? UnixSocket.listen(at: sockPath) else {
            directory.remove(peerID: peerID, leaseFD: lease)
            return nil
        }
        Self.configureSocket(listener)
        let counter = inFlight
        guard
            let started = try? SocketAcceptor(
                listener: listener,
                accept: { client in
                    Self.configureSocket(client)
                    let admitted = counter.count.withLock { count -> Bool in
                        guard count < Self.maxInFlight else { return false }
                        count += 1
                        return true
                    }
                    guard admitted else {
                        Darwin.close(client)
                        return
                    }
                    defer {
                        counter.count.withLock { $0 = Swift.max(0, $0 - 1) }
                        Darwin.close(client)
                    }
                    Self.serveAccepted(client, handle: handle)
                }
            )
        else {
            directory.remove(peerID: peerID, leaseFD: lease)
            return nil
        }
        self.peerID = peerID
        self.directory = directory
        self.leaseFD = lease
        self.acceptor = started
    }

    func stop() {
        guard !stopped.exchange(true, ordering: .relaxed) else { return }
        acceptor.stop()
        directory.remove(peerID: peerID, leaseFD: leaseFD)
    }

    /// Sends `envelope` to `socketPath` with dual-end `LOCAL_PEERTOKEN` authentication and a 250 ms bounded non-blocking RPC.
    @Proof(.realizes, .tla("InterSessionMesh!NoMutualSendDeadlock"))
    static func send(_ envelope: Envelope, to socketPath: String) -> Result<Receipt, SendFailure> {
        guard envelope.text.utf8.count <= RunMessage.maximumInterSessionBytes else {
            return .failure(
                SendFailure(
                    reason: "Inter-session messages are capped at \(RunMessage.maximumInterSessionBytes) UTF-8 bytes."
                )
            )
        }
        guard let payload = try? AemiJSON.JSONEncoder().encodeToBytes(envelope),
            payload.count <= maxFrameBytes
        else {
            return .failure(SendFailure(reason: "Message envelope exceeds the \(maxFrameBytes)-byte wire frame cap."))
        }
        let fd = connectUnix(to: socketPath)
        guard fd >= 0 else {
            return .failure(SendFailure(reason: "Peer session socket at \(socketPath) could not be reached."))
        }
        defer { Darwin.close(fd) }
        configureSocket(fd)

        guard PeerAuditToken.verify(descriptor: fd) != nil else {
            return .failure(
                SendFailure(
                    reason: "Refused: recipient socket failed kernel LOCAL_PEERTOKEN / code-signature verification."
                )
            )
        }
        let deadline = deadlineAt(milliseconds: rpcTimeoutMilliseconds)
        guard writeFrame(payload, to: fd, deadline: deadline) else {
            return .failure(SendFailure(reason: "Timed out or lost connection sending message to peer session."))
        }
        guard let replyBytes = readFrame(from: fd, deadline: deadline),
            let receipt = try? AemiJSON.JSONDecoder().decode(Receipt.self, from: Data(replyBytes))
        else {
            return .failure(SendFailure(reason: "Peer session closed connection without a valid receipt."))
        }
        return .success(receipt)
    }

    private static func serveAccepted(
        _ client: Int32,
        handle: @Sendable (Envelope, PeerAuditToken.VerifiedPeer) -> Receipt
    ) {
        guard let verified = PeerAuditToken.verify(descriptor: client) else { return }
        let deadline = deadlineAt(milliseconds: rpcTimeoutMilliseconds)
        guard let requestBytes = readFrame(from: client, deadline: deadline),
            let envelope = try? AemiJSON.JSONDecoder().decode(Envelope.self, from: Data(requestBytes)),
            envelope.text.utf8.count <= RunMessage.maximumInterSessionBytes
        else { return }
        let receipt = handle(envelope, verified)
        guard let replyBytes = try? AemiJSON.JSONEncoder().encodeToBytes(receipt),
            replyBytes.count <= maxFrameBytes
        else { return }
        _ = writeFrame(replyBytes, to: client, deadline: deadline)
    }
}
