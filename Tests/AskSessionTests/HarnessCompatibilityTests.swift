import AskAI
import AskAgentCore
import Testing

@testable import AskSession

/// Native Anthropic output limits and cross-harness agent roots (harness audit).
@Suite("ThinkingDiscovery honors full Claude output limits and ProjectAgentTrust covers all harnesses")
struct HarnessCompatibilityTests {
    @Test
    func `withNativeLimits preserves a Claude model's full 64K and 128K output budget instead of clamping to 16K`() {
        let resolved = ResolvedModel(provider: .anthropic, model: "claude-opus-5-5")
        let descriptor = CatalogModel(id: "claude-opus-5-5", contextWindow: 1_000_000, maxOutputTokens: 128_000)
        let updated = ThinkingDiscovery.withNativeLimits(resolved, descriptor: descriptor)
        #expect(updated.contextWindow == 1_000_000 && updated.maxOutputTokens == 128_000)

        let explicit = ResolvedModel(provider: .anthropic, model: "claude-opus-5-5", maxOutputTokens: 8_192)
        let kept = ThinkingDiscovery.withNativeLimits(explicit, descriptor: descriptor)
        #expect(kept.maxOutputTokens == 8_192, "a user alias limit is still honored")
    }

    @Test func `ProjectAgentTrust covers Claude, Codex, Copilot, Vibe, Antigravity and OpenCode`() {
        let userFolders = Set(ProjectAgentTrust.harnessFolders.map(\.user))
        for expected in [
            ".claude/agents", ".codex/agents", ".copilot/agents", ".vibe/agents", ".gemini/config/agents",
            ".config/opencode/agents"
        ] {
            #expect(userFolders.contains(expected), "\(expected)")
        }
    }
}
