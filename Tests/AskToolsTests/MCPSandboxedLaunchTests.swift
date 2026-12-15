import AemiMCP
import AskAgentCore
import Foundation
import Testing

@testable import AskTools

/// A sandboxed MCP server starts inside `sandbox-exec` under the run's policy with its network clamped by
/// `SandboxProofs.mcpEffectiveNetworkLevel`: under `.none` or `.localhost` it stays confined to `.none` / `.localhost`;
/// under `.provider` or `.any` it may reach its upstream service directly; under `--no-sandbox` it runs as itself.
@Suite("A sandboxed MCP server starts inside the run's sandbox without bypassing network confinement")
struct MCPSandboxedLaunchTests {
    private let home = FileManager.default.temporaryDirectory.appending(path: "ask-mcp-sb-\(UUID().uuidString)").path

    private func policy(network: SandboxPolicy.Network) -> SandboxPolicy {
        var policy = SandboxPolicy.standard(
            home: home,
            configDirectory: home + "/.config/ask",
            stateDirectory: home + "/.local/state/ask",
            workspace: home + "/project"
        )
        policy.network = network
        return policy
    }

    @Test
    func
        `sandboxed MCP server preserves .none and .localhost confinement and opens network only under .provider or .any`()
    {
        var server = MCPServerSetting(name: "s", command: "npx", args: ["-y", "srv"])
        let plain = MCPHub.launch("npx", server, environment: [:], inheriting: [:], sandbox: policy(network: .none))
        #expect(plain.executable == "npx" && plain.arguments == ["-y", "srv"])

        server.sandbox = true
        for (sessionNet, expectedNet) in [
            (SandboxPolicy.Network.none, SandboxPolicy.Network.none),
            (.localhost, .localhost),
            (.provider, .any),
            (.any, .any)
        ] {
            let inside = MCPHub.launch(
                "npx",
                server,
                environment: [:],
                inheriting: [:],
                sandbox: policy(network: sessionNet)
            )
            #expect(inside.executable == "/usr/bin/sandbox-exec")
            #expect(Array(inside.arguments.suffix(3)) == ["npx", "-y", "srv"])
            var expected = policy(network: sessionNet)
            expected.network = expectedNet
            #expect(
                Array(inside.arguments.dropLast(3)) == SeatbeltProfile(expected).arguments,
                "session \(sessionNet) -> MCP \(expectedNet)"
            )
        }

        let unrestricted = MCPHub.launch("npx", server, environment: [:], inheriting: [:], sandbox: .unrestricted)
        #expect(unrestricted.executable == "npx", "under --no-sandbox nothing is sandboxed")
    }
}
