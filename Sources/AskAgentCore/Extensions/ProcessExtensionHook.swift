internal import AemiJSON
internal import AemiKernel
internal import AskAI
internal import Foundation

/// Out-of-process `AgentHook` executing an approved Ask extension binary with a single JSON request on stdin
/// and bounded JSON decision on stdout, enforcing `AskExtensionPolicy` scope ceilings, hard wall-clock
/// termination on timeout, and a 3-strikes circuit breaker (ADR-0028).
public final class ProcessExtensionHook: AgentHook, Sendable {
    public static let maxCrashes = 3
    /// Maximum stdout bytes accepted from an extension reply (1 MiB) to prevent memory-exhaustion DoS.
    public static let maxOutputBytes = 1_048_576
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
        .milliseconds(timeoutMilliseconds)
    }

    public var failureMode: HookFailureMode {
        extensionInfo.manifest.failureMode == "closed" ? .closed : .open
    }

    private var timeoutMilliseconds: Int {
        AskExtensionPolicy.clampedTimeoutMs(
            requestedMs: extensionInfo.manifest.timeoutMs,
            maxMs: AskExtensionManifest.maxTimeoutMs
        )
    }

    // MARK: - AgentHook

    public func promptSubmit(_ text: String) async -> PromptSubmitDecision {
        guard canAuthorize(.promptObserve) || canAuthorize(.promptRewrite) else { return .allow }
        guard let reply = await invoke(event: "prompt.submit", payload: ["text": text]) else {
            return failureMode == .closed ? .block("Extension \(name) failed (fail-closed)") : .allow
        }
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
            return failureMode == .closed ? .block(reason: "Extension \(name) failed (fail-closed)") : .allow
        }
        if reply.action == "block", canAuthorize(.toolsBlock) {
            return .block(reason: reply.reason ?? "Blocked by extension \(name)")
        }
        if reply.action == "rewrite", let replacement = reply.text, canAuthorize(.toolsRewrite),
            let validated = try? JSONObject(validating: Array(replacement.utf8))
        {
            return .rewrite(validated)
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

    public func sessionStart(sessionPath: String) async -> SessionStartDecision {
        guard canAuthorize(.sessionObserve) else { return .allow }
        _ = await invoke(event: "session.start", payload: ["sessionPath": sessionPath])
        return .allow
    }

    public func sessionEnd(sessionPath: String) async {
        guard canAuthorize(.sessionObserve) else { return }
        _ = await invoke(event: "session.end", payload: ["sessionPath": sessionPath])
    }
}

extension ProcessExtensionHook {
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
        let outputData = await Self.runSubprocess(
            executableURL: extensionInfo.executableURL,
            workingDirectoryURL: extensionInfo.directoryURL,
            extensionID: request.extensionID,
            event: event,
            inputData: inputData,
            timeoutMs: timeoutMilliseconds
        )
        guard let outputData, !outputData.isEmpty,
            let decoded = try? JSONDecoder().decode(WireReply.self, from: outputData)
        else {
            recordFailure()
            return nil
        }
        return decoded
    }

    /// Runs the extension subprocess with a clean environment, hard timeout termination, and 1 MiB stdout cap.
    private static func runSubprocess(
        executableURL: URL,
        workingDirectoryURL: URL,
        extensionID: String,
        event: String,
        inputData: Data,
        timeoutMs: Int
    ) async -> Data? {
        await withCheckedContinuation { continuation in
            let queue = DispatchQueue.global(qos: .userInitiated)
            queue.async {
                let proc = Process()
                proc.executableURL = executableURL
                proc.currentDirectoryURL = workingDirectoryURL
                proc.environment = [
                    "PATH": "/usr/bin:/bin",
                    "ASK_EXTENSION_ID": extensionID,
                    "ASK_EXTENSION_EVENT": event
                ]
                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                proc.standardInput = stdinPipe
                proc.standardOutput = stdoutPipe
                proc.standardError = FileHandle.nullDevice

                let timedOut = Locked<Bool>(false)
                let killer = DispatchWorkItem {
                    timedOut.withLock { $0 = true }
                    if proc.isRunning { proc.terminate() }
                }
                queue.asyncAfter(deadline: .now() + .milliseconds(timeoutMs), execute: killer)

                do {
                    try proc.run()
                    stdinPipe.fileHandleForWriting.write(inputData)
                    try? stdinPipe.fileHandleForWriting.close()
                    var collected = Data()
                    let reader = stdoutPipe.fileHandleForReading
                    while collected.count <= maxOutputBytes {
                        let chunk = reader.availableData
                        if chunk.isEmpty { break }
                        collected.append(chunk)
                    }
                    if collected.count > maxOutputBytes {
                        if proc.isRunning { proc.terminate() }
                        killer.cancel()
                        proc.waitUntilExit()
                        continuation.resume(returning: nil)
                        return
                    }
                    proc.waitUntilExit()
                    killer.cancel()
                    let didTimeout = timedOut.withLock { $0 }
                    continuation.resume(returning: (!didTimeout && proc.terminationStatus == 0) ? collected : nil)
                } catch {
                    killer.cancel()
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
