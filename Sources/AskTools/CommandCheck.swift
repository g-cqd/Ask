internal import Foundation

/// A command checked before it runs (roadmap 0188): parsed by the shell that will run it, without running anything, and, for bash or
/// sh, read by shellcheck when it is on the PATH. A command that does not parse is not run; one shellcheck finds fault with is refused once
/// (``BashTool``), and its findings are told again with the result of a command that failed.
///
/// Parsing runs nothing: `-n` reads without executing, the environment is the PATH alone (no `BASH_ENV`, which bash would source even
/// then), zsh skips its startup files (`-f`) and fish its configuration. shellcheck reads the command from its input and no
/// `.shellcheckrc` (`--norc`). Costs measured on an M3: 2 to 8 ms to parse, about 23 ms for shellcheck, which is its start alone; so
/// it starts while the shell parses, and a command that does not parse does not wait for it (diary 2026-11-14-07). A check that cannot
/// run lets the command run as it would have; one that takes more than 3 s does too, and the result says it was not checked.
enum CommandCheck {
    struct Result: Sendable, Equatable {
        /// What the shell said, when the command does not parse.
        var syntaxError: String?
        /// shellcheck's warnings and errors, one a line, at most ``maximumFindings``.
        var findings: [String] = []
        /// Whether the parse or shellcheck ran past the deadline, so the command runs unchecked.
        var unchecked = false

        /// Whether the check had nothing to say: the command parses, shellcheck found nothing, and both finished.
        var isClean: Bool { syntaxError == nil && findings.isEmpty && !unchecked }
    }

    static let maximumFindings = 5
    static let deadline = Duration.seconds(3)
    /// Findings a single command cannot judge or that are style-only in interactive commands, told with a failure but never refusing:
    /// a variable from the environment (SC2154), one only a child or a later command reads (SC2034), `done` as a word (SC1010),
    /// `ls | grep` (SC2010), `find | xargs` (SC2038), and a single-item loop (SC2043).
    static let unjudgeable = ["[SC2154]", "[SC2034]", "[SC1010]", "[SC2010]", "[SC2038]", "[SC2043]"]

    /// Whether `finding` refuses the command it was found in.
    static func refuses(_ finding: String) -> Bool {
        !unjudgeable.contains { finding.hasSuffix($0) }
    }

    /// Runs one of a check's programs to its end: ``run(_:_:input:environment:deadline:)``, unless a test gives its own, so that the
    /// order of a check's two parts is tested without a process and without holding a thread (diary 2026-11-15-02).
    typealias Runner =
        @Sendable (
            _ executable: String, _ arguments: [String], _ input: String?, _ environment: [String: String],
            _ deadline: Duration
        ) async -> Outcome

    static func check(
        _ command: String,
        shell: String,
        path: String?,
        deadline: Duration = deadline,
        run: @escaping Runner = CommandCheck.run
    ) async -> Result {
        let name = (shell as NSString).lastPathComponent
        let parse = parsing(command, with: name)
        let environment = environment(path: path)
        var result = Result()
        let shellcheck = name == "bash" || name == "sh" ? executable("shellcheck", path: path) : nil
        let lint = shellcheck.map { shellcheck in
            Task { await run(shellcheck, linting(name), command, environment, deadline) }
        }
        let parsed = await run(shell, parse, nil, environment, deadline)
        result.unchecked = parsed == .late
        if case .ran(let parsed) = parsed, parsed.status != 0 {
            let said = parsed.error.trimmingCharacters(in: .whitespacesAndNewlines)
            result.syntaxError = said.isEmpty ? "\(name) could not parse it" : said
            return result
        }
        guard let linted = await lint?.value else { return result }
        if linted == .late { result.unchecked = true }
        if case .ran(let checked) = linted {
            result.findings = checked.output.split(separator: "\n").prefix(maximumFindings)
                .map {
                    String($0.hasPrefix("-:") ? $0.dropFirst(2) : $0[...])
                }
        }
        return result
    }

    /// The arguments that make `shell` parse `command` without running it, nor its startup files.
    static func parsing(_ command: String, with shell: String) -> [String] {
        switch shell {
            case "zsh": ["-f", "-n", "-c", command]
            case "fish": ["--no-config", "--no-execute", "-c", command]
            default: ["-n", "-c", command]
        }
    }

    /// shellcheck's arguments for a command of `dialect` on its input: no `.shellcheckrc`, warnings and errors, one finding a line.
    static func linting(_ dialect: String) -> [String] {
        ["--norc", "-s", dialect, "-S", "warning", "-f", "gcc", "-"]
    }

    /// The environment a check runs in: the PATH, and nothing else that a shell could act on (`BASH_ENV`, `ENV`, `ZDOTDIR`).
    static func environment(path: String?) -> [String: String] {
        ["PATH": path ?? "/usr/bin:/bin"]
    }

    /// The first executable called `name` in `path`'s directories.
    static func executable(_ name: String, path: String?) -> String? {
        (path ?? "").split(separator: ":").map { "\($0)/\(name)" }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    struct Ran: Sendable, Equatable {
        let status: Int32
        let output: String
        let error: String
    }

    /// How a check's program ended.
    enum Outcome: Sendable, Equatable {
        case ran(Ran)
        /// It could not start.
        case missing
        /// It outlived its deadline and was stopped.
        case late
    }

    /// `executable` run to its end with `arguments`, stopped at `deadline`.
    static func run(
        _ executable: String,
        _ arguments: [String],
        input: String? = nil,
        environment: [String: String],
        deadline: Duration
    ) async -> Outcome {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment
            process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            let output = Pipe()
            let error = Pipe()
            let feed = Pipe()
            process.standardOutput = output
            process.standardError = error
            process.standardInput = feed
            do { try process.run() } catch { return .missing }
            // Before the input is written: a program that never reads it is stopped at the deadline, which ends the write.
            let watchdog = CheckWatchdog(process, deadline: deadline)
            if let input {
                // A program that ended without reading (a shellcheck that fails to start) makes the write fail, where it would
                // have ended ask with SIGPIPE.
                _ = fcntl(feed.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                // try?: the program's status, read below, says what happened to it; an input it did not take is not a failure of ask's
                try? feed.fileHandleForWriting.write(contentsOf: Data(input.utf8))
            }
            try? feed.fileHandleForWriting.close()
            let out = output.fileHandleForReading.readDataToEndOfFile()
            let err = error.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            watchdog.cancel()
            if watchdog.stopped { return .late }
            guard process.terminationReason == .exit else { return .missing }
            return .ran(
                Ran(
                    status: process.terminationStatus,
                    output: String(decoding: out, as: UTF8.self),
                    error: String(decoding: err, as: UTF8.self)
                )
            )
        }
        .value
    }
}
