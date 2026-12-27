// @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import AemiJSON
internal import Contracts
internal import Darwin
internal import Foundation

/// Persistent per-directory cache of plaintext ``SessionSummary`` metadata (`.summaries.json`, mode `0600`),
/// keyed by filename, byte size, and nanosecond modification time.
///
/// Encrypted sessions are never cached in plaintext so secret titles or prompts are never written unencrypted.
public struct SessionSummaryCache: Sendable {
    private struct Entry: Codable, Equatable {
        let size: Int64
        let mtimeSec: Int64
        let mtimeNsec: Int64
        let firstPrompt: String?
        let name: String?
        let prompts: Int
        let isThread: Bool
    }

    private struct Stored: Codable {
        let version: Int
        let entries: [String: Entry]
    }

    private static let cacheFileName = ".summaries.json"
    private let filePath: String
    private var entries: [String: Entry]
    private var dirty = false

    /// Formally verified cache validity predicate: encrypted sessions never hit the plaintext cache,
    /// and unencrypted sessions hit if and only if both file size and nanosecond mtime match.
    @Proof(.realizes, .smt2("summaryCacheHitMatches"))
    @Spec(
        requires: [
            "sizeMatches >= 0", "sizeMatches <= 1",
            "mtimeMatches >= 0", "mtimeMatches <= 1",
            "isEncrypted >= 0", "isEncrypted <= 1"
        ],
        ensures: [
            "implies(isEncrypted == 1, !result)",
            "implies(isEncrypted == 0 && sizeMatches == 1 && mtimeMatches == 1, result)",
            "implies(sizeMatches == 0 || mtimeMatches == 0, !result)"
        ]
    )
    static func summaryCacheHitMatches(sizeMatches: Int, mtimeMatches: Int, isEncrypted: Int) -> Bool {
        guard isEncrypted == 0 else { return false }
        return sizeMatches == 1 && mtimeMatches == 1
    }

    /// Loads the summary cache for `directoryPath`, or starts empty if absent or unreadable.
    public init(directoryPath: String) {
        self.filePath = directoryPath + "/" + Self.cacheFileName
        if let data = FileManager.default.contents(atPath: filePath),
            let decoded = try? AemiJSON.JSONDecoder().decode(Stored.self, from: data),
            decoded.version == 1
        {
            self.entries = decoded.entries
        } else {
            self.entries = [:]
        }
    }

    /// Resolves the summary for `path`, serving from cache when size and mtime match, otherwise scanning and caching.
    public mutating func summary(for path: String, keyring: SessionKeyring? = nil) -> SessionSummary? {
        let key = (path as NSString).lastPathComponent
        let stamp = Self.fileStamp(at: path)
        if let stamp, let cached = entries[key] {
            let sizeMatch = cached.size == stamp.size ? 1 : 0
            let mtimeMatch = (cached.mtimeSec == stamp.mtimeSec && cached.mtimeNsec == stamp.mtimeNsec) ? 1 : 0
            if Self.summaryCacheHitMatches(sizeMatches: sizeMatch, mtimeMatches: mtimeMatch, isEncrypted: 0) {
                return SessionSummary(
                    firstPrompt: cached.firstPrompt,
                    name: cached.name,
                    prompts: cached.prompts,
                    isLocked: false,
                    isThread: cached.isThread
                )
            }
        }
        guard let computed = SessionSummary(readingFrom: path, keyring: keyring) else {
            if entries.removeValue(forKey: key) != nil { dirty = true }
            return nil
        }
        // Never persist plaintext summaries for encrypted sessions.
        if let stamp, !computed.isLocked, !Self.isEncryptedFile(at: path) {
            entries[key] = Entry(
                size: stamp.size,
                mtimeSec: stamp.mtimeSec,
                mtimeNsec: stamp.mtimeNsec,
                firstPrompt: computed.firstPrompt,
                name: computed.name,
                prompts: computed.prompts,
                isThread: computed.isThread
            )
            dirty = true
        }
        return computed
    }

    /// Drops cache entries for filenames no longer present in `validNames` and writes atomically (`0600`) if modified.
    public mutating func save(retaining validNames: Set<String>? = nil) {
        if let validNames {
            let before = entries.count
            entries = entries.filter { validNames.contains($0.key) }
            if entries.count != before { dirty = true }
        }
        guard dirty else { return }
        guard let encoded = try? AemiJSON.JSONEncoder().encode(Stored(version: 1, entries: entries)) else { return }
        let tempPath = filePath + ".tmp.\(getpid()).\(UInt32.random(in: 0 ... UInt32.max))"
        let fd = open(tempPath, O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { return }
        let ok = encoded.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var written = 0
            while written < raw.count {
                let n = unsafe write(fd, base.advanced(by: written), raw.count - written)
                if n <= 0 { return false }
                written += n
            }
            return true
        }
        _ = close(fd)
        if ok && rename(tempPath, filePath) == 0 {
            dirty = false
        } else {
            _ = unlink(tempPath)
        }
    }

    private struct FileStamp {
        let size: Int64
        let mtimeSec: Int64
        let mtimeNsec: Int64
    }

    private static func fileStamp(at path: String) -> FileStamp? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return FileStamp(
            size: Int64(info.st_size),
            mtimeSec: Int64(info.st_mtimespec.tv_sec),
            mtimeNsec: Int64(info.st_mtimespec.tv_nsec)
        )
    }

    static func isEncryptedFile(at path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { _ = close(fd) }
        var head = [UInt8](repeating: 0, count: 64)
        let n = head.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return unsafe read(fd, base, raw.count)
        }
        guard n >= FrameFormat.magic.count else { return false }
        let slice = Array(head[..<n])
        guard slice.starts(with: FrameFormat.magic) else { return false }
        return (try? FramedHeader.parse(slice))?.encrypted ?? true
    }
}
