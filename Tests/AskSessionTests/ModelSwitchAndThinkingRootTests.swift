internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import CryptoKit
internal import Foundation
internal import Synchronization
internal import Testing

@testable import AskSession

@Suite(
    "Model switches preserve accurate context windows and distinguish same-root models with different thinking modes"
)
struct ModelSwitchAndThinkingRootTests {
    private func writeCachedAnthropicCatalog(at root: URL) throws {
        let configDir = root.appending(path: "config/ask")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let digest = Array(SHA256.hash(data: Array("test-key".utf8)))
        let base64url = Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        try ModelCatalogFile(url: configDir.appending(path: "models-anthropic.json"))
            .save(
                [
                    CatalogModel(
                        id: "claude-sonnet-5-5",
                        contextWindow: 1_000_000,
                        maxOutputTokens: 128_000,
                        reasoningLevels: ["low", "medium", "high", "xhigh", "max"],
                        supportsThinking: true,
                        thinkingModes: [.adaptive, .betweenTools]
                    ),
                    CatalogModel(
                        id: "claude-haiku-4-5",
                        contextWindow: 200_000,
                        maxOutputTokens: 64_000,
                        supportsThinking: true,
                        thinkingModes: [.enabled, .disabled]
                    )
                ],
                scope: ModelCatalogScope(
                    provider: ProviderSettings.anthropic,
                    accountID: "api-key:\(base64url)",
                    endpoint: AnthropicModelCatalog.endpoint
                ),
                now: Date().timeIntervalSince1970
            )
    }
    @Test func `switching models adopts cached catalog contextWindow and updates context representation immediately`()
        async throws
    {
        let fixture = try await ConversationFixture()
        try writeCachedAnthropicCatalog(at: fixture.root)

        let recorder = try fixture.newSession()
        let bigOutput = String(repeating: "a", count: 1_200_000)  // ~300k tokens dropped once window shrinks to 200k!
        _ = try recorder.append(.user("inspect"))
        _ = try recorder.append(
            .response(
                AssembledResponse(
                    id: "r1",
                    model: "claude-sonnet-5-5",
                    blocks: [.toolCall(id: "c1", name: "read", input: .empty)],
                    stopReason: .toolUse,
                    usage: TokenUsage(input: 20_000, output: 500),
                    unrecognized: []
                )
            )
        )
        _ = try recorder.append(.toolResult(callID: "c1", content: bigOutput, isError: false))
        _ = try recorder.append(
            .response(
                AssembledResponse(
                    id: "r2",
                    model: "claude-sonnet-5-5",
                    blocks: [.text(String(repeating: "y", count: 85_000))],
                    stopReason: .endTurn,
                    usage: TokenUsage(input: 100, output: 21_400, cacheRead: 320_000),
                    unrecognized: []
                )
            )
        )
        fixture.conversation.session.withLock { $0 = recorder }
        fixture.conversation.usage.withLock {
            $0.add(TokenUsage(input: 100, output: 21_400, cacheRead: 320_000))
        }

        await fixture.conversation.model(arguments: "anthropic claude-sonnet-5-5", update: fixture.update)
        #expect(fixture.conversation.contextUpdate() == .context("34%/1.0M", used: 341_500, size: 1_000_000))

        // Switch to haiku-4-5 (200k window) -> ContextClearing drops the 1.2MB tool result (~300k tokens),
        // so contextUpdate() immediately reflects the cleared <30% occupancy instead of bogus 160%/200k!
        await fixture.conversation.model(arguments: "anthropic claude-haiku-4-5", update: fixture.update)
        if case .context(_, let used, let size) = fixture.conversation.contextUpdate() {
            #expect(size == 200_000)
            #expect(
                used != nil && used! < 60_000,
                "switching to 200k window must account for ContextClearing instead of stale 320,500"
            )
        } else {
            Issue.record("expected .context update")
        }
    }

    @Test
    func
        `same-root models with different thinking modes and pinned Agy effort variants display distinct unambiguous thinking capabilities`()
        throws
    {
        let family = CatalogModel(
            id: "claude-opus-5-5",
            contextWindow: 1_000_000,
            reasoningLevels: ["low", "medium", "high"],
            defaultReasoningLevel: "high",
            supportsThinking: true,
            thinkingModes: [.adaptive]
        )
        let pinnedHigh = CatalogModel(
            id: "claude-opus-5-5-high",
            contextWindow: 1_000_000,
            reasoningLevels: ["low", "medium", "high"],
            defaultReasoningLevel: "high",
            supportsThinking: true,
            thinkingModes: [.adaptive]
        )
        let current = ResolvedModel(provider: .agy, model: "claude-opus-5-5-high")
        let familyRow = ModelChoices.offer(family, provider: "agy", current: current, currentName: "agy")
        let pinnedRow = ModelChoices.offer(pinnedHigh, provider: "agy", current: current, currentName: "agy")
        #expect(familyRow.detail != pinnedRow.detail, "pinned variant row must distinguish fixed effort from family")
        #expect(pinnedRow.detail.contains("pinned high"))

        // Two accounts of the same subscription kind offering the same model id with different thinking capabilities
        // must NOT hide the differing thinking support under a single misleading detail line!
        let group = ModelOfferGroup.grouped([
            ModelOffer(account: "copilot-a", kind: .copilot, model: "claude-sonnet-5-5"),
            ModelOffer(account: "copilot-b", kind: .copilot, model: "claude-sonnet-5-5")
        ])
        let modelsByAccount: [String: [String: CatalogModel]] = [
            "copilot-a": [
                "claude-sonnet-5-5": CatalogModel(
                    id: "claude-sonnet-5-5",
                    contextWindow: 200_000,
                    reasoningLevels: ["low", "medium", "high"],
                    supportsThinking: true,
                    thinkingModes: [.adaptive, .disabled],
                    api: "/v1/messages"
                )
            ],
            "copilot-b": [
                "claude-sonnet-5-5": CatalogModel(
                    id: "claude-sonnet-5-5",
                    contextWindow: 128_000,
                    supportsThinking: false,
                    thinkingModes: [],
                    api: "/chat/completions"
                )
            ]
        ]
        let rows = ModelChoices.rows(
            group,
            models: modelsByAccount,
            current: current,
            currentName: "agy",
            environment: [:]
        )
        let topVisible = rows.filter { $0.revealedBy == nil }
        #expect(topVisible.count == 2)
    }
}
