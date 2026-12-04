internal import AskAI
internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import Synchronization
internal import System
internal import Testing

@testable import AskSession

/// Resuming a session recorded on another provider or model whose thinking controls differ from the user's configured effort
/// (for example, an Antigravity Gemini variant while `config.json` asks for `thinking: "high"` for Anthropic) falls back to the
/// provider's default with a notice instead of aborting resume; explicit `--thinking` still fails loudly.
@Suite("Resuming across providers with differing thinking controls")
struct ResumeThinkingFallbackTests {
    /// Sets up a temp home/config with `thinking` in `config.json`, a cached Antigravity catalog containing a fixed-effort
    /// variant (`gemini-4-neon-high`, no `reasoningLevels`), and a session recorded on `agy/gemini-4-neon-high`.
    private func makeFixture(configThinking: String = "high") throws -> (
        root: URL, project: String, env: [String: String], session: SessionRecorder
    ) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ask-resume-think-\(UUID().uuidString)")
        let project = root.appending(path: "project").path
        let configDir = root.appending(path: "config/ask")
        let stateDir = root.appending(path: "state")
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: configDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)

        try #"{"provider":"anthropic","model":"claude-opus-5-5","thinking":"\#(configThinking)"}"#
            .write(
                to: configDir.appending(path: "config.json"),
                atomically: true,
                encoding: .utf8
            )

        let env = [
            "HOME": root.path,
            "XDG_CONFIG_HOME": root.appending(path: "config").path,
            "XDG_STATE_HOME": stateDir.path,
            "ANTHROPIC_API_KEY": "test-key",
            "PATH": "/usr/bin:/bin"
        ]

        // Seed Agy credentials (projectID) and cached model list with a fixed-effort variant (no reasoningLevels).
        let creds = CredentialFile.standard(environment: env)
        try creds.saveAgy(
            AgyCredentials(
                accessToken: "test-access",
                refreshToken: "test-refresh",
                expiresAt: Date().timeIntervalSince1970 + 3600,
                accountEmail: "test@example.com",
                projectID: "proj-1"
            )
        )
        let cache = ModelCatalogFile(url: configDir.appending(path: "models-agy.json"))
        try cache.save(
            [
                CatalogModel(
                    id: "gemini-4-neon-high",
                    contextWindow: 1_048_576,
                    maxOutputTokens: 65_536,
                    supportsThinking: true
                )
            ],
            scope: ModelCatalogScope(
                provider: ProviderSettings.agy,
                accountID: "proj-1",
                endpoint: AgyModelCatalog.endpoint
            ),
            now: Date().timeIntervalSince1970
        )

        let directory = SessionDirectory(project: project, environment: env)
        try directory.create()
        let session = SessionRecorder(try SessionFile.create(at: FilePath(directory.newSessionPath())))
        try session.select(
            SessionDestination(
                connectionID: SessionDestination.providerPrefix + ProviderSettings.agy,
                authorizationID: nil,
                name: ProviderSettings.agy,
                model: "gemini-4-neon-high"
            ),
            explicitlySelected: true
        )
        _ = try session.append(.user("hello"))
        return (root, project, env, session)
    }

    @Test func `resuming an agy variant with configured thinking falls back to provider default instead of failing`()
        async throws
    {
        let (root, project, env, session) = try makeFixture(configThinking: "high")
        defer { try? FileManager.default.removeItem(at: root) }

        let source = ConfigurationSource(workingDirectory: project, flags: .init(), environment: env).resuming(session)
        let settings = try await source.load(allowNetwork: false)
        #expect(settings.model.provider == .agy)
        #expect(settings.model.model == "gemini-4-neon-high")
        #expect(settings.configuration.thinking.value == .providerDefault)
        #expect(settings.thinking == nil)
        #expect(settings.notices.contains { $0.contains("Thinking went back to the provider's default") })
    }

    @Test func `explicit --thinking flag on resume still fails loudly when unsupported by the resumed model`()
        async throws
    {
        let (root, project, env, session) = try makeFixture(configThinking: "high")
        defer { try? FileManager.default.removeItem(at: root) }

        let source = ConfigurationSource(
            workingDirectory: project,
            flags: .init(thinking: .high),
            environment: env
        )
        .resuming(session)
        await #expect(throws: ThinkingError.self) {
            _ = try await source.load(allowNetwork: false)
        }
    }

    @Test func `in-session /resume clears an active /thinking choice from the previous session`() async throws {
        let fixture = try await ConversationFixture()
        let target = try fixture.newSession()
        try target.select(
            SessionDestination(
                connectionID: SessionDestination.providerPrefix + ProviderSettings.anthropic,
                authorizationID: nil,
                name: ProviderSettings.anthropic,
                model: "claude-test-1"
            ),
            explicitlySelected: true
        )
        fixture.conversation.sourceState.withLock { $0.flags.thinking = .high }
        await fixture.conversation.adoptRecords(of: target, update: fixture.update)
        #expect(fixture.conversation.source.flags.thinking == nil)
    }
}
