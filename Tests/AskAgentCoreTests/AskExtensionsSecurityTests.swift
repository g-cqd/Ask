import AemiJSON
import AskAI
import AskAgentCore
import Foundation
import Testing

@Suite("AskAgentCore · Extension Sandbox, Timeout & Store Guards")
struct AskExtensionsSecurityTests {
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
        try "#!/bin/sh\ntrap '' TERM\ncat >/dev/null\nsleep 30\n".write(to: trapExe, atomically: true, encoding: .utf8)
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

        // SIGTERM-ignoring hang is SIGKILL'd cleanly (well below the 10 s child sleep) and fails closed.
        let trapHook = try #require(hooks["term-trap"])
        let start = ContinuousClock.now
        let trapDecision = await trapHook.toolCall(call)
        #expect(ContinuousClock.now - start < .seconds(15))  // lint:allow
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
