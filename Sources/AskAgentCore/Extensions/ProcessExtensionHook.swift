internal import AemiJSON
internal import AemiKernel
internal import Foundation

/// Out-of-process `AgentHook` executing an approved Ask extension binary with a single JSON request on stdin
/// and JSON decision on stdout, enforcing `AskExtensionPolicy` scope ceilings, timeout clamping, and a
/// 3-strikes circuit breaker (ADR-0028).
public final class ProcessExtensionHook: AgentHook, Sendable {
    public static let maxCrashes = 3
    private static let crashWindowSeconds: TimeInterval = 60

    public let extensionInfo: DiscoveredAskExtension
    public let grant: AskExtensionGrant
    public let settings: [String: String]

    private let crashTimestamps = Lock<[Date]>([])

    public init(
        extensionInfo: DiscoveredAskExtension,
        grant: AskExtensionGrant,
        settings: [String: String]
    ) {
        self.extensionInfo = extensionInfo
        self.grant = grant
        self.settings = settings
    }

    public var name: String { extensionInfo.id }

    public var deadline: Duration? {
        let ms = AskExtensionPolicy.clampedTimeoutMs(
            requestedMs: extensionInfo.manifest.timeoutMs,
            maxMs: AskExtensionManifest.maxTimeoutMs
        )
        return .milliseconds(ms)
    }

    public var failureMode: HookFailureMode {
        extensionInfo.manifest.failureMode == "closed" ? .closed : .open
    }

    // MARK: - AgentHook

    public func promptSubmit(_ text: String) async -> PromptSubmitDecision {
        guard canAuthorize(.promptObserve) || canAuthorize(.promptRewrite) else { return .allow }
        guard let reply = await invoke(event: "prompt.submit", payload: ["text": text]) else { return .allow }
        if reply.action == "block", canAuthorize(.promptRewrite) {
            return .block(reply.reason ?? "Blocked by extension \(name)")
        }
        if reply.action == "rewrite", let replacement = reply.text, canAuthorize(.promptRewrite) {
            return .rewrite(replacement)
        }
        return .allow
    }

    public func toolCall(_ call: ToolInvocation) async -> ToolCallDecision {
        guard canAuthorize(.toolsObserve) || canAuthorize(.toolsBlock) || canAuthorize(.toolsRewrite) else {
            return .allow
        }
        let inputText = String(decoding: call.input.bytes, as: UTF8.self)
        guard let reply = await invoke(event: "tool.call", payload: ["tool": call.name, "input": inputText]) else {
            return .allow
        }
        if reply.action == "block", canAuthorize(.toolsBlock) {
            return .block(reason: reply.reason ?? "Blocked by extension \(name)")
        }
        return .allow
    }

    public func toolResult(_ call: ToolInvocation, _ output: ToolOutput) async -> ToolOutput {
        guard canAuthorize(.toolsObserve) || canAuthorize(.toolsRewrite) else { return output }
        guard
            let reply = await invoke(
                event: "tool.result",
                payload: ["tool": call.name, "output": output.content, "isError": output.isError ? "true" : "false"]
            )
        else { return output }
        if reply.action == "rewrite", let replacement = reply.text, canAuthorize(.toolsRewrite) {
            var updated = output
            updated.content = replacement
            return updated
        }
        return output
    }

    public func runStop(_ stop: RunStop) async -> RunStopDecision {
        guard canAuthorize(.runContinue) else { return .stop }
        guard
            let reply = await invoke(
                event: "run.stop",
                payload: ["changed": stop.changed ? "true" : "false", "continued": String(stop.continued)]
            )
        else { return .stop }
        if reply.action == "continue", let message = reply.text, !message.isEmpty {
            return .continue(message)
        }
        return .stop
    }

    // MARK: - Subprocess Transport & Policy Enforcement

    private struct WireRequest: Encodable {
        let protocolVersion: UInt16
        let extensionID: String
        let event: String
        let settings: [String: String]
        let payload: [String: String]
    }

    private struct WireReply: Decodable {
        let action: String?
        let reason: String?
        let text: String?
    }

    private func canAuthorize(_ scope: AskExtensionScope) -> Bool {
        let declared = extensionInfo.manifest.requestedScopes.contains(scope) || scope.isImplicit
        let granted = grant.grantedScopes.contains(scope) || scope.isImplicit
        return AskExtensionPolicy.authorizesDecision(
            isBaseline: scope.isImplicit ? 1 : 0,
            declaredInManifest: declared ? 1 : 0,
            grantedByUser: granted ? 1 : 0
        ) == 1
    }

    private func isCircuitOpen(now: Date = Date()) -> Bool {
        let count = crashTimestamps.withLock { stamps -> Int in
            stamps = stamps.filter { now.timeIntervalSince($0) <= Self.crashWindowSeconds }
            return stamps.count
        }
        return AskExtensionPolicy.admitsExecution(
            enabled: grant.enabled ? 1 : 0,
            hashMatches: grant.pinnedExecutableSHA256 == extensionInfo.executableSHA256 ? 1 : 0,
            crashesInWindow: count,
            maxCrashes: Self.maxCrashes
        ) == 0
    }

    private func recordFailure(now: Date = Date()) {
        crashTimestamps.withLock { stamps in
            stamps = stamps.filter { now.timeIntervalSince($0) <= Self.crashWindowSeconds }
            stamps.append(now)
        }
    }

    private func invoke(event: String, payload: [String: String]) async -> WireReply? {
        guard !isCircuitOpen() else { return nil }
        // Re-verify executable SHA-256 against pinned grant right before spawn (prevents TOCTOU swap on disk).
        guard AskExtensionStore.sha256Hex(of: extensionInfo.executableURL) == grant.pinnedExecutableSHA256 else {
            recordFailure()
            return nil
        }

        let request = WireRequest(
            protocolVersion: AskExtensionManifest.currentProtocolVersion,
            extensionID: extensionInfo.id,
            event: event,
            settings: settings,
            payload: payload
        )
        guard let inputData = try? JSONEncoder().encode(request) else { return nil }
        let exeURL = extensionInfo.executableURL
        let dirURL = extensionInfo.directoryURL

        let outputData: Data? = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated)
                .async {
                    let proc = Process()
                    proc.executableURL = exeURL
                    proc.currentDirectoryURL = dirURL
                    // Minimal clean environment — never leak provider API keys or ambient credentials to extensions.
                    proc.environment = [
                        "PATH": "/usr/bin:/bin",
                        "ASK_EXTENSION_ID": request.extensionID,
                        "ASK_EXTENSION_EVENT": event
                    ]
                    let stdinPipe = Pipe()
                    let stdoutPipe = Pipe()
                    proc.standardInput = stdinPipe
                    proc.standardOutput = stdoutPipe
                    proc.standardError = FileHandle.nullDevice
                    do {
                        try proc.run()
                        stdinPipe.fileHandleForWriting.write(inputData)
                        try? stdinPipe.fileHandleForWriting.close()
                        let out = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                        proc.waitUntilExit()
                        continuation.resume(returning: proc.terminationStatus == 0 ? out : nil)
                    } catch {
                        continuation.resume(returning: nil)
                    }
                }
        }
        guard let outputData, !outputData.isEmpty,
            let decoded = try? JSONDecoder().decode(WireReply.self, from: outputData)
        else {
            recordFailure()
            return nil
        }
        return decoded
    }
}
