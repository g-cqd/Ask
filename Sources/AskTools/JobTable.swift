internal import AskAgentCore
internal import Foundation
internal import Synchronization

/// The jobs of one ask process, shared by `bash` and `job` (ADR-0027).
///
/// Jobs belong to the process, not to a turn: a server started in one turn is waited on in the next. ask
/// stops them all when it exits by any path it can see; a SIGKILL of ask is the one it cannot, and the ``JobWatchdog`` covers it
/// (ADR-0079).
public final class JobTable: Sendable {
    /// The commands the model is waiting on, which the person may send to the background (roadmap 0173).
    let foreground = ForegroundCommands()

    private let jobs = Mutex<[String: Job]>([:])
    /// The thread each job was started for, when one was (``JobOwner``).
    private let owners = Mutex<[String: String]>([:])
    /// Consecutive `job(action: "status")` polls per job ID while nothing new was printed, to coalesce tight polling loops.
    private let statusPollStreaks = Mutex<[String: Int]>([:])
    /// When `swift build` last succeeded in each working directory, so a bare `swift test` right after is reminded of `--skip-build`.
    private let recentSwiftBuilds = Mutex<[String: ContinuousClock.Instant]>([:])
    private let counter = Atomic<Int>(0)
    private let displayIDs = Mutex(JobDisplayIDs())
    private let observers = Listeners<[JobSummary]>()
    /// Who hears of the jobs whose end the model is to be told of (owner, 2026-11-27).
    let endListeners = Listeners<JobEnding>()
    /// How many finished jobs are kept, and which were let go (`jobs.keepFinished`).
    let retention = Mutex(JobRetention())
    /// Stops the jobs' groups if ask is killed, which nothing in ask can observe (ADR-0079).
    let watchdog = JobWatchdog()
    /// Distinguishes this process's output files from another ask's in the same directory.
    private let filePrefix: String

    /// The environment commands inherit, before a run's policy takes from it what it withholds (ADR-0106).
    let environment: [String: String]

    /// Private `0700` per-table scratch directory handed to sandboxed commands via `TMPDIR` (MED-07).
    let privateTempDirectory: String?

    /// An empty table whose commands inherit ask's own environment, less what a run's policy withholds.
    public convenience init() { self.init(environment: ProcessInfo.processInfo.environment) }

    /// An empty table whose commands inherit `environment`: ask passes the one it was launched with, a test chooses its own.
    public init(environment: [String: String]) {
        self.environment = environment
        filePrefix = "\(Int(Date().timeIntervalSince1970))-\(getpid())"
        privateTempDirectory = Self.makePrivateTempDirectory()
    }

    deinit {
        if let dir = privateTempDirectory { try? FileManager.default.removeItem(atPath: dir) }
    }

    /// Shell selection belongs to the shell tool; internal POSIX job scripts keep their bash default.
    func commandShell(_ requested: String?, in context: ToolContext) -> String {
        commandShell(requested, policy: context.commandEnvironment)
    }

    /// The shell for a command: the model's listed choice, the configured one, else ``defaultShell(path:login:isShell:)`` (roadmaps 0091
    /// and 0188).
    func commandShell(_ requested: String?, policy: CommandEnvironment) -> String {
        let visible = policy.filtered(environment)
        let login = visible["SHELL"]
        // A shell the model names must be a login shell of the system or the user's own, not any executable.
        if let requested, Self.isListedShell(requested, configured: login), Self.isShell(requested) { return requested }
        if let chosen = policy.shell.flatMap({ Self.chosenShell($0, path: visible["PATH"]) }) { return chosen }
        return Self.defaultShell(path: visible["PATH"], login: login)
    }

    /// The POSIX shells after bash, the closest to bash first (the owner's order, 2026-11-02).
    static let posixShells = ["ksh", "sh", "dash"]
    /// Where a POSIX shell is looked for after the PATH.
    static let systemFolders = ["/bin", "/usr/bin"]

