internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Foundation
internal import Testing

@testable import AskSession

@Suite("Inter-session peer auto-acceptance config gate and verified ask-process boundary")
struct PeerAcceptanceTests {
    private final class RecordedUpdates: Sendable {
        let items = Lock<[ConversationUpdate]>([])
        func append(_ update: ConversationUpdate) { items.withLock { $0.append(update) } }
        var snapshot: [ConversationUpdate] { items.withLock { $0 } }
    }

    private func makePeerPair(sameWorkspace: Bool) async throws -> (
        root: URL,
        first: AgentConversation,
        second: AgentConversation,
        secondUpdates: RecordedUpdates
    ) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ask-accept-\(UUID().uuidString.prefix(8))")
        let workA = root.appending(path: "work-a").path
        let workB = sameWorkspace ? workA : root.appending(path: "work-b").path
        try FileManager.default.createDirectory(atPath: workA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: workB, withIntermediateDirectories: true)
        let env = [
            "HOME": root.path,
            "XDG_CONFIG_HOME": root.appending(path: "cfg").path,
            "XDG_STATE_HOME": root.appending(path: "st").path,
            "ANTHROPIC_API_KEY": "test-key",
            "PATH": "/usr/bin:/bin"
        ]
        func makeConv(at workspace: String) async throws -> (AgentConversation, RecordedUpdates) {
            let source = ConfigurationSource(
                workingDirectory: workspace,
                flags: .init(model: "claude-test-1", provider: "anthropic"),
                environment: env
            )
            let settings = try await source.load(allowNetwork: false)
            let dir = SessionDirectory(project: workspace, environment: env)
            let jobs = JobTable(environment: env)
            let conv = AgentConversation(
                directory: dir,
                settings: settings,
                source: source,
                jobs: jobs,
                mcp: MCPHub(environment: env, transport: MCPHub.standardTransport(inheriting: env, jobs: jobs)),
                makeLoop: { _, _ in throw CancellationError() }
            )
            let updates = RecordedUpdates()
            conv.startPeerMesh { item in updates.append(item) }
            return (conv, updates)
        }
        let (first, _) = try await makeConv(at: workA)
        let (second, secondUpdates) = try await makeConv(at: workB)
        return (root, first, second, secondUpdates)
    }

    @Test
    func
        `threads.acceptPeerMessages auto-accepts verified local ask peers across workspaces while rejecting unverified callers`()
        async throws
    {
        #expect(
            PeerSecurityGate.isPeerBoundaryCleared(
                sameBoundary: 1,
                peerAccepted: 1,
                acceptAllAskPeers: 1,
                peerVerifiedAsk: 0
            ) == 0
        )
        #expect(
            PeerSecurityGate.isPeerBoundaryCleared(
                sameBoundary: 0,
                peerAccepted: 0,
                acceptAllAskPeers: 1,
                peerVerifiedAsk: 1
            ) == 1
        )

        let (root, first, second, secondUpdates) = try await makePeerPair(sameWorkspace: false)
        defer {
            first.stopPeerMesh()
            second.stopPeerMesh()
            try? FileManager.default.removeItem(at: root)
        }

        second.current.withLock { $0.settings.configuration.threads.value.acceptPeerMessages = true }
        first.threads.beginRun(nil, prompt: "cross-repo broadcast")
        let outcome = first.sendPeerMessage(
            "auto accepted via config",
            to: "@\(second.peers.peerID)",
            from: nil,
            isPerson: false
        )
        if case .delivered(_, let delivery) = outcome {
            #expect(delivery == .woke)
        } else {
            Issue.record("expected .woke when threads.acceptPeerMessages is true for verified ask peer, got \(outcome)")
        }
        #expect(second.peers.heldMessages.isEmpty)
        let delivered = secondUpdates.snapshot.contains {
            if case .submitPrompt(let p) = $0 { p.contains("auto accepted via config") } else { false }
        }
        #expect(delivered)
    }

    @Test func `PeerInbox takeAllHeld drains only messages matching the exact (peerID, pid, pidVersion) triple`() {
        let inbox = PeerInbox(stateRoot: "/tmp")
        let matchPeer = PeerAuditToken.VerifiedPeer(
            euid: 501,
            pid: 4242,
            pidVersion: 7,
            signingSummary: "team:test/ask",
            isVerifiedAskProcess: true
        )
        let otherPID = PeerAuditToken.VerifiedPeer(
            euid: 501,
            pid: 9999,
            pidVersion: 7,
            signingSummary: "team:test/ask",
            isVerifiedAskProcess: true
        )
        let otherVersion = PeerAuditToken.VerifiedPeer(
            euid: 501,
            pid: 4242,
            pidVersion: 8,
            signingSummary: "team:test/ask",
            isVerifiedAskProcess: true
        )

        let idMatch1 = inbox.enqueueHeld(
            senderPeerID: "ABCD1234",
            verified: matchPeer,
            senderTitle: nil,
            senderWorkspace: "/tmp/a",
            targetRun: "main",
            text: "exact match"
        )
        let idOtherPeer = inbox.enqueueHeld(
            senderPeerID: "deadbeef",
            verified: matchPeer,
            senderTitle: nil,
            senderWorkspace: "/tmp/b",
            targetRun: "main",
            text: "different peer id"
        )
        let idOtherPID = inbox.enqueueHeld(
            senderPeerID: "abcd1234",
            verified: otherPID,
            senderTitle: nil,
            senderWorkspace: "/tmp/c",
            targetRun: "main",
            text: "different pid"
        )
        let idOtherVer = inbox.enqueueHeld(
            senderPeerID: "abcd1234",
            verified: otherVersion,
            senderTitle: nil,
            senderWorkspace: "/tmp/d",
            targetRun: "main",
            text: "different pidVersion"
        )
        #expect(idMatch1 != nil && idOtherPeer != nil && idOtherPID != nil && idOtherVer != nil)

        let drained = inbox.takeAllHeld(fromPeerID: "abcd1234", pid: 4242, pidVersion: 7)
        #expect(drained.map(\.text) == ["exact match"])
        #expect(inbox.heldMessages.map(\.text) == ["different peer id", "different pid", "different pidVersion"])
    }
}
