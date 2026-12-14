public import AskAI
public import AskAgentCore
internal import Foundation
internal import Subprocess
internal import Synchronization
internal import System

/// `bash`: runs a command in the working directory and returns its combined output and how it ended.
///
/// - Every command is a ``Job`` in its own session, so teardown reaches every process it started and never ask's
///   own process group. Teardown on timeout or abort: SIGTERM to the group, a grace period, then SIGKILL.
/// - Without `yield_seconds`, standard input is closed, so a command that waits for input ends instead of
///   hanging, and the command is stopped at its timeout.
/// - With `yield_seconds`, a command still running then is left running as a job, with standard input open,
///   controlled with `job` (ADR-0027).
/// - Output is kept as a 512 KiB head and tail. The whole of it goes to a file when the context has an output
///   directory, and the file is kept when the result would be cut, so the model can read what was cut.
public struct BashTool: ArgumentTool {
    public struct Arguments: Decodable, Sendable {
        let command: String
        let cwd: String?
        let shell: String?
        let timeoutSeconds: Int?
        let waitForOutput: String?
        let yieldSeconds: Int?
        let waitForPort: Int?
        let waitForFile: String?
        enum CodingKeys: String, CodingKey {
            case command, cwd
            case timeoutSeconds = "timeout_seconds"
            case yieldSeconds = "yield_seconds"
            case waitForOutput = "wait_for_output"
            case waitForPort = "wait_for_port"
            case waitForFile = "wait_for_file"
            case shell
        }
    }

    /// What tests observe, through an internal hook.
    enum Event: Sendable {
        case output([UInt8])
    }

    public static let defaultTimeout = 120
    public static let maximumTimeout = 600
    /// How a command stopped for its deadline ends its output.
    static let timedOutMark = "[timed out after"
    /// How a command stopped by the person ends its output.
    static let abortedMark = "[aborted; the command and its children were stopped]"
    /// How a command that could not start is told.
    static let startFailure = "bash could not start: "
    static let keptBytes = 512 << 10

    public let definition: ToolDefinition

    private let access: JobAccess
    private let observe: @Sendable (Event) -> Void
    /// The commands refused once for shellcheck's findings, and those found clean, which are not checked again.
    let refused = RefusedCommands(), clean = CleanCommands()

    /// A bash tool with its own job table, timing out on the continuous clock.
    public init() { self.init(jobs: JobTable()) }

    /// A bash tool whose jobs live in `jobs`, shared with the job tools.
    public init(jobs: JobTable, commandEnvironment: CommandEnvironment = .inherit) {
        self.init(jobs: jobs, clock: ContinuousClock(), commandEnvironment: commandEnvironment) { _ in }
    }

    init(
        jobs: JobTable = JobTable(),
        clock: any Clock<Duration>,
        commandEnvironment: CommandEnvironment = .inherit,
        observe: @escaping @Sendable (Event) -> Void
    ) {
        access = JobAccess(jobs: jobs, clock: clock)
        definition = Self.makeDefinition(shell: jobs.commandShell(nil, policy: commandEnvironment))
        self.observe = observe
    }

    public func run(_ arguments: Arguments, in context: ToolContext) async throws(ToolFailure) -> ToolOutput {
        let runContext = try Self.resolveWorkingDirectory(arguments.cwd, in: context)
        let readiness = try ShellReadiness.select(
            output: arguments.waitForOutput,
            port: arguments.waitForPort,
            file: arguments.waitForFile,
            in: runContext
        )
        if let shell = arguments.shell, !JobTable.isShell(shell) {
            throw ToolFailure(
                "shell must name a shell's absolute path, such as /bin/bash; the command to run goes in command."
            )
        }
        let shell = access.jobs.commandShell(arguments.shell, in: runContext)
        let checked = await check(arguments.command, shell: shell, path: access.jobs.visiblePath(in: runContext))
        try refuse(arguments.command, shell: shell, checked)
        let yield = arguments.yieldSeconds.map { Swift.min(Swift.max(1, $0), Self.maximumTimeout) }
        let timeout = Swift.min(Swift.max(1, arguments.timeoutSeconds ?? Self.defaultTimeout), Self.maximumTimeout)
        let limit = readiness == nil ? (yield ?? timeout) : timeout
        var result = try await launch(
            arguments.command,
            shell: shell,
            readiness: readiness,
            yield: yield,
            limit: limit,
            in: runContext
        )
        // Told when the command failed, where they may say why; a command that succeeded needs no lint.
        Self.annotate(&result, checked)
        noteSwiftBuildOrTest(arguments.command, in: runContext.workingDirectory, result: &result)
        return result
    }

    private static func resolveWorkingDirectory(_ cwd: String?, in context: ToolContext) throws(ToolFailure)
        -> ToolContext
    {
        guard let cwd else { return context }
        let url = try FileTools.authorized(cwd, for: [.read], in: context)
        var isDir = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else {
            throw ToolFailure("No directory at \(cwd).")
        }
        guard isDir.boolValue else {
            throw ToolFailure("\(cwd) is not a directory.")
        }
        return context.inDirectory(url.path)
    }