    /// The shell when nothing is chosen (the owner's order, 2026-11-02): bash, as models write it, on the PATH, then `/bin/bash`; then a
    /// POSIX shell, ksh, sh then dash, on the PATH, then in the system's folders; then the login shell; `/bin/sh` when nothing is found.
    static func defaultShell(path: String?, login: String?, isShell: (String) -> Bool = isShell) -> String {
        if let bash = onPath("bash", path: path, isShell: isShell) { return bash }
        if isShell("/bin/bash") { return "/bin/bash" }
        for name in posixShells { if let found = onPath(name, path: path, isShell: isShell) { return found } }
        for name in posixShells {
            if let found = systemFolders.map({ "\($0)/\(name)" }).first(where: isShell) { return found }
        }
        return login.flatMap { isShell($0) ? $0 : nil } ?? "/bin/sh"
    }

    /// The PATH commands see, after the configured environment's filtering.
    func visiblePath(in context: ToolContext) -> String? {
        context.commandEnvironment.filtered(environment)["PATH"]
    }

    /// The directories of a PATH value; when there is none, the system's own.
    private static func directories(_ path: String?) -> [String] {
        let listed = (path ?? "").split(separator: ":").map(String.init).filter { $0.hasPrefix("/") }
        return listed.isEmpty ? ["/bin", "/usr/bin"] : listed
    }

    /// The first executable called `name` in `path`'s directories, as the shell would find it.
    static func onPath(_ name: String, path: String?, isShell: (String) -> Bool = isShell) -> String? {
        directories(path).map { "\($0)/\(name)" }.first(where: isShell)
    }

    /// The shell a configuration names: a bare name is looked for on the PATH, then in the system's usual places; a path must be a shell
    /// the system lists.
    static func chosenShell(_ name: String, path: String?) -> String? {
        if name.hasPrefix("/") { return isListedShell(name, configured: nil) && isShell(name) ? name : nil }
        return onPath(name, path: path)
            ?? ["/bin", "/usr/bin", "/opt/homebrew/bin", "/usr/local/bin"].map { "\($0)/\(name)" }.first(where: isShell)
    }

    static func isListedShell(_ path: String, configured: String?) -> Bool {
        if path == configured { return true }
        let listed = (try? String(contentsOfFile: "/etc/shells", encoding: .utf8)) ?? ""
        return listed.split(separator: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == path }
    }

    static func isShell(_ path: String) -> Bool {
        var directory = ObjCBool(false)
        return path.hasPrefix("/") && FileManager.default.fileExists(atPath: path, isDirectory: &directory)
            && !directory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }

    /// Starts `command` as a new job.
    /// - Parameters:
    ///   - command: the bash command.
    ///   - context: where it runs, and where its output file goes.
    ///   - keepsInputOpen: whether standard input stays open.
    ///   - keeping: how many bytes of unseen output to keep at each end.
    ///   - shell: the shell binary to use, or nil for default.
    ///   - observe: sees every chunk of output, for tests.
    /// - Returns: the running job.
    func start(
        _ command: String,
        in context: ToolContext,
        keepsInputOpen: Bool,
        keeping: Int,
        shell: String? = nil,
        observe: @escaping @Sendable ([UInt8]) -> Void
    ) -> Job {
        let number = counter.wrappingAdd(1, ordering: .relaxed).newValue
        let id = "job-\(number)"
        let path = context.outputDirectory.map { $0 + "/\(filePrefix)-\(number).log" }
        let job = Job.start(
            Job.Launch(
                id: id,
                displayID: displayIDs.withLock { $0.next() },
                command: command,
                workingDirectory: context.workingDirectory,
                outputPath: path,
                keepsInputOpen: keepsInputOpen,
                keeping: keeping,
                sandbox: context.sandbox,
                watchdog: watchdog,
                environment: commandEnvironment(for: context),
                shell: shell
            ),
            observe: observe
        )
        jobs.withLock { $0[id] = job }
        if let owner = JobOwner.current { owners.withLock { $0[id] = owner } }
        letGoFinished()
        notifyObservers()
        // The table learns of an ending the way a stop does, by waiting for it, so nothing polls.
        Task { [weak self] in
            await job.ended()
            self?.announceEnd(of: job)
            self?.letGoFinished()
            self?.notifyObservers()
        }
        return job
    }

