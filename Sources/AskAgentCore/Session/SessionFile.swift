public import AemiIO
internal import CryptoKit
internal import Darwin
public import System

/// A session backed by an append-only file.
///
/// - Every change appends one complete record and is flushed per ``Durability`` before it is committed in
///   memory. A change that fails to persist is not applied.
/// - Opening never writes, even to a damaged file (ADR-0013). The repairs listed in ``issues`` exist in
///   memory until the first change.
/// - The first change after a damaged open writes a fresh, complete file and keeps the original under
///   `<name>.damaged` (then `-2`, `-3`, …), by hard link and atomic rename. At every instant a complete
///   session file exists, and damaged bytes are never discarded. Appending instead would glue the new record
///   onto a torn fragment and corrupt it.
/// - A failed append marks the file for the same rewrite, so a half-written record is never appended to. What the failed append wrote
///   may be on disk; it is not discarded, and the rewrite keeps that file as the damaged copy.
/// - It is the session's only writer: creating and opening take an exclusive lock that is held until the file
///   closes, and carried over to the replacement file across a rewrite (``SessionLock``, ADR-0024).
///
/// `~Copyable`, so the descriptor has exactly one owner and closes when it does.
public struct SessionFile: ~Copyable {
    /// How far a record must travel before a change counts as committed: AemiIO's profile (ADR-0017).
    ///
    /// `.barrier`, the default, is what recovery needs. A crash leaves a prefix of the log and at most a torn
    /// tail, which ``SessionLog/recover(_:limits:)`` repairs losslessly. Plain `fsync` lets the drive reorder
    /// writes, which can leave a hole mid-log or a renamed repair whose bytes never landed. `.full` adds
    /// "on disk when the call returns", at about 2.6 ms per change, more than the action budget. `.none`
    /// survives a crash of `ask` only.
    public typealias Durability = DurabilityProfile

    /// Where the session lives.
    public let path: FilePath
    /// The session: always what replaying the file yields, after any pending repair.
    public private(set) var tree: SessionTree
    /// Repairs made when the file was opened. Empty for an undamaged file.
    public let issues: [SessionLogIssue]
    /// The flush applied to every change.
    public let durability: Durability
    /// The session format currently on disk, before any pending upgrade.
    public private(set) var formatVersion: Int
    /// How the file is kept: JSONL, or framed, compressed or encrypted (ADR-0138).
    public internal(set) var format: SessionFormat
    /// The keys an encrypted file's data key is sealed under; nil when the person has none open.
    var keyring: SessionKeyring?
    /// An encrypted file's data key, and the envelope its header carries.
    var fileKey: FileKey?
    /// Appends frames to a framed file; nil for JSONL, and until a framed file read with issues is rewritten.
    var framer: FramedWriter?
    private var appender: FileDescriptor?
    private var lock: SessionLock
    /// A repair or upgrade is pending: the next change rewrites the file, keeping the original.
    private(set) var needsRewrite: Bool
    /// Internal for the opening extension, which passes it on to a fork.
    let calls: SessionFileCalls
    /// The key the session's search index is sealed under: the user key's, for an encrypted session; nil in the clear (t209).
    var searchKey: SymmetricKey? { format.encrypted ? keyring?.searchKey : nil }
    /// Where the pictures of tool results are kept, beside the session file.
    private var images: SessionImageStore {
        SessionImageStore(besideSessionAt: path.string, key: format.encrypted ? keyring?.imageKey : nil)
    }

    /// Writes one record to the append descriptor. Only tests replace it (through ``SessionFileCalls``), to make that write fail.
    typealias RecordWriter = ([UInt8], FileDescriptor) throws(SessionFileError) -> Void

    /// Internal for the opening extension only; sessions are made by ``create(at:durability:)`` and ``open(at:durability:limits:)``.
    init(
        path: FilePath,
        tree: SessionTree,
        issues: [SessionLogIssue],
        durability: Durability,
        appender: FileDescriptor?,
        lock: consuming SessionLock,
        calls: SessionFileCalls = .system,
        formatVersion: Int = SessionLog.formatVersion,
        storage: consuming SessionStorage = SessionStorage()
    ) {
        self.lock = lock
        self.calls = calls
        self.path = path
        self.tree = tree
        self.issues = issues
        self.durability = durability
        self.appender = appender
        self.formatVersion = formatVersion
        format = storage.format
        keyring = storage.keyring
        fileKey = storage.fileKey
        framer = storage.framer.take()
        self.needsRewrite = !issues.isEmpty || formatVersion < SessionLog.formatVersion
    }

    deinit {
        if let appender { _ = try? appender.close() }
    }

    // MARK: - Changes

    /// Appends under the leaf and persists it. A change that cannot be persisted is undone.
    /// - Returns: the new entry's identifier.
    /// - Throws: ``SessionFileError/tree(_:)`` for an invalid change, with nothing written, or an I/O error.
    /// - Complexity: O(1) amortized, plus the flush. Holding a copy of ``tree`` across a change makes that
    ///   change copy the whole tree, so read it when needed rather than keeping it.
    @discardableResult
    public mutating func append(_ payload: SessionPayload) throws(SessionFileError) -> EntryID {
        let checkpoint = tree.checkpoint
        let id: EntryID
        do { id = try tree.append(payload, recordedAt: SessionEntry.now()) } catch { throw .tree(error) }
        try persistEntry(id, undoingTo: checkpoint)
        return id
    }

