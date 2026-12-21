internal import AemiJSON
internal import AemiKernel
internal import Foundation

#if canImport(Darwin)
    internal import Darwin
#elseif canImport(Glibc)
    internal import Glibc
#endif

extension ProcessExtensionHook {
    struct WireRequest: Encodable {
        let protocolVersion: UInt16
        let extensionID: String
        let event: String
        let settings: [String: String]
        let payload: [String: String]
    }

    struct WireReply: Decodable {
        let action: String?
        let reason: String?
        let text: String?
    }

    struct SubprocessInvocation: Sendable {
        let executableURL: URL
        let workingDirectoryURL: URL
        let extensionID: String
        let event: String
        let inputData: Data
        let sandboxPolicy: SandboxPolicy
        let timeoutMs: Int
    }

    private static let installSIGPIPEIgnore: Void = {
        _ = signal(SIGPIPE, SIG_IGN)
    }()

    /// Builds a deny-default `SandboxPolicy` enforcing `network.access` and `filesystem.read` scopes,
    /// protecting credentials and the extension's own binary from tampering, and blocking pasteboard snooping.
    public static func extensionSandboxPolicy(
        extensionDirectory: String,
        workingDirectory: String?,
        allowNetwork: Bool,
        allowFilesystemRead: Bool,
        home: String? = nil
    ) -> SandboxPolicy {
        let extDir = CanonicalPath.of(extensionDirectory, relativeTo: "/") ?? extensionDirectory
        var readRoots = [extDir]
        if allowFilesystemRead, let workingDirectory,
            let canonicalWorkspace = CanonicalPath.of(workingDirectory, relativeTo: "/")
        {
            readRoots.append(canonicalWorkspace)
        }
        let resolvedHome = home ?? NSHomeDirectory()
        let homeCanon = CanonicalPath.of(resolvedHome, relativeTo: "/") ?? resolvedHome
        let secretDirs =
            StandardProtections.secretDirectories.map { SandboxRule(homeCanon + "/" + $0, .subpath) }
            + [
                SandboxRule(homeCanon + "/.ssh", .subpath),
                SandboxRule(homeCanon + "/.local/state/ask", .subpath)
            ]
        let secretFiles =
            StandardProtections.secretFiles.map { SandboxRule(homeCanon + "/" + $0, .literal) }
            + [
                SandboxRule(homeCanon + "/.config/ask/credentials", .prefix),
                SandboxRule(homeCanon + "/.config/ask/extensions/grants.json", .literal)
            ]
        return SandboxPolicy(
            network: allowNetwork ? .any : .none,
            write: .roots([]),
            read: .roots(readRoots),
            denyRead: secretDirs + secretFiles,
            denyWrite: [SandboxRule(extDir, .subpath)],
            denyPasteboard: true
        )
    }

    func invoke(event: String, payload: [String: String]) async -> WireReply? {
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
        var encoder = AemiJSON.JSONEncoder()
        encoder.options.keyOrder = .sorted
        guard let inputData = try? encoder.encode(request) else { return nil }
        let policy = Self.extensionSandboxPolicy(
            extensionDirectory: extensionInfo.directoryURL.path,
            workingDirectory: workingDirectory,
            allowNetwork: canAuthorize(.networkAccess),
            allowFilesystemRead: canAuthorize(.filesystemRead)
        )
        let invocation = SubprocessInvocation(
            executableURL: extensionInfo.executableURL,
            workingDirectoryURL: extensionInfo.directoryURL,
            extensionID: request.extensionID,
            event: event,
            inputData: inputData,
            sandboxPolicy: policy,
            timeoutMs: timeoutMilliseconds
        )
        let outputData = await Self.runSubprocess(invocation)
        var decoder = AemiJSON.JSONDecoder()
        decoder.options = JSONParseOptions(duplicateKeys: .throwError)
        guard let outputData, !outputData.isEmpty,
            let decoded = try? decoder.decode(WireReply.self, from: outputData)
        else {
            recordFailure()
            return nil
        }
        return decoded
    }

