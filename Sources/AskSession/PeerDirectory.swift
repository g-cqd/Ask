internal import AemiJSON
internal import AskAgentCore
internal import Darwin
internal import Foundation
internal import Synchronization

/// Brokerless peer discovery & kernel `O_EXLOCK` lease table under `<stateRoot>/peers` (0700).
///
/// - **Zero daemons / zero stale files:** each live `ask` holds `<id>.lease` open with `O_EXLOCK`; if it crashes or is `SIGKILL`ed,
///   XNU releases the lock immediately and the next scanner unlinks `.lease`, `.meta`, and `.s` atomically while holding `LOCK_EX`.
/// - **`stat()` `mtime` memoization (~0.7 us):** skips `readdir` and file reads whenever `peers/` has not changed since the last turn.
final class PeerDirectory: Sendable {
    struct ThreadSummary: Codable, Sendable, Equatable {
        let id: String
        let title: String?
        let state: String
    }

    struct Metadata: Codable, Sendable, Equatable {
        let peerID: String
        let pid: Int32
        let workspace: String
        let gitCommonDir: String?
        let title: String?
        let model: String
        let state: String
        let encrypted: Bool
        let socketPath: String
        let threads: [ThreadSummary]
    }

    private struct CacheState: Sendable {
        var seconds: Int = -1
        var nanoseconds: Int = -1
        var peers: [Metadata] = []
    }

    let folder: String
    let socketFolder: String
    private let symlinkToRemove: String?
    private let cache = Mutex(CacheState())