    /// The job named `id`.
    func job(_ id: String) -> Job? {
        jobs.withLock { jobs in
            jobs[id] ?? jobs.values.first { $0.displayID == (id.hasPrefix("#") ? String(id.dropFirst()) : id) }
        }
    }

    /// The thread job `id` was started for; nil for main's, or the person's.
    func owner(of id: String) -> String? { owners.withLock { $0[id] } }

    /// Records a `job(status)` poll on `id` (`printed == true` resets the idle streak) and returns the idle streak count.
    func recordStatusPoll(for id: String, printed: Bool) -> Int {
        statusPollStreaks.withLock { streaks in
            if printed {
                streaks[id] = 0
                return 0
            }
            let next = (streaks[id] ?? 0) + 1
            streaks[id] = next
            return next
        }
    }

    func resetStatusPolls(for id: String) {
        statusPollStreaks.withLock { $0[id] = nil }
    }

    func noteSwiftBuild(in directory: String, at instant: ContinuousClock.Instant) {
        recentSwiftBuilds.withLock { $0[directory] = instant }
    }

    func hadRecentSwiftBuild(in directory: String, now: ContinuousClock.Instant, within window: Duration = .seconds(90))
        -> Bool
    {
        recentSwiftBuilds.withLock { builds in
            guard let last = builds[directory] else { return false }
            return now - last <= window
        }
    }

    /// The jobs still running, by name.
    public var running: [String] {
        jobs.withLock { $0.values.filter { $0.status == .running }.map(\.id).sorted() }
    }

    /// When each running job last wrote output, by id; a job that has written nothing is not listed (note n15).
    public var activity: [String: ContinuousClock.Instant] {
        jobs.withLock { jobs in
            jobs.values.filter { $0.status == .running }
                .reduce(into: [:]) { seen, job in seen[job.id] = job.lastOutputAt }
        }
    }

    /// The jobs still running, in the order they started.
    public var summaries: [JobSummary] {
        jobs.withLock {
            $0.values.filter { $0.status == .running }
                .sorted { Self.number($0.id) < Self.number($1.id) }
                .map { job in
                    JobSummary(
                        id: job.id,
                        command: job.command,
                        startedAt: job.startedAt,
                        displayID: job.displayID,
                        owner: owners.withLock { $0[job.id] }
                    )
                }
        }
    }

    /// The running jobs now, then again each time one starts or ends. A slow reader sees the newest list, not every list.
    public func changes() -> AsyncStream<[JobSummary]> {
        observers.stream(buffering: .bufferingNewest(1), first: summaries)
    }

    private func notifyObservers() { observers.send(summaries) }

    private static func number(_ id: String) -> Int { order(id) }

    /// Removes the jobs `choose` picks, and who they were started for, under the table's lock; returns them.
    func removeJobs(_ choose: ([String: Job]) -> [Job]) -> [Job] {
        let gone = jobs.withLock { jobs in
            let chosen = choose(jobs)
            for job in chosen { jobs[job.id] = nil }
            return chosen
        }
        owners.withLock { owners in for job in gone { owners[job.id] = nil } }
        return gone
    }

    /// Stops every running job and waits for each to end: SIGTERM to its group, then SIGKILL after two
    /// seconds.
    public func stopAll() async {
        let all = jobs.withLock { Array($0.values) }
        for job in all { job.stop() }
        for job in all { await job.ended() }
    }

    /// Signals every running job's group at once, for an exit that cannot wait: SIGTERM, then SIGKILL.
    public func terminateAllNow() {
        let all = jobs.withLock { Array($0.values) }
        for job in all { job.signalGroup(SIGTERM) }
        for job in all { job.signalGroup(SIGKILL) }
    }
}