    private func noteSwiftBuildOrTest(_ command: String, in directory: String, result: inout ToolOutput) {
        let now = ContinuousClock.now
        if !result.isError, command.contains("swift build") {
            access.jobs.noteSwiftBuild(in: directory, at: now)
        } else if command.contains("swift test"), !command.contains("--skip-build"),
            access.jobs.hadRecentSwiftBuild(in: directory, now: now)
        {
            result.content +=
                "\n[tip: swift build just ran here; pass --skip-build to swift test so SwiftPM does not rebuild]"
        }
    }

    /// Starts `command` as a job and waits for it: until it ends, `readiness` holds, or `limit` seconds have passed.
    private func launch(
        _ command: String,
        shell: String,
        readiness: ShellReadiness?,
        yield: Int?,
        limit: Int,
        in context: ToolContext,
        forPerson: Bool = false
    ) async throws(ToolFailure) -> ToolOutput {
        let observe = observe
        let job = access.jobs.start(
            command,
            in: context,
            keepsInputOpen: yield != nil || readiness != nil,
            keeping: Self.keptBytes,
            shell: shell
        ) {
            observe(.output($0))
        }
        do {
            let clock = access.clock
            // The person may send the command to the background while the model waits on it (roadmap 0173).
            let outcome =
                try await access.jobs.foreground.race {
                    try await JobWaiting.wait(for: job, readiness: readiness, seconds: limit, clock: clock, in: context)
                } ?? .backgrounded
            let output = await Self.output(
                of: outcome,
                job: job,
                readiness: readiness,
                yield: yield,
                limit: limit,
                notifies: !forPerson
            )
            // An end that came between the wait and the job being left running is told now; any other, when it comes. Once either way.
            if output.backgroundJob != nil { access.jobs.announceEnd(of: job) }
            return output
        } catch {
            job.stop()
            await job.ended()
            // The wait throws only ToolFailure; the race around it widens the type, not what it throws.
            throw error as? ToolFailure ?? ToolFailure("The command's wait failed: \(error)")
        }
    }

    /// How long the person's own command (`!`, note n56) is waited for before it is left running as a job.
    public static let personYield = 5

    /// Runs the person's own `!` command (note n56), as `run` runs the model's, with what the owner chose on 2026-11-11: `shell` is
    /// theirs (their `$SHELL`; one that is no shell gives the model's), the context's sandbox holds, and nothing is asked or refused for shellcheck's findings, since they wrote it. Still running
    /// after ``personYield`` seconds, it goes on as a job.
    public func runForPerson(_ command: String, shell: String?, in context: ToolContext) async -> ToolOutput {
        // Their login shell when it is one; else the one their model's commands get.
        let shell = shell.flatMap { JobTable.isShell($0) ? $0 : nil } ?? access.jobs.commandShell(nil, in: context)
        do {
            let output = try await launch(
                command,
                shell: shell,
                readiness: nil,
                yield: Self.personYield,
                limit: Self.personYield,
                in: context,
                // The person's own command: its end is theirs to see, not the model's to be told of.
                forPerson: true
            )
            return output
        } catch {
            return error.output
        }
    }

    /// The result of a command that ended: its output, where the whole of it is if that was too long, and
    /// how it ended.
    static func finished(_ job: Job) -> ToolOutput {
        job.markEndReported()
        let printed = job.printed
        let cut = printed.bytes > OutputCap.standard.maximumBytes || printed.lines >= OutputCap.standard.maximumLines
        if !cut { job.discardFile() }
        let output = job.takeOutput()
        let body = body(output) + (cut ? JobWaiting.fileLine(job) : "") + sandboxNote(for: job, output: output)
        switch job.status {
            case .exited(0): return ToolOutput(body + "[exit 0]")
            case .failedToStart(let reason): return .error(Self.startFailure + reason)
            case let status: return .error(body + "[\(status)]")
        }
    }

    /// A note only for a program that starts a sandbox of its own (SwiftPM, for a manifest it has not cached): Seatbelt does not nest,
    /// and the way out is a flag that is the program's, so naming it costs the model nothing about this run's policy. A refused command
    /// gets no note at all: the operating system's own "Operation not permitted" is already in the output, and what protects what
    /// stays with the user (ADR-0115).
    static func sandboxNote(for job: Job, output: String) -> String {
        guard !job.sandbox.isUnrestricted, output.contains("sandbox_apply: Operation not permitted") else { return "" }
        return nestedSandboxNote
    }

    static let nestedSandboxNote =
        "[A program in this command tried to start a sandbox of its own, which is not available here; "
        + "if it has a --disable-sandbox option, use it.]\n"

    static func body(_ text: String) -> String { text.isEmpty ? "" : (text.hasSuffix("\n") ? text : text + "\n") }
}
