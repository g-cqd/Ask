internal import AemiKernel
internal import CryptoKit
public import System

/// The one owner of an open session file, shareable with the task that runs the loop.
///
/// A run is its own task so that abort can cancel it, and that task needs the session by reference: an `inout`
/// borrow cannot cross into it. Appends happen under the lock; readers get a copy of the tree.
public final class SessionRecorder: Sendable {
    private let file: Lock<SessionFile>
    private let openedFormatVersion: Int
    /// The repairs made when the session was opened. Empty for an undamaged file.
    public let issues: [SessionLogIssue]

    /// Takes ownership of `file`.
    public init(_ file: consuming sending SessionFile) {
        openedFormatVersion = file.formatVersion
        issues = file.issues
        self.file = Lock(file)
    }

    /// A sentence telling the user what was wrong with the session file and what was done, or nil when nothing was.
    /// The repair is in memory; the original is kept beside the file, as `.damaged`, when the first change is made.
    public var repairNotice: String? {
        let upgrade =
            openedFormatVersion < SessionLog.formatVersion
            ? "Session format \(openedFormatVersion) will be upgraded on its first change."
                + (issues.isEmpty ? " The original is kept as .version-\(openedFormatVersion)." : "")
            : nil
        guard !issues.isEmpty else { return upgrade }
        let shown = issues.prefix(3).map(\.explanation)
        let more = issues.count > shown.count ? ", and \(issues.count - shown.count) more" : ""
        let count = issues.count == 1 ? "a problem" : "\(issues.count) problems"
        return "The session file had \(count), repaired as it was opened: " + shown.joined(separator: "; ") + more
            + ". The original is kept as a .damaged copy once anything is added."
            + (upgrade.map { " " + $0 } ?? "")
    }

    /// Appends `payload` and persists it before returning.
    /// - Throws: whatever the file throws; nothing is recorded then.
    @discardableResult
    public func append(_ payload: SessionPayload) throws(SessionFileError) -> EntryID {
        try file.withLock { (file: inout SessionFile) throws(SessionFileError) -> EntryID in try file.append(payload) }
    }

    /// Forks the branch that ends at `leaf` into a new session at `destination`, and opens it. This session is not changed.
    /// - Parameters:
    ///   - leaf: the last entry to keep, or nil for a session that starts again from nothing.
    ///   - destination: the new file; nothing is overwritten.
    /// - Returns: the new session's recorder, which holds its own writer lock.
    /// - Throws: whatever the fork throws; nothing is created then.
    public func fork(upTo leaf: EntryID?, to destination: FilePath) throws(SessionFileError) -> SessionRecorder {
        // The new recorder is made inside the lock, so the new file is never handed across it on its own.
        try file.withLock { (file: inout SessionFile) throws(SessionFileError) -> SessionRecorder in
            SessionRecorder(try file.fork(upTo: leaf, to: destination))
        }
    }

    /// Selects an entry, or nil to start again from nothing, and persists the checkout. Nothing is removed: what follows stays in the
    /// session as another branch.
    /// - Throws: ``SessionFileError/tree(_:)`` for an unknown entry, or an I/O error; nothing changes then.
    public func moveLeaf(to id: EntryID?) throws(SessionFileError) {
        try file.withLock { (file: inout SessionFile) throws(SessionFileError) in try file.moveLeaf(to: id) }
    }

    /// Reads the session under the lock without copying it out: a copy alive at the next append would make
    /// that append copy the whole tree.
    /// - Parameter body: reads the tree.
    /// - Returns: what `body` returns.
    func reading<Result: Sendable>(_ body: (borrowing SessionTree) -> Result) -> Result {
        file.withLock { body($0.tree) }
    }

    /// The strict sandbox the session last recorded, read without copying the tree out.
    public var sandbox: SandboxSection? { file.withLock { $0.tree.sandbox } }

    /// Records the strict sandbox the session now runs under, unless it is already the one recorded.
    /// - Throws: whatever the file throws; nothing is recorded then.
    public func recordSandbox(_ section: SandboxSection) throws(SessionFileError) {
        let record = section.strict
        try file.withLock { (file: inout SessionFile) throws(SessionFileError) in
            guard file.tree.sandbox != record else { return }
            try file.recordSandbox(record)
        }
    }

    /// Records a fact about a thread (roadmap 0195).
    /// - Throws: whatever the file throws; nothing is recorded then.
    public func recordThread(_ record: ThreadRecord) throws(SessionFileError) {
        try file.withLock { (file: inout SessionFile) throws(SessionFileError) in try file.recordThread(record) }
    }

    /// The session as recorded so far.
    public var tree: SessionTree { file.withLock { $0.tree } }

    /// The last destination recorded on the active branch, without copying the session tree.
    public var destination: SessionDestination? { reading { $0.destination } }

    /// Records routing before any history is sent. An unapproved change refuses without appending anything.
    public func select(_ destination: SessionDestination, explicitlySelected: Bool) throws {
        try file.withLock { file in
            let previous = file.tree.destination
            try destination.check(
                replacing: previous,
                hasHistory: !file.tree.entries.isEmpty,
                explicitlySelected: explicitlySelected
            )
            if destination != previous { try file.append(.destination(destination)) }
        }
    }

    /// Where the session lives.
    public var path: String { file.withLock { $0.path.string } }

    /// Whether the session is kept encrypted, and the key its search index is sealed under (nil when none is open).
    var searchSealing: (encrypted: Bool, key: SymmetricKey?) { file.withLock { ($0.format.encrypted, $0.searchKey) } }

    /// How the file is kept (ADR-0138).
    public var format: SessionFormat { file.withLock { $0.format } }

    /// Rewrites the file in `format`, for `/encrypt`; see ``SessionFile/change(to:keyring:)``.
    public func change(to format: SessionFormat, keyring: SessionKeyring?) throws(SessionFileError) {
        try file.withLock { (file) throws(SessionFileError) in try file.change(to: format, keyring: keyring) }
    }
}
