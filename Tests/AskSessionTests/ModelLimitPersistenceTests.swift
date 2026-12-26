import AskAI
import AskAgentCore
import Foundation
import Testing

@testable import AskSession

/// Regression tests proving that 24-hour catalog cache expiry and same-model settings reloads
/// never drop Neon's 1M context window to nil (which previously triggered 150k fallback compactions).
@Suite("Model limit persistence across 24h cache expiry and settings reloads")
struct ModelLimitPersistenceTests {
    private func makeSettings(
        provider: ResolvedModel.Provider = .agy,
        model: String = "gemini-4-neon",
        contextWindow: Int?,
        maxOutputTokens: Int?
    ) -> RunSettings {
        let resolved = ResolvedModel(
            provider: provider,
            model: model,
            contextWindow: contextWindow,
            maxOutputTokens: maxOutputTokens
        )
        return RunSettings(
            configuration: .defaults,
            model: resolved,
            sandbox: .unrestricted,
            applied: [],
            notices: [],
            workspace: "/tmp",
            thinking: nil,
            thinkingStatus: "",
            commandEnvironment: CommandEnvironment(providers: .none, configuration: .defaults)
        )
    }

    @Test func `same-model settings reload preserves known contextWindow and maxOutputTokens when cache misses`() {
        let previous = makeSettings(contextWindow: 1_048_576, maxOutputTokens: 262_144)
        let expiredReload = makeSettings(contextWindow: nil, maxOutputTokens: nil)
        let preserved = expiredReload.preservingKnownLimits(from: previous)

        #expect(preserved.model.contextWindow == 1_048_576)
        #expect(preserved.model.maxOutputTokens == 262_144)
    }

    @Test func `switching models never leaks the previous model's contextWindow or maxOutputTokens`() {
        let previous = makeSettings(model: "gemini-4-neon", contextWindow: 1_048_576, maxOutputTokens: 262_144)
        let switched = makeSettings(model: "claude-opus-4-6", contextWindow: nil, maxOutputTokens: nil)
        let result = switched.preservingKnownLimits(from: previous)

        #expect(result.model.contextWindow == nil)
        #expect(result.model.maxOutputTokens == nil)
    }

    @Test func `fresh positive limits always supersede previously preserved limits`() {
        let previous = makeSettings(contextWindow: 1_048_576, maxOutputTokens: 262_144)
        let updated = makeSettings(contextWindow: 2_000_000, maxOutputTokens: 131_072)
        let result = updated.preservingKnownLimits(from: previous)

        #expect(result.model.contextWindow == 2_000_000)
        #expect(result.model.maxOutputTokens == 131_072)
    }

    @Test func `withProviderLimits reads Neon and effort variant limits from a 48-hour-old Agy catalog cache`() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-agy-stale-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let env = ["XDG_CONFIG_HOME": dir.path]
        let configDir = dir.appending(path: "ask")
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        let creds = CredentialFile(url: configDir.appending(path: "credentials.json"))
        try creds.saveAgy(
            AgyCredentials(
                accessToken: "tok",
                refreshToken: "ref",
                expiresAt: Date().timeIntervalSince1970 + 3_600,
                projectID: "aicode-consumers"
            )
        )
        let cache = ModelCatalogFile(url: configDir.appending(path: "models-agy.json"))
        let scope = ModelCatalogScope(
            provider: ProviderSettings.agy,
            accountID: "aicode-consumers",
            endpoint: AgyModelCatalog.endpoint
        )
        let neonFamily = CatalogModel(
            id: "gemini-4-neon",
            contextWindow: 1_048_576,
            maxOutputTokens: 262_144,
            reasoningLevels: ["low", "medium", "high", "xhigh"],
            defaultReasoningLevel: "high",
            supportsThinking: true,
            thinkingModes: [.adaptive]
        )
        // Save with fetchedAt 48 hours ago so fresh reads return nil.
        try cache.save([neonFamily], scope: scope, now: Date().timeIntervalSince1970 - 2 * 86_400)

        for modelID in ["gemini-4-neon", "gemini-4-neon-high"] {
            let resolve = ModelDiscovery.resolver(
                .none,
                provider: "agy",
                model: modelID,
                environment: env,
                connection: nil,
                aliases: .empty
            )
            let initial = try resolve([])
            #expect(initial.contextWindow == nil)
            let (withLimits, _) = try ModelDiscovery.withProviderLimits(
                initial,
                environment: env,
                resolve: resolve,
                notices: []
            )
            #expect(withLimits.contextWindow == 1_048_576)
            #expect(withLimits.maxOutputTokens == 262_144)
        }
    }
}
