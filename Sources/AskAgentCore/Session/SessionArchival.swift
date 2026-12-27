// @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import AemiIO
internal import Contracts
internal import Darwin
public import Foundation
internal import System

/// Automatically compresses old plain-JSONL sessions (`sessionCompressAfterDays`, default 14 days) at `ask` startup
/// into Ask's native compressed framed format while preserving each file's modification date, and transparently
/// decompresses an archived unencrypted session back to plain JSONL when the user resumes or follows up on it
/// (unless `sessionCompression` is explicitly enabled).
public enum SessionArchival {
    /// Default age threshold (in days) after which an untouched plain session is compressed at startup.
    public static let defaultAfterDays = 14

    /// Formally verified archival eligibility predicate:
    /// - Disabled when `thresholdDays == 0`.
    /// - Never re-compresses an already-framed (compressed or encrypted) session (`isAlreadyFramed == 1`).
    /// - Never disturbs a session locked by an active writer (`isLocked == 1`).
    /// - Compresses iff `thresholdDays >= 1`, plain (`isAlreadyFramed == 0`), unlocked (`isLocked == 0`),
    ///   and `ageDays >= thresholdDays`.
    @Proof(.realizes, .smt2("shouldArchiveSession"))
    @Spec(
        requires: [
            "ageDays >= 0",
            "thresholdDays >= 0",
            "isAlreadyFramed >= 0", "isAlreadyFramed <= 1",
            "isLocked >= 0", "isLocked <= 1"
        ],
        ensures: [
            "implies(thresholdDays == 0, !result)",
            "implies(isAlreadyFramed == 1, !result)",
            "implies(isLocked == 1, !result)",
            "implies(thresholdDays >= 1 && isAlreadyFramed == 0 && isLocked == 0 && ageDays >= thresholdDays, result)",
            "implies(thresholdDays >= 1 && ageDays < thresholdDays, !result)"
        ]
    )
    public static func shouldArchiveSession(
        ageDays: Int,
        thresholdDays: Int,
        isAlreadyFramed: Int,
        isLocked: Int
    ) -> Bool {
        guard thresholdDays >= 1, isAlreadyFramed == 0, isLocked == 0 else { return false }
        return ageDays >= thresholdDays
    }

    /// Compresses eligible plain-JSONL sessions older than `days` days under `<stateRoot>/sessions/*/` relative to `now`,
    /// preserving each file's original modification timestamp so listing order and retention age are unchanged.
    /// - Returns: the number of sessions compressed.
    @discardableResult
    public static func compressExpired(
        days: Int,
        stateRoot: String,
        now: Date = Date()
    ) -> Int {
        guard days >= 1 else { return 0 }
        var compressed = 0
        SessionRetention.forEachSessionFile(under: stateRoot) { sessionPath, modified in
            let elapsedSeconds = now.timeIntervalSince(modified)
            let ageDays = elapsedSeconds > 0 ? Int(elapsedSeconds / 86_400) : 0
            let alreadyFramed = isFramedFile(at: sessionPath) ? 1 : 0
            guard
                shouldArchiveSession(
                    ageDays: ageDays,
                    thresholdDays: days,
                    isAlreadyFramed: alreadyFramed,
                    isLocked: 0
                )
            else { return }
            if compressOne(at: sessionPath, preservingModified: modified) {
                compressed += 1
            }
        }
        return compressed
    }

    /// Compresses the single plain-JSONL session at `path` if unlocked and undamaged, restoring `modified` afterwards.
    @discardableResult
    public static func compressOne(at path: String, preservingModified modified: Date) -> Bool {
        guard !isFramedFile(at: path) else { return false }
        do {
            var file = try SessionFile.open(at: FilePath(path), durability: .none)
            guard !file.format.isFramed, file.issues.isEmpty else { return false }
            try file.change(to: SessionFormat(compressed: true, encrypted: false))
        } catch {
            return false
        }
        try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: path)
        return true
    }

    /// Transparently decompresses an archived (compressed, unencrypted) session back to plain JSONL when the user
    /// resumes or follows up on it while `preferCompressed` is false. Encrypted sessions and sessions when
    /// `preferCompressed` is true are left untouched.
    @discardableResult
    public static func decompressForFollowUpIfNeeded(
        _ recorder: SessionRecorder,
        preferCompressed: Bool
    ) -> Bool {
        let format = recorder.format
        guard !preferCompressed, format.compressed, !format.encrypted else { return false }
        do {
            try recorder.change(to: SessionFormat(compressed: false, encrypted: false), keyring: nil)
            return true
        } catch {
            return false
        }
    }

    /// O(1) magic-bytes probe to check whether `path` is already framed (compressed or encrypted).
    public static func isFramedFile(at path: String) -> Bool {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { _ = close(fd) }
        var head = [UInt8](repeating: 0, count: FrameFormat.magic.count)
        let n = head.withUnsafeMutableBytes { raw -> Int in
            guard let base = raw.baseAddress else { return -1 }
            return unsafe read(fd, base, raw.count)
        }
        return n == FrameFormat.magic.count && head.elementsEqual(FrameFormat.magic)
    }
}
