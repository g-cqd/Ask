internal import Foundation
internal import Testing

/// Roadmap 0101: system APIs before subprocesses (`development/WHITE-PAPER.md`, "System APIs before subprocesses"). A process is
/// started only where the inventory says why; a new one fails here until it is added to the inventory, with its reason.
@Suite("Processes are started only where the inventory says why")
struct SubprocessInventoryTests {
    /// Each file that may start a process, and why no system API does the job.
    // An MCP stdio server is a process by the protocol: AemiMCP's StdioTransport starts it (ADR-0171), from
    // MCPHub+Transport.swift, so no file of ask's starts it.
    private static let inventory: [String: String] = [
        "Job.swift": "the model's commands: running them is the bash tool's point",
        "JobProcess.swift": "the model's commands, under sandbox-exec, which has no public API replacement",
        "BashTool.swift": "the bash tool's types for the commands it starts",
        "JobWatchdog+Process.swift": "must outlive a SIGKILL of ask, which only another process can",
        "SelfCheck.swift": "a new build of ask must be started to show it can start, before a reload",
        "ProjectLister.swift": "git is the authority on what it ignores",
        "Reexec.swift": "/reload replaces ask with its new build: execve, not a child",
        "OpenerLaunch.swift": "the person's own opener command, started on their click (ADR-0148)",
        "CommandCheck.swift":
            "a command is parsed by the shell that will run it, and read by shellcheck, before it runs (ADR-0139)",
        "MediaDecodeHost.swift":
            "untrusted image, PDF, and video decoding runs in a zero-network Seatbelt child under sandbox-exec (N-A2 / R-DES-2)",
        "GatewaySessionStarter.swift":
            "a gateway controller's start request opens a new interactive ask session in its own pseudo-terminal (ADR-0170)",
        "ProcessExtensionHook+Subprocess.swift":
            "out-of-process Ask extensions execute as Seatbelt-confined sandbox-exec subprocesses with hard timeout and stdout bounds"
    ]

    private static let launches = [
        "import Subprocess", "Subprocess.run(", "posix_spawn(", "posix_spawnp(", "execve(", "execv(", "execvp(",
        "Process()",
        "popen(", "system("
    ]

    @Test func `no file outside the inventory starts a process`() throws {
        var root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: root.appending(path: "Package.swift").path) {
            root = root.deletingLastPathComponent()
            try #require(root.path != "/", "could not locate the repository root")
        }
        var offenders: [String] = []
        var used: Set<String> = []
        let walker = FileManager.default.enumerator(
            at: root.appending(path: "Sources"),
            includingPropertiesForKeys: nil
        )
        for case let url as URL in walker ?? FileManager.default.enumerator(atPath: "/")!
        where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            for (number, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
            where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                && Self.launches.contains(where: line.contains)
            {
                if Self.inventory[url.lastPathComponent] == nil {
                    offenders.append("\(url.lastPathComponent):\(number + 1)")
                } else {
                    used.insert(url.lastPathComponent)
                }
            }
        }
        #expect(
            offenders.isEmpty,
            "A process is started outside the inventory: use a system API, or add the file with its reason: \(offenders)"
        )
        #expect(
            used == Set(Self.inventory.keys),
            "Inventory entries that start nothing any more: \(Set(Self.inventory.keys).subtracting(used))"
        )
    }
}
