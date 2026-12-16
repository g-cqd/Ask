internal import AemiLisp
internal import AemiMCP
internal import AemiSeatbelt
internal import AskCodemode
internal import Foundation
internal import Synchronization

/// The Python a codemode script runs on (ADR-0156): the first `python3` on the `PATH` (the owner, 2026-11-16), in a process
/// that can reach its own interpreter and nothing else, compiled through `AemiSeatbelt` (`SeatbeltConfig` / `SeatbeltParameters`).
enum CodemodePython {
    /// An interpreter as it really is on disk: where a `python3` leads, links followed.
    struct Interpreter: Sendable, Equatable {
        /// The program that runs.
        let executable: String
        /// Where its standard library and its own libraries are: `sys.base_prefix` and `sys.base_exec_prefix`.
        let roots: [String]
    }

    /// What asks a Python where it is. Isolated (`-I`, `-S`): it reads no variable, no user site, no startup file.
    private static let whereItIs =
        "import os, sys\nfor p in (sys.executable, sys.base_prefix, sys.base_exec_prefix): print(os.path.realpath(p))"

    /// The first `python3` on `path`.
    static func first(onPath path: String?) -> String? { CommandCheck.executable("python3", path: path) }

    /// Hermit read-only discovery profile built via `AemiSeatbelt` for non-system `python3` binaries (security audit 2026-11-22, HIGH-09).
    static let questionProfile: String = {
        let config = SeatbeltConfig(.v1, default: .deny) {
            SBStatement.allow(.fileReadAll)
            SBStatement.allow(.processExecAll)
            SBStatement.allow(.processFork)
            SBStatement.allow(.fileMapExecutable)
            SBStatement.allow(.sysctlRead)
        }
        return config.buildProfile().serialize(style: .compact)
    }()

    /// Asks `python` where it really is; nil when it does not answer as a Python does, or names a root that would let a script read
    /// the person's files: `/`, their home, or a folder above it.
    static func interpreter(_ python: String, home: String = NSHomeDirectory()) async -> Interpreter? {
        let question = ["-I", "-S", "-c", whereItIs]
        let asked =
            isSystemOwned(python)
            ? await CommandCheck.run(python, question, environment: [:], deadline: .seconds(10))
            : await CommandCheck.run(
                "/usr/bin/sandbox-exec",
                ["-p", questionProfile, python] + question,
                environment: [:],
                deadline: .seconds(10)
            )
        guard case .ran(let ran) = asked, ran.status == 0 else { return nil }
        let paths = ran.output.split(separator: "\n").map(String.init)
        guard paths.count == 3, paths.allSatisfy({ $0.hasPrefix("/") }) else { return nil }
        var roots: [String] = []
        for root in paths.dropFirst() where !roots.contains(root) { roots.append(root) }
        let realHome = URL(fileURLWithPath: home).resolvingSymlinksInPath().path
        guard roots.allSatisfy({ $0 != "/" && $0 != realHome && !realHome.hasPrefix($0 + "/") }) else { return nil }
        return Interpreter(executable: paths[0], roots: roots)
    }

    /// Whether `program`, links followed, and the folder it is in belong to root and nobody else may write them.
    static func isSystemOwned(_ program: String) -> Bool {
        let real = URL(fileURLWithPath: program).resolvingSymlinksInPath().path
        return [real, (real as NSString).deletingLastPathComponent]
            .allSatisfy { path in
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                    let owner = attributes[.ownerAccountID] as? NSNumber,
                    let mode = attributes[.posixPermissions] as? NSNumber
                else { return false }
                return owner.intValue == 0 && mode.intValue & 0o022 == 0
            }
    }

    /// Hermit compute Seatbelt profile compiled via `AemiSeatbelt` (`SeatbeltConfig` + `SeatbeltParameters`):
    /// - Zero raw string concatenation (every dynamic path is a `-D` parameter)
    /// - `(import "dyld-support.sb")` instead of `(allow file-read-data (literal "/"))`, so dyld's Cryptex graft points work
    ///   while `/Users`, `/private/etc`, `/tmp` writes, network, `subprocess` and `fork` fail (asserted in `CodemodePythonTests`).
    ///   Whether `os.listdir("/")` fails is not asserted: it is not part of this profile's guarantee.
    static func profile(for interpreter: Interpreter) -> (text: String, arguments: [String]) {
        var params = SeatbeltParameters()
        let exeParam = SBParam("EXECUTABLE")
        params.bind(exeParam, to: interpreter.executable)

        let rootFilters = interpreter.roots.enumerated()
            .map { index, root -> SBFilter in
                let p = SBParam("ROOT\(index)")
                params.bind(p, to: root)
                return .subpath(.param(p))
            }

        var above: [String] = []
        for path in interpreter.roots + [interpreter.executable] {
            var parent = (path as NSString).deletingLastPathComponent
            while parent != "/", !parent.isEmpty, !above.contains(parent) {
                above.append(parent)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        let aboveFilters = above.sorted().enumerated()
            .map { index, dir -> SBFilter in
                let p = SBParam("ABOVE\(index)")
                params.bind(p, to: dir)
                return .literal(.param(p))
            }

        let staticAncestors: [SBFilter] = [
            .literal("/private"), .literal("/private/var"), .literal("/private/etc")
        ]
        let systemFilters: [SBFilter] = [
            .subpath("/Library/Apple"), .subpath("/usr/lib"), .subpath("/System/Library")
        ]

        let config = SeatbeltConfig(.v1, default: .deny, parameters: params) {
            SBStatement.importProfile("dyld-support.sb")
            SBStatement.allow([.processExec], filters: [.literal(.param(exeParam))] + rootFilters)
            SBStatement.allow(
                [.fileReadAll],
                filters: rootFilters + systemFilters + [
                    .subpath("/private/var/db/dyld"),
                    .literal("/dev/null"),
                    .literal("/dev/urandom")
                ]
            )
            SBStatement.allow(.fileReadAll) {
                SBFilter.literal("/private/etc/localtime")
                SBFilter.subpath("/private/var/db/timezone")
                SBFilter.subpath("/usr/share/zoneinfo")
            }
            SBStatement.allow([.fileReadMetadata], filters: aboveFilters + staticAncestors)
            SBStatement.allow([.fileMapExecutable], filters: rootFilters + systemFilters)
        }
        let text =
            config.buildProfile().statements.map { LispFormatter.format($0.toLispValue(), style: .compact) }
            .joined(separator: "\n")
            + "\n"
        let args = params.bindings.flatMap { ["-D", "\($0.name)=\($0.value)"] }
        return (text, args)
    }

    /// Starts `python` under its `AemiSeatbelt`-compiled hermit profile, given the prelude and memory limit.
    static func child(_ python: String) -> CodemodeChild.Start {
        let known = Mutex<Interpreter?>(nil)
        return { memoryMiB in
            var interpreter = known.withLock { $0 }
            if interpreter == nil {
                interpreter = await Self.interpreter(python)
                known.withLock { $0 = interpreter }
            }
            guard let interpreter else { return nil }
            let profile = profile(for: interpreter)
            let run = [interpreter.executable, "-I", "-S", "-c", CodemodePythonPrelude.source, "\(memoryMiB)"]
            let launch = StdioLaunch(
                executable: "/usr/bin/sandbox-exec",
                arguments: profile.arguments + ["-p", profile.text] + run,
                inheriting: [:]
            )
            return await CodemodeChild.launched(launch, watched: true)
        }
    }
}
