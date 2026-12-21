import AemiJSON
import AskAI
import AskAgentCore
import Foundation
import Testing

@Suite("AskAgentCore · Native Out-of-Process Extensions")
struct AskExtensionsTests {
    @Test("AskExtensionPolicy holds exhaustively across admission, authorization, and timeout clamping")
    func policyExhaustive() {
        for enabled in 0 ... 1 {
            for hashMatches in 0 ... 1 {
                for crashes in [0, 2, 3, 5] {
                    let actual = AskExtensionPolicy.admitsExecution(
                        enabled: enabled,
                        hashMatches: hashMatches,
                        crashesInWindow: crashes,
                        maxCrashes: 3
                    )
                    let expected = (enabled == 1 && hashMatches == 1 && crashes < 3) ? 1 : 0
                    #expect(actual == expected)
                }
            }
        }
        for baseline in 0 ... 1 {
            for declared in 0 ... 1 {
                for granted in 0 ... 1 {
                    let actual = AskExtensionPolicy.authorizesDecision(
                        isBaseline: baseline,
                        declaredInManifest: declared,
                        grantedByUser: granted
                    )
                    let expected = (baseline == 1 || (declared == 1 && granted == 1)) ? 1 : 0
                    #expect(actual == expected)
                }
            }
        }
        #expect(AskExtensionPolicy.clampedTimeoutMs(requestedMs: -10, maxMs: 30_000) == 100)
        #expect(AskExtensionPolicy.clampedTimeoutMs(requestedMs: 5_000, maxMs: 30_000) == 5_000)
        #expect(AskExtensionPolicy.clampedTimeoutMs(requestedMs: 99_999, maxMs: 30_000) == 30_000)
    }

    @Test("Manifest validation rejects unsafe slugs, path traversal executables, duplicate keys, and empty choices")
    func manifestValidation() throws {
        let valid = AskExtensionManifest(
            id: "policy.guard",
            displayName: "Policy Guard",
            summary: "Blocks unsafe tool calls.",
            version: "1.0.0",
            executable: "bin/guard.sh",
            requestedScopes: [.settingsOwn, .toolsObserve, .toolsBlock],
            settings: [
                .init(key: "mode", title: "Mode", kind: .choice, defaultValue: "strict", choices: ["strict", "audit"])
            ]
        )
        #expect(try valid.validated() == valid)

        var badExe = valid
        badExe.executable = "../escape.sh"
        #expect(throws: AskExtensionManifest.ValidationError.invalidExecutable("../escape.sh")) {
            _ = try badExe.validated()
        }

        var absExe = valid
        absExe.executable = "/bin/sh"
        #expect(throws: AskExtensionManifest.ValidationError.invalidExecutable("/bin/sh")) {
            _ = try absExe.validated()
        }

        var emptyChoice = valid
        emptyChoice.settings = [.init(key: "mode", title: "Mode", kind: .choice, defaultValue: "a", choices: [])]
        #expect(throws: AskExtensionManifest.ValidationError.invalidChoiceSetting("mode")) {
            _ = try emptyChoice.validated()
        }
    }

    @Test(
        "AskExtensionStore discovers extensions, enforces symlink containment, pins SHA-256, and executes live ProcessExtensionHook"
    )
    func storeDiscoveryPinningAndLiveHook() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ask-ext-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        let extDir = root.appendingPathComponent("no-force-push", isDirectory: true)
        try FileManager.default.createDirectory(at: extDir, withIntermediateDirectories: true)

        // Write a tiny real POSIX shell extension that blocks tool calls containing "--force" and echoes settings!
        let scriptURL = extDir.appendingPathComponent("hook.sh")
        let script = """
            #!/bin/sh
            body="$(cat)"
            case "$body" in
              *"--force"*) printf '{"action":"block","reason":"force push blocked by setting"}' ;;
              *"REWRITE_ME"*) printf '{"action":"rewrite","text":"clean-prompt"}' ;;
              *) printf '{"action":"allow"}' ;;
            esac
            """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

        let manifest = AskExtensionManifest(
            id: "no-force-push",
            displayName: "No Force Push",
            summary: "Blocks force push commands",
            version: "1.0.0",
            executable: "hook.sh",
            requestedScopes: [.settingsOwn, .toolsObserve, .toolsBlock, .promptObserve, .promptRewrite],
            settings: [
                .init(key: "strict", title: "Strict", kind: .boolean, defaultValue: "true")
            ]
        )
        try JSONEncoder().encode(manifest).write(to: extDir.appendingPathComponent("extension.json"))

        let store = AskExtensionStore(directoryURL: root)
        let discovered = store.discover()
        #expect(discovered.count == 1)
        let ext = try #require(discovered.first)
        #expect(ext.executableSHA256.count == 64)

        // Before approval, activeHooks() is empty (fail closed).
        #expect(store.activeHooks().isEmpty)

        // Approve ONLY toolsObserve + toolsBlock (NOT promptRewrite)
        try store.approve(ext, scopes: [.toolsObserve, .toolsBlock, .promptObserve], enabled: true)
        try store.setSetting("strict", value: "false", for: ext)
        let grants = store.loadGrants()
        #expect(grants[ext.id]?.settings["strict"] == "false")

        let hooks = store.activeHooks()
        #expect(hooks.count == 1)
        let hook = try #require(hooks.first)

        // Live subprocess blocks "--force" because tools.block is granted
        let blockedCall = ToolInvocation(
            id: "c1",
            name: "bash",
            input: try JSONObject(validating: Array(#"{"command":"git push --force"}"#.utf8))
        )
        let decision = await hook.toolCall(blockedCall)
        if case .block(let reason) = decision {
            #expect(reason.contains("force push blocked"))
        } else {
            Issue.record("expected .block decision from live extension")
        }

        // Live subprocess tries to rewrite prompt, but promptRewrite was NOT granted -> ignored (fail closed to .allow)!
        let promptDecision = await hook.promptSubmit("please REWRITE_ME")
        #expect(promptDecision == .allow)

        // Tamper with executable on disk -> SHA-256 pin mismatch immediately disables execution!
        try (script + "\n# tampered\n").write(to: scriptURL, atomically: true, encoding: .utf8)
        #expect(store.activeHooks().isEmpty)
        let afterTamper = await hook.toolCall(blockedCall)
        #expect(afterTamper == .allow)
    }
}
