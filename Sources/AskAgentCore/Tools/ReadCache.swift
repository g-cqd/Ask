internal import Synchronization

/// Tracks recently read text file hashes per conversation/tool context so an unchanged re-read in the same window returns a compact
/// receipt instead of re-injecting thousands of duplicate lines into the context window.
public final class ReadCache: Sendable {
    struct Entry: Sendable, Equatable {
        let hash: UInt64
        let byteCount: Int
        let lineCount: Int
    }

    struct Key: Hashable, Sendable {
        let path: String
        let offset: Int?
        let limit: Int?
    }

    private let entries = Mutex<[Key: Entry]>([:])

    public init() {}

    /// FNV-1a 64-bit fingerprint over raw file bytes.
    public static func fingerprint(_ bytes: [UInt8]) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in bytes {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        return hash
    }

    /// Checks whether `(path, offset, limit)` was already read with identical bytes, recording the newest fingerprint.
    public func checkAndRecord(
        path: String,
        offset: Int?,
        limit: Int?,
        bytes: [UInt8],
        lineCount: Int
    ) -> Bool {
        let hash = Self.fingerprint(bytes)
        let key = Key(path: path, offset: offset, limit: limit)
        let next = Entry(hash: hash, byteCount: bytes.count, lineCount: lineCount)
        return entries.withLock { table in
            let matched = table[key] == next
            table[key] = next
            return matched
        }
    }

    /// Invalidates cached reads for `path` when `write` modifies it, or clears all entries on compaction/clearing.
    public func invalidate(path: String? = nil) {
        entries.withLock { table in
            if let path {
                table = table.filter { $0.key.path != path }
            } else {
                table.removeAll()
            }
        }
    }
}