    init(stateRoot: String) {
        let canonicalRoot = CanonicalPath.of(stateRoot, relativeTo: "/") ?? stateRoot
        let primary = canonicalRoot + "/peers"
        try? FileManager.default.createDirectory(
            atPath: primary,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        _ = chmod(primary, 0o700)
        folder = primary
        // Darwin's sockaddr_un.sun_path limit is 104 bytes: if <stateRoot>/peers/<8hex>.s exceeds 96 UTF-8 bytes
        // (common in deep test temp paths), route the socket path through an owner-only /tmp/ask-p-<uid>-<hash> symlink.
        if primary.utf8.count + 14 < 100 {
            socketFolder = primary
            symlinkToRemove = nil
        } else {
            let short = "/tmp/ask-p-\(getuid())-\(Self.shortHash(primary))"
            _ = unlink(short)
            if symlink(primary, short) == 0 {
                socketFolder = short
                symlinkToRemove = short
            } else {
                socketFolder = primary
                symlinkToRemove = nil
            }
        }
    }

    deinit {
        if let symlinkToRemove { _ = unlink(symlinkToRemove) }
    }

    /// Acquires an exclusive kernel lease file `<peerID>.lease` held open for this session's lifetime; nil if unavailable.
    func acquireLease(peerID: String) -> Int32? {
        guard isOwnerOnlyDirectory(folder) else { return nil }
        let path = leasePath(for: peerID)
        let fd = open(path, O_CREAT | O_RDWR | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC, 0o600)
        return fd >= 0 ? fd : nil
    }

    func socketPath(for peerID: String) -> String { socketFolder + "/\(peerID).s" }
    func metadataPath(for peerID: String) -> String { folder + "/\(peerID).meta" }
    func leasePath(for peerID: String) -> String { folder + "/\(peerID).lease" }

    /// Atomically publishes `metadata` via `<id>.meta.tmp` -> `rename` (no `fsync` SSD stall for transient runtime state).
    /// Redacts `title` automatically when `metadata.encrypted == true` (ADR-0138).
    func publish(_ raw: Metadata) {
        guard isOwnerOnlyDirectory(folder) else { return }
        let sanitized =
            raw.encrypted
            ? Metadata(
                peerID: raw.peerID,
                pid: raw.pid,
                workspace: raw.workspace,
                gitCommonDir: raw.gitCommonDir,
                title: nil,
                model: raw.model,
                state: raw.state,
                encrypted: true,
                socketPath: raw.socketPath,
                threads: raw.threads.map { ThreadSummary(id: $0.id, title: nil, state: $0.state) }
            )
            : raw
        guard let bytes = try? AemiJSON.JSONEncoder().encodeToBytes(sanitized) else { return }
        let tmp = folder + "/.\(sanitized.peerID).meta.tmp"
        let dst = metadataPath(for: sanitized.peerID)
        let fd = open(tmp, O_CREAT | O_WRONLY | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return }
        _ = bytes.withUnsafeBytes { buf in unsafe write(fd, buf.baseAddress, buf.count) }
        close(fd)
        _ = rename(tmp, dst)
    }

    func remove(peerID: String, leaseFD: Int32) {
        _ = unlink(socketFolder + "/\(peerID).s")
        _ = unlink(folder + "/\(peerID).s")
        _ = unlink(metadataPath(for: peerID))
        _ = unlink(leasePath(for: peerID))
        if leaseFD >= 0 { close(leaseFD) }
        if let symlinkToRemove,
            (try? FileManager.default.contentsOfDirectory(atPath: folder))?.isEmpty == true
        {
            _ = unlink(symlinkToRemove)
        }
    }

    /// Lists all live peer sessions except `excludingPeerID`, reaping any crashed sessions whose `O_EXLOCK` lease was released by XNU.
    func livePeers(excluding excludingPeerID: String?) -> [Metadata] {
        var st = stat()
        guard lstat(folder, &st) == 0,
            (st.st_mode & S_IFMT) == S_IFDIR,
            st.st_uid == getuid(),
            (st.st_mode & 0o077) == 0
        else { return [] }

        let sec = st.st_mtimespec.tv_sec
        let nsec = st.st_mtimespec.tv_nsec
        let scanned = scanLivePeers()
        cache.withLock { state in
            state.seconds = sec
            state.nanoseconds = nsec
            state.peers = scanned
        }
        return scanned.filter { $0.peerID != excludingPeerID }
    }

    /// Fast ~0.7 us `stat()` check used before each model turn to decide whether `MessageTool` should be offered at all.
    func hasOtherLivePeers(excluding excludingPeerID: String?) -> Bool {
        var st = stat()
        guard lstat(folder, &st) == 0,
            (st.st_mode & S_IFMT) == S_IFDIR,
            st.st_uid == getuid(),
            (st.st_mode & 0o077) == 0
        else { return false }
        let sec = st.st_mtimespec.tv_sec
        let nsec = st.st_mtimespec.tv_nsec
        if let cached = cache.withLock({ state -> [Metadata]? in
            guard state.seconds == sec, state.nanoseconds == nsec else { return nil }
            return state.peers
        }) {
            return cached.contains { $0.peerID != excludingPeerID }
        }
        return !livePeers(excluding: excludingPeerID).isEmpty
    }

    private func scanLivePeers() -> [Metadata] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return [] }
        var out: [Metadata] = []
        for name in names where name.hasSuffix(".lease") {
            let id = String(name.dropLast(".lease".count))
            let lPath = leasePath(for: id)
            let probe = open(lPath, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            if probe >= 0 {
                _ = unlink(socketFolder + "/\(id).s")
                _ = unlink(folder + "/\(id).s")
                _ = unlink(metadataPath(for: id))
                _ = unlink(lPath)
                close(probe)
                continue
            }
            guard errno == EWOULDBLOCK || errno == EAGAIN else { continue }
            guard let data = readBoundedFile(metadataPath(for: id), maxBytes: 8_192),
                let meta = try? AemiJSON.JSONDecoder().decode(Metadata.self, from: data)
            else { continue }
            out.append(meta)
        }
        return out.sorted { $0.peerID < $1.peerID }
    }

    private func isOwnerOnlyDirectory(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
            && (st.st_mode & S_IFMT) == S_IFDIR
            && st.st_uid == getuid()
            && (st.st_mode & 0o077) == 0
    }

    private func readBoundedFile(_ path: String, maxBytes: Int) -> Data? {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_size > 0, st.st_size <= maxBytes else { return nil }
        var buf = [UInt8](repeating: 0, count: Int(st.st_size))
        let n = buf.withUnsafeMutableBytes { raw in unsafe read(fd, raw.baseAddress, raw.count) }
        guard n == Int(st.st_size) else { return nil }
        return Data(buf)
    }

    private static func shortHash(_ text: String) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in text.utf8 {
            h ^= UInt64(b)
            h &*= 0x0000_0100_0000_01b3
        }
        return String(format: "%08llx", h & 0xffff_ffff)
    }
}
