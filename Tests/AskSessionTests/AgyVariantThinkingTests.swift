internal import AskAI
internal import Foundation
internal import Testing

@testable import AskSession

/// An Antigravity effort variant (`<family>-<effort>`) cached by an ask from before variants carried levels has none of its own: it
/// takes its family's, so `/thinking` works on it from the cache already on disk.
@Suite("Antigravity effort variants take their family's thinking levels from the cached list")
struct AgyVariantThinkingTests {
    private func environment() throws -> (root: URL, env: [String: String]) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ask-agy-variant-\(UUID().uuidString)")
        let configDir = root.appending(path: "config/ask")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let env = ["HOME": root.path, "XDG_CONFIG_HOME": root.appending(path: "config").path, "PATH": "/usr/bin:/bin"]
        try CredentialFile.standard(environment: env)
            .saveAgy(
                AgyCredentials(
                    accessToken: "a",
                    refreshToken: "r",
                    expiresAt: Date().timeIntervalSince1970 + 3_600,
                    accountEmail: "test@example.com",
                    projectID: "proj-1"
                )
            )
        try ModelCatalogFile(url: configDir.appending(path: "models-agy.json"))
            .save(
                [
                    CatalogModel(
                        id: "gemini-4-neon",
                        reasoningLevels: ["low", "medium", "high", "xhigh"],
                        defaultReasoningLevel: "high",
                        supportsThinking: true
                    ),
                    CatalogModel(id: "gemini-4-neon-high", contextWindow: 1_048_576, supportsThinking: true),
                    CatalogModel(
                        id: "claude-opus-5-5",
                        reasoningLevels: ["low", "medium", "high"],
                        supportsThinking: true
                    ),
                    CatalogModel(id: "claude-opus-5-5-high", reasoningLevels: ["high"], supportsThinking: true),
                    CatalogModel(id: "gemini-3-flash", supportsThinking: true)
                ],
                scope: ModelCatalogScope(
                    provider: ProviderSettings.agy,
                    accountID: "proj-1",
                    endpoint: AgyModelCatalog.endpoint
                ),
                now: Date().timeIntervalSince1970
            )
        return (root, env)
    }

    private func resolve(_ level: ThinkingLevel, _ model: String, _ env: [String: String]) throws
        -> ThinkingDiscovery.Result
    {
        try ThinkingDiscovery.resolve(level, model: ResolvedModel(provider: .agy, model: model), environment: env)
    }

    @Test func `a variant with no levels of its own takes its family's`() throws {
        let (root, env) = try environment()
        defer { try? FileManager.default.removeItem(at: root) }
        let result = try resolve(.medium, "gemini-4-neon-high", env)
        #expect(result.control == .effort(.medium))
        #expect(result.status.hasPrefix("catalog-selected"))
        #expect(!result.pending)
    }

    @Test func `a variant's own levels win over its family's, and a model that is no variant takes no family's`() throws
    {
        let (root, env) = try environment()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(try resolve(.high, "claude-opus-5-5-high", env).control == .effort(.high))
        #expect(throws: ThinkingError.self) { try resolve(.medium, "claude-opus-5-5-high", env) }
        #expect(throws: ThinkingError.self) { try resolve(.medium, "gemini-3-flash", env) }
    }
}
