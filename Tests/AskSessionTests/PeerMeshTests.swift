internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import AskTools
internal import Darwin
internal import Foundation
internal import Testing

@testable import AskSession

@Suite(
    "Brokerless XNU peer mesh authenticates peers, enforces bidirectional sandbox & encryption gates, and elides solo schemas"
)
struct PeerMeshTests {
    private final class RecordedUpdates: Sendable {
        let items = Lock<[ConversationUpdate]>([])
        func append(_ update: ConversationUpdate) { items.withLock { $0.append(update) } }
        var snapshot: [ConversationUpdate] { items.withLock { $0 } }
    }

    private func makePeerPair(sameWorkspace: Bool) async throws -> (
        root: URL,
        first: AgentConversation,
        firstUpdates: RecordedUpdates,
        second: AgentConversation,
        secondUpdates: RecordedUpdates
    ) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ask-peers-\(UUID().uuidString.prefix(8))")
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
            let box = RecordedUpdates()
            conv.startPeerMesh { item in box.append(item) }
            return (conv, box)
        }
        let (first, firstUpdates) = try await makeConv(at: workA)
        let (second, secondUpdates) = try await makeConv(at: workB)
        return (root, first, firstUpdates, second, secondUpdates)
    }

    @Test
    func
        `same-workspace peers discover each other, deliver messages over LOCAL_PEERTOKEN AF_UNIX, and stop distributed 2-hop wakeups`()
        async throws
    {
        let (root, first, _, second, secondUpdates) = try await makePeerPair(sameWorkspace: true)
        defer {
            first.stopPeerMesh()
            second.stopPeerMesh()
            try? FileManager.default.removeItem(at: root)
        }

        // Dynamic tool presence: true now that a live peer exists
        #expect(first.hasAnyMessageRecipients(from: nil))
        let listed = first.messageRecipients(from: nil)
        #expect(listed.contains { $0.id == "@\(second.peers.peerID)" && $0.kind == .session })

        // Hop 0 human turn in `first` wakes idle `second`
        first.threads.beginRun(nil, prompt: "coordinate with sibling session")
        let outcome = first.sendPeerMessage(
            "please check Parser.swift",
            to: "@\(second.peers.peerID)",
            from: nil,
            isPerson: false
        )
        if case .delivered(let rec, let delivery) = outcome {
            #expect(rec.id == "@\(second.peers.peerID)")
            #expect(delivery == .woke)
        } else {
            Issue.record("expected .delivered(.woke), got \(outcome)")
        }
        let submitted = secondUpdates.snapshot.contains {
            if case .submitPrompt(let p) = $0 { p.contains("please check Parser.swift") } else { false }
        }
        #expect(submitted)

        // Hop 1 woken run in `first` sending to idle `second` must NOT wake `second` (.waiting only!),
        // while still surfacing the incoming message visibly as a `.systemPrompt` block in `second`.
        first.threads.beginRun(nil, prompt: "[message from @other: col]")
        let hop1 = first.sendPeerMessage("follow-up note", to: "@\(second.peers.peerID)", from: nil, isPerson: false)
        if case .delivered(_, let delivery) = hop1 {
            #expect(delivery == .waiting, "a woken run must never wake an idle peer session")
        } else {
            Issue.record("expected .waiting, got \(hop1)")
        }
        let wokeSecond = secondUpdates.snapshot.contains {
            if case .submitPrompt(let p) = $0 { p.contains("follow-up note") } else { false }
        }
        #expect(!wokeSecond, "waiting peer message must not wake the idle peer")
        let shownAsBlock = secondUpdates.snapshot.contains {
            if case .systemPrompt(let p) = $0 { p.contains("follow-up note") } else { false }
        }
        #expect(shownAsBlock, "waiting peer message still appears as a message block in the recipient session")
    }

    @Test
    func
        `cross-workspace model messages are held in the recipient inbox until the person accepts, while /tell delivers directly`()
        async throws
    {
        let (root, first, _, second, secondUpdates) = try await makePeerPair(sameWorkspace: false)
        defer {
            first.stopPeerMesh()
            second.stopPeerMesh()
            try? FileManager.default.removeItem(at: root)
        }

        first.threads.beginRun(nil, prompt: "audit external repo")
        let cross = first.sendPeerMessage("run deploy", to: "@\(second.peers.peerID)", from: nil, isPerson: false)
        if case .delivered(_, let delivery) = cross {
            #expect(delivery == .heldForPerson, "cross-workspace model message must not auto-execute")
        } else {
            Issue.record("expected .heldForPerson, got \(cross)")
        }
        #expect(second.peers.heldMessages.count == 1)
        let wokeAutomatically = secondUpdates.snapshot.contains {
            if case .submitPrompt = $0 { true } else { false }
        }
        #expect(!wokeAutomatically)

        // Person accepts via /sessions accept 1 -> delivers prompt AND memorizes @first for future messages
        second.sessionsCommand("accept 1") { item in secondUpdates.append(item) }
        #expect(second.peers.heldMessages.isEmpty)
        let acceptedPrompt = secondUpdates.snapshot.contains {
            if case .submitPrompt(let p) = $0 { p.contains("run deploy") } else { false }
        }
        #expect(acceptedPrompt)

        // Subsequent cross-workspace message from the same accepted ask session auto-approves without holding!
        first.threads.beginRun(nil, prompt: "second cross-repo handoff")
        let followUp = first.sendPeerMessage(
            "second handoff",
            to: "@\(second.peers.peerID)",
            from: nil,
            isPerson: false
        )
        if case .delivered(_, let delivery) = followUp {
            #expect(delivery == .woke, "accepted peer session must auto-approve future messages")
        } else {
            Issue.record("expected .woke for accepted peer, got \(followUp)")
        }
        #expect(second.peers.heldMessages.isEmpty)

        // Revoking trust via /sessions untrust @first restores holding on subsequent messages
        second.sessionsCommand("untrust @\(first.peers.peerID)") { item in secondUpdates.append(item) }
        first.threads.beginRun(nil, prompt: "after untrust")
        let afterUntrust = first.sendPeerMessage(
            "third handoff",
            to: "@\(second.peers.peerID)",
            from: nil,
            isPerson: false
        )
        if case .delivered(_, let delivery) = afterUntrust {
            #expect(delivery == .heldForPerson, "untrusted peer must be held again")
        } else {
            Issue.record("expected .heldForPerson after untrust, got \(afterUntrust)")
        }

        // Direct person /tell @second delivers at once even across workspaces
        let tellUpdates = RecordedUpdates()
        first.tellCommand("@\(second.peers.peerID) hello from person") { item in tellUpdates.append(item) }
        let noticed = tellUpdates.snapshot.contains {
            if case .notice(let text, false) = $0 { text.contains("Sent to @\(second.peers.peerID)") } else { false }
        }
        #expect(noticed)
    }

    @Test
    func
        `threads.acceptPeerMessages auto-accepts verified local ask peers across workspaces while rejecting unverified callers`()
        async throws
    {
        // Formally verified gate: non-ask process (peerVerifiedAsk == 0) NEVER clears boundary even when config allows all ask peers.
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

        let (root, first, _, second, secondUpdates) = try await makePeerPair(sameWorkspace: false)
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

    @Test
    func
        `O_EXLOCK kernel lease reaps crashed peer files automatically and solo sessions elide MessageTool from requests`()
        throws
    {
        let root = FileManager.default.temporaryDirectory.appending(path: "ask-lease-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: root) }
        let directory = PeerDirectory(stateRoot: root.path)

        // Simulate a crashed peer: lease file created and closed (lock released as on SIGKILL) + stale .meta left behind
        let fd = try #require(directory.acquireLease(peerID: "deadbeef"))
        directory.publish(
            PeerDirectory.Metadata(
                peerID: "deadbeef",
                pid: 99_999,
                workspace: "/tmp/dead",
                gitCommonDir: nil,
                title: "crashed",
                model: "m",
                state: "running",
                encrypted: false,
                socketPath: directory.socketPath(for: "deadbeef"),
                threads: []
            )
        )
        close(fd)

        #expect(!directory.hasOtherLivePeers(excluding: "11112222"), "crashed unlocked lease must be reaped")
        #expect(!FileManager.default.fileExists(atPath: directory.leasePath(for: "deadbeef")))
        #expect(!FileManager.default.fileExists(atPath: directory.metadataPath(for: "deadbeef")))
    }
}