    /// Appends under an earlier entry and persists it. A change that cannot be persisted is undone.
    /// - Returns: the new entry's identifier.
    /// - Throws: ``SessionFileError/tree(_:)`` for an invalid change, with nothing written, or an I/O error.
    @discardableResult
    public mutating func continuing(
        from parent: EntryID,
        with payload: SessionPayload
    ) throws(SessionFileError) -> EntryID {
        let checkpoint = tree.checkpoint
        let id: EntryID
        do { id = try tree.continuing(from: parent, with: payload, recordedAt: SessionEntry.now()) } catch {
            throw .tree(error)
        }
        try persistEntry(id, undoingTo: checkpoint)
        return id
    }

    /// Selects an entry, or nil for a new root, and persists the checkout. Undone if it cannot be persisted.
    /// - Throws: ``SessionFileError/tree(_:)`` for an unknown entry, with nothing written, or an I/O error.
    public mutating func moveLeaf(to id: EntryID?) throws(SessionFileError) {
        let checkpoint = tree.checkpoint
        let line = try SessionFileIO.encoded { () throws(SessionLogError) in try SessionLog.line(forLeaf: id) }
        do { try tree.moveLeaf(to: id) } catch { throw .tree(error) }
        try persist(line) { $0.rewind(to: checkpoint) }
    }

    /// Records a fact about a thread, and persists it. Undone, and thrown (an I/O error), if it cannot be persisted.
    public mutating func recordThread(_ record: ThreadRecord) throws(SessionFileError) {
        let line = try SessionFileIO.encoded { () throws(SessionLogError) in try SessionLog.line(forThread: record) }
        tree.recordThread(record)
        try persist(line) { $0.forgetLastThread() }
    }

    /// Records the strict sandbox the session now runs under, and persists it. Undone if it cannot be persisted.
    /// - Throws: an I/O error; the session keeps the sandbox it had.
    public mutating func recordSandbox(_ section: SandboxSection) throws(SessionFileError) {
        let checkpoint = tree.checkpoint
        let record = section.strict
        let line = try SessionFileIO.encoded { () throws(SessionLogError) in try SessionLog.line(forSandbox: record) }
        tree.recordSandbox(record)
        try persist(line) { $0.rewind(to: checkpoint) }
    }

    /// Persists `line`, or undoes what it recorded in the tree with `undo` and throws: a record is in the tree only once it is on disk.
    private mutating func persist(_ line: [UInt8], undoing undo: (inout SessionTree) -> Void) throws(SessionFileError) {
        do throws(SessionFileError) { try persist(line) } catch {
            undo(&tree)
            throw error
        }
    }

    // MARK: - Persistence

    private mutating func persistEntry(_ id: EntryID, undoingTo checkpoint: SessionTree.Checkpoint)
        throws(SessionFileError)
    {
        do throws(SessionFileError) {
            guard let entry = tree.entry(id) else { throw .tree(.unknownEntry(id)) }
            try persist(
                try SessionFileIO.encoded { () throws(SessionLogError) in
                    try SessionLog.line(for: entry, images: images)
                }
            )
        } catch {
            tree.rewind(to: checkpoint)
            throw error
        }
    }

    /// Persists the change already applied to ``tree``: `record` is appended, or, when a rewrite is
    /// pending, the whole tree is written beside the file and swapped in.
    private mutating func persist(_ record: [UInt8]) throws(SessionFileError) {
        if needsRewrite {
            try rewrite()
            return
        }
        let descriptor = try openAppender()
        do {
            try calls.writeRecord(try framed(record), descriptor)
            try calls.flush(descriptor, durability)
        } catch {
            // Part of the record may be on disk. Never append after it; rewrite from memory next time.
            needsRewrite = true
            throw error
        }
    }

    private mutating func openAppender() throws(SessionFileError) -> FileDescriptor {
        if let appender { return appender }
        let descriptor = try SessionFileIO.io(.open) {
            try FileDescriptor.open(path, .writeOnly, options: [.append, .closeOnExec])
        }
        appender = descriptor
        return descriptor
    }

    /// Writes ``tree`` beside the file, preserving a damaged original or an upgrade's versioned original, then swaps atomically. A change of
    /// ``format`` keeps no original: it would be the session as it was, unencrypted when encryption is being turned on.
    mutating func rewrite(keepingOriginal: Bool = true) throws(SessionFileError) {
        let temporary = FilePath(path.string + ".tmp")
        // What was left in the file is read now: the file is about to be replaced, and a payload it no longer has is no session to write.
        guard tree.holdAll().isEmpty else { throw .log(.encodingFailed) }
        var encoded = try Self.encode(
            try SessionFileIO.encoded { () throws(SessionLogError) in try SessionLog.snapshot(tree, images: images) },
            format: format,
            fileKey: fileKey
        )
        let snapshot = encoded.bytes
        let descriptor = try SessionFileIO.io(.open) {
            try FileDescriptor.open(
                temporary,
                .writeOnly,
                options: [.create, .truncate, .closeOnExec],
                permissions: [.ownerReadWrite]
            )
        }
        do {
            try SessionFileIO.writeAll(snapshot, to: descriptor)
            try calls.flush(descriptor, durability)
        } catch {
            _ = try? descriptor.close()
            throw error
        }
        // The replacement is locked before it takes the session's name, so the name is never unlocked.
        let replacementLock = try calls.adopt(descriptor)
        let suffix =
            issues.isEmpty && formatVersion < SessionLog.formatVersion ? ".version-\(formatVersion)" : ".damaged"
        if keepingOriginal { try preserveOriginal(suffix: suffix) }
        guard calls.rename(temporary.string, path.string) == 0 else { throw .io(.rename, errno: errno) }
        framer = encoded.framer.take()
        lock = replacementLock
        formatVersion = SessionLog.formatVersion
        try SessionFileIO.flushDirectory(of: path, durability)
        if let appender { _ = try? appender.close() }
        appender = nil
        needsRewrite = false
    }
}
