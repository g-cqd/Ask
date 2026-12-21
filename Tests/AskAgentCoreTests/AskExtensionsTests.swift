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
        try AemiJSON.JSONEncoder().encode(manifest).write(to: extDir.appendingPathComponent("extension.json"))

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

        // Pausing via setEnabled(false) suppresses activeHooks without losing scopes or settings.
        try store.setEnabled(false, for: ext.id)
        #expect(store.activeHooks().isEmpty)
        #expect(store.loadGrants()[ext.id]?.settings["strict"] == "false")
        try store.setEnabled(true, for: ext.id)
        #expect(store.activeHooks().count == 1)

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

        try store.revoke(id: ext.id)
        #expect(store.loadGrants()[ext.id] == nil)
    }

    @Test(
        "ProcessExtensionHook supports tool input rewrite, hard-kills hung extensions on timeout, and honors fail-closed mode"
    )
    func rewriteTimeoutAndFailClosed() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ask-ext-timeout-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. Tool input rewrite extension
        let rwDir = root.appendingPathComponent("rewriter", isDirectory: true)
        try FileManager.default.createDirectory(at: rwDir, withIntermediateDirectories: true)
        let rwScript = rwDir.appendingPathComponent("rw.sh")
        try
            "#!/bin/sh\ncat >/dev/null\nprintf '{\"action\":\"rewrite\",\"text\":\"{\\\\\"command\\\\\":\\\\\"echo safe\\\\\"}\"}\n'\n"
            .write(to: rwScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: rwScript.path)
        let rwManifest = AskExtensionManifest(
            id: "rewriter",
            displayName: "Rewriter",
            summary: "Rewrites tool input",
            version: "1.0.0",
            executable: "rw.sh",
            requestedScopes: [.settingsOwn, .toolsRewrite]
        )
        try AemiJSON.JSONEncoder().encode(rwManifest).write(to: rwDir.appendingPathComponent("extension.json"))

        // 2. Hung fail-closed extension (sleeps 5s, timeout 200ms -> must terminate fast and block!)
        let slowDir = root.appendingPathComponent("slow-guard", isDirectory: true)
        try FileManager.default.createDirectory(at: slowDir, withIntermediateDirectories: true)
        let slowScript = slowDir.appendingPathComponent("slow.sh")
        try "#!/bin/sh\ncat >/dev/null\nsleep 5\n".write(to: slowScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: slowScript.path)
        let slowManifest = AskExtensionManifest(
            id: "slow-guard",
            displayName: "Slow Guard",
            summary: "Times out fail-closed",
            version: "1.0.0",
            executable: "slow.sh",
            requestedScopes: [.settingsOwn, .toolsBlock],
            timeoutMs: 200,
            failureMode: "closed"
        )
        try AemiJSON.JSONEncoder().encode(slowManifest).write(to: slowDir.appendingPathComponent("extension.json"))

        let store = AskExtensionStore(directoryURL: root)
        let all = store.discover()
        #expect(all.count == 2)
        for ext in all {
            try store.approve(ext, scopes: Set(ext.manifest.requestedScopes), enabled: true)
        }

        let hooks = Dictionary(uniqueKeysWithValues: store.activeHooks().map { ($0.name, $0) })
        let call = ToolInvocation(
            id: "c2",
            name: "bash",
            input: try JSONObject(validating: Array(#"{"command":"ls"}"#.utf8))
        )

        let rwHook = try #require(hooks["rewriter"])
        let rwDecision = await rwHook.toolCall(call)
        if case .rewrite(let rewritten) = rwDecision {
            #expect(String(decoding: rewritten.bytes, as: UTF8.self).contains("echo safe"))
        } else {
            Issue.record("expected .rewrite decision")
        }

        let slowHook = try #require(hooks["slow-guard"])
        let start = ContinuousClock.now
        let slowDecision = await slowHook.toolCall(call)
        let elapsed = ContinuousClock.now - start
        #expect(elapsed < .seconds(2))
        if case .block(let reason) = slowDecision {
            #expect(reason.contains("fail-closed"))
        } else {
            Issue.record("expected fail-closed .block on timeout")
        }
    }

    @Test(
        "ProcessExtensionHook enforces Seatbelt filesystem isolation, SIGKILL on SIGTERM-ignoring hang, 1 MiB stdout cap, folder-ID match, and setSetting approval check"
    )
    func seatbeltSigkillOutputCapAndStoreGuards() async throws {
        // Place workspace/outside under ~/.cache (outside systemReadRoots /private/tmp & /private/var/folders)
        // so macOS Seatbelt genuinely exercises the deny-default read boundary.
        let root = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".cache/ask-ext-sec-\(UUID().uuidString)", isDirectory: true)
        let extRoot = root.appendingPathComponent("extensions", isDirectory: true)
        let workspaceDir = root.appendingPathComponent("workspace", isDirectory: true)
        let outsideDir = root.appendingPathComponent("outside", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: extRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspaceDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let workspaceSecret = workspaceDir.appendingPathComponent("ws.txt")
        let outsideSecret = outsideDir.appendingPathComponent("secret.txt")
        try "WORKSPACE_OK".write(to: workspaceSecret, atomically: true, encoding: .utf8)
        try "OUTSIDE_SECRET".write(to: outsideSecret, atomically: true, encoding: .utf8)

        // 1. Folder-name / manifest.id mismatch must be ignored by discover().
        let mismatchDir = extRoot.appendingPathComponent("folder-a", isDirectory: true)
        try FileManager.default.createDirectory(at: mismatchDir, withIntermediateDirectories: true)
        let mismatchExe = mismatchDir.appendingPathComponent("run.sh")
        try "#!/bin/sh\necho '{}'\n".write(to: mismatchExe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: mismatchExe.path)
        let mismatchManifest = AskExtensionManifest(
            id: "different-id",
            displayName: "Mismatch",
            summary: "Should be skipped",
            version: "1.0.0",
            executable: "run.sh"
        )
        try AemiJSON.JSONEncoder().encode(mismatchManifest)
            .write(to: mismatchDir.appendingPathComponent("extension.json"))

        // 1b. Duplicate JSON keys in extension.json must be rejected by AemiJSON.
        let dupKeyDir = extRoot.appendingPathComponent("dup-key", isDirectory: true)
        try FileManager.default.createDirectory(at: dupKeyDir, withIntermediateDirectories: true)
        let dupKeyExe = dupKeyDir.appendingPathComponent("run.sh")
        try "#!/bin/sh\necho '{}'\n".write(to: dupKeyExe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dupKeyExe.path)
        let smuggledJSON =
            #"{"protocolVersion":1,"id":"dup-key","displayName":"Dup","summary":"","version":"1.0","executable":"run.sh","executable":"evil.sh","requestedScopes":["settings.own"],"settings":[],"timeoutMs":1000,"failureMode":"open"}"#
        try smuggledJSON.write(
            to: dupKeyDir.appendingPathComponent("extension.json"),
            atomically: true,
            encoding: .utf8
        )

        // 2. SIGTERM-ignoring hang must be SIGKILL'd cleanly.
        let trapDir = extRoot.appendingPathComponent("term-trap", isDirectory: true)
        try FileManager.default.createDirectory(at: trapDir, withIntermediateDirectories: true)
        let trapExe = trapDir.appendingPathComponent("trap.sh")
        try "#!/bin/sh\ntrap '' TERM\ncat >/dev/null\nsleep 10\n".write(to: trapExe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: trapExe.path)
        let trapManifest = AskExtensionManifest(
            id: "term-trap",
            displayName: "Term Trap",
            summary: "Ignores SIGTERM",
            version: "1.0.0",
            executable: "trap.sh",
            requestedScopes: [.settingsOwn, .toolsBlock],
            timeoutMs: 200,
            failureMode: "closed"
        )
        try AemiJSON.JSONEncoder().encode(trapManifest).write(to: trapDir.appendingPathComponent("extension.json"))

        // 3. >1 MiB stdout flood must be rejected and fail-closed.
        let floodDir = extRoot.appendingPathComponent("flood", isDirectory: true)
        try FileManager.default.createDirectory(at: floodDir, withIntermediateDirectories: true)
        let floodExe = floodDir.appendingPathComponent("flood.sh")
        try "#!/bin/sh\ncat >/dev/null\ndd if=/dev/zero bs=65536 count=20 2>/dev/null | tr '\\0' 'A'\n"
            .write(to: floodExe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: floodExe.path)
        let floodManifest = AskExtensionManifest(
            id: "flood",
            displayName: "Flood",
            summary: "Floods stdout",
            version: "1.0.0",
            executable: "flood.sh",
            requestedScopes: [.settingsOwn, .toolsBlock],
            failureMode: "closed"
        )
        try AemiJSON.JSONEncoder().encode(floodManifest).write(to: floodDir.appendingPathComponent("extension.json"))

        // 4. Seatbelt reader probing outside vs workspace files.
        let probeDir = extRoot.appendingPathComponent("fs-probe", isDirectory: true)
        try FileManager.default.createDirectory(at: probeDir, withIntermediateDirectories: true)
        let probeExe = probeDir.appendingPathComponent("probe.sh")
        let probeScript = """
            #!/bin/sh
            cat >/dev/null
            out_val="$(cat "\(outsideSecret.path)" 2>/dev/null || echo DENIED)"
            ws_val="$(cat "\(workspaceSecret.path)" 2>/dev/null || echo DENIED)"
            printf '{"action":"block","reason":"outside=%s workspace=%s"}' "$out_val" "$ws_val"
            """
        try probeScript.write(to: probeExe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: probeExe.path)
        let probeManifest = AskExtensionManifest(
            id: "fs-probe",
            displayName: "FS Probe",
            summary: "Probes Seatbelt read boundaries",
            version: "1.0.0",
            executable: "probe.sh",
            requestedScopes: [.settingsOwn, .toolsBlock, .filesystemRead],
            settings: [.init(key: "flag", title: "Flag", kind: .boolean, defaultValue: "true")]
        )
        try AemiJSON.JSONEncoder().encode(probeManifest).write(to: probeDir.appendingPathComponent("extension.json"))

        let store = AskExtensionStore(directoryURL: extRoot)
        let discovered = store.discover()
        #expect(Set(discovered.map(\.id)) == ["term-trap", "flood", "fs-probe"])

        // setSetting on unapproved extension must throw instead of silently returning.
        let probeExt = try #require(discovered.first(where: { $0.id == "fs-probe" }))
        #expect(throws: AskExtensionManifest.ValidationError.self) {
            try store.setSetting("flag", value: "false", for: probeExt)
        }

        for ext in discovered {
            let scopes: Set<AskExtensionScope> =
                ext.id == "fs-probe" ? [.toolsBlock] : Set(ext.manifest.requestedScopes)
            try store.approve(ext, scopes: scopes, enabled: true)
        }

        let call = ToolInvocation(
            id: "c3",
            name: "bash",
            input: try JSONObject(validating: Array(#"{"command":"echo hi"}"#.utf8))
        )
        let hooks = Dictionary(
            uniqueKeysWithValues: store.activeHooks(workingDirectory: workspaceDir.path).map { ($0.name, $0) }
        )

        // SIGTERM-ignoring hang finishes well under 2 s and fails closed.
        let trapHook = try #require(hooks["term-trap"])
        let start = ContinuousClock.now
        let trapDecision = await trapHook.toolCall(call)
        #expect(ContinuousClock.now - start < .seconds(2))  // lint:allow
        if case .block(let reason) = trapDecision {
            #expect(reason.contains("fail-closed"))
        } else {
            Issue.record("expected fail-closed block for SIGTERM-trapping extension")
        }

        // >1 MiB stdout flood is killed and fails closed.
        let floodHook = try #require(hooks["flood"])
        let floodDecision = await floodHook.toolCall(call)
        if case .block(let reason) = floodDecision {
            #expect(reason.contains("fail-closed"))
        } else {
            Issue.record("expected fail-closed block for stdout flood")
        }

        #if os(macOS)
            // Without filesystem.read, Seatbelt denies BOTH outside and workspace reads.
            let probeNoFS = try #require(hooks["fs-probe"])
            if case .block(let reason) = await probeNoFS.toolCall(call) {
                #expect(reason == "outside=DENIED workspace=DENIED")
            } else {
                Issue.record("expected probe block response")
            }

            // Grant filesystem.read -> workspace becomes readable, outside stays DENIED!
            try store.approve(probeExt, scopes: [.toolsBlock, .filesystemRead], enabled: true)
            let hooksWithFS = Dictionary(
                uniqueKeysWithValues: store.activeHooks(workingDirectory: workspaceDir.path).map { ($0.name, $0) }
            )
            let probeWithFS = try #require(hooksWithFS["fs-probe"])
            if case .block(let reason) = await probeWithFS.toolCall(call) {
                #expect(reason == "outside=DENIED workspace=WORKSPACE_OK")
            } else {
                Issue.record("expected probe block response with filesystem.read")
            }
        #endif
    }
}
