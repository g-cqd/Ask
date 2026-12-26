import Foundation
import Testing

@testable import AskAI

/// Regression tests proving stale-while-revalidate model catalog reads preserve known
/// `contextWindow` and `maxOutputTokens` across 24-hour TTL boundaries while keeping default
/// freshness checks, scope isolation, and clock-skew rejection intact.
@Suite("ModelCatalogFile stale-while-revalidate limits")
struct ModelCatalogStaleLimitsTests {
    private let scope = ModelCatalogScope(
        provider: "agy",
        accountID: "project-1",
        endpoint: URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels")!
    )

    private func makeFile() throws -> (dir: URL, file: ModelCatalogFile) {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-stale-catalog-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return (dir, ModelCatalogFile(url: dir.appending(path: "models-agy.json")))
    }

    @Test func `stale cache still supplies contextWindow and maxOutputTokens when allowStale is true`() throws {
        let (dir, file) = try makeFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let neon = CatalogModel(
            id: "gemini-4-neon",
            contextWindow: 1_048_576,
            maxOutputTokens: 262_144,
            reasoningLevels: ["low", "medium", "high", "xhigh"],
            defaultReasoningLevel: "high",
            supportsThinking: true,
            thinkingModes: [.adaptive]
        )
        let fetchedAt = 10_000.0
        try file.save([neon], scope: scope, now: fetchedAt)

        // 48 hours later: fresh read misses so callers know to refresh, while allowStale preserves limits.
        let expiredNow = fetchedAt + 2 * 86_400
        #expect(try file.load(scope: scope, now: expiredNow) == nil)
        #expect(try file.model("gemini-4-neon", scope: scope, now: expiredNow) == nil)

        let staleList = try #require(try file.load(scope: scope, now: expiredNow, allowStale: true))
        #expect(staleList == [neon])
        let staleModel = try #require(try file.model("gemini-4-neon", scope: scope, now: expiredNow, allowStale: true))
        #expect(staleModel.contextWindow == 1_048_576)
        #expect(staleModel.maxOutputTokens == 262_144)
    }

    @Test func `allowStale still rejects mismatched scope and negative clock age`() throws {
        let (dir, file) = try makeFile()
        defer { try? FileManager.default.removeItem(at: dir) }

        let neon = CatalogModel(id: "gemini-4-neon", contextWindow: 1_048_576, maxOutputTokens: 262_144)
        let fetchedAt = 10_000.0
        try file.save([neon], scope: scope, now: fetchedAt)

        let otherScope = ModelCatalogScope(
            provider: "agy",
            accountID: "project-2",
            endpoint: scope.endpoint
        )
        #expect(try file.load(scope: otherScope, now: fetchedAt + 100_000, allowStale: true) == nil)
        #expect(try file.model("gemini-4-neon", scope: otherScope, now: fetchedAt + 100_000, allowStale: true) == nil)

        // Clock earlier than fetchedAt is always rejected.
        #expect(try file.load(scope: scope, now: fetchedAt - 1, allowStale: true) == nil)
        #expect(try file.model("gemini-4-neon", scope: scope, now: fetchedAt - 1, allowStale: true) == nil)
    }
}