    /// Runs the extension subprocess with a clean environment, macOS Seatbelt sandboxing, async stdin writing,
    /// bounded chunked stdout reading (1 MiB cap), and `SIGTERM`→`SIGKILL` timeout enforcement.
    static func runSubprocess(_ invocation: SubprocessInvocation) async -> Data? {
        _ = installSIGPIPEIgnore
        return await withCheckedContinuation { continuation in
            let queue = DispatchQueue.global(qos: .userInitiated)
            let gate = Locked<CheckedContinuation<Data?, Never>?>(continuation)
            let finish: @Sendable (Data?) -> Void = { value in
                let pending: CheckedContinuation<Data?, Never>? = gate.withLock { slot in
                    let taken = slot
                    slot = nil
                    return taken
                }
                pending?.resume(returning: value)
            }
            queue.async { executeSubprocess(invocation, on: queue, finish: finish) }
        }
    }

    private static func executeSubprocess(
        _ invocation: SubprocessInvocation,
        on queue: DispatchQueue,
        finish: @escaping @Sendable (Data?) -> Void
    ) {
        let proc = configuredProcess(invocation)
        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        proc.standardInput = stdinPipe
        proc.standardOutput = stdoutPipe
        proc.standardError = FileHandle.nullDevice

        let timedOut = Locked<Bool>(false)
        let hardKiller = DispatchWorkItem { forceKillIfRunning(proc) }
        let killer = DispatchWorkItem {
            timedOut.withLock { $0 = true }
            if proc.isRunning { proc.terminate() }
            queue.asyncAfter(deadline: .now() + .milliseconds(150), execute: hardKiller)
            finish(nil)
        }
        queue.asyncAfter(deadline: .now() + .milliseconds(invocation.timeoutMs), execute: killer)

        do {
            try proc.run()
            queue.async {
                defer { try? stdinPipe.fileHandleForWriting.close() }
                try? stdinPipe.fileHandleForWriting.write(contentsOf: invocation.inputData)
            }
            guard let collected = readBoundedStdout(from: stdoutPipe.fileHandleForReading) else {
                forceKillIfRunning(proc)
                killer.cancel()
                hardKiller.cancel()
                proc.waitUntilExit()
                finish(nil)
                return
            }
            proc.waitUntilExit()
            killer.cancel()
            hardKiller.cancel()
            let didTimeout = timedOut.withLock { $0 }
            finish((!didTimeout && proc.terminationStatus == 0) ? collected : nil)
        } catch {
            killer.cancel()
            hardKiller.cancel()
            finish(nil)
        }
    }

    private static func configuredProcess(_ invocation: SubprocessInvocation) -> Process {
        let proc = Process()
        #if os(macOS)
            let profile = SeatbeltProfile(invocation.sandboxPolicy)
            proc.executableURL = URL(filePath: "/usr/bin/sandbox-exec")
            proc.arguments = profile.arguments + [invocation.executableURL.path]
        #else
            proc.executableURL = invocation.executableURL
        #endif
        proc.currentDirectoryURL = invocation.workingDirectoryURL
        proc.environment = [
            "PATH": "/usr/bin:/bin",
            "ASK_EXTENSION_ID": invocation.extensionID,
            "ASK_EXTENSION_EVENT": invocation.event
        ]
        return proc
    }

    private static func readBoundedStdout(from reader: FileHandle) -> Data? {
        var collected = Data()
        while true {
            let remaining = (maxOutputBytes + 1) - collected.count
            guard remaining > 0 else { return nil }
            let chunk = (try? reader.read(upToCount: min(65_536, remaining))) ?? Data()
            if chunk.isEmpty { return collected }
            collected.append(chunk)
            if collected.count > maxOutputBytes { return nil }
        }
    }

    private static func forceKillIfRunning(_ proc: Process) {
        let pid = proc.processIdentifier
        if proc.isRunning { proc.terminate() }
        if pid > 0 && proc.isRunning { _ = kill(pid, SIGKILL) }
    }
}
