import AemiIO
import AskAI
import Foundation
import System
import Testing

@testable import AskAgentCore

/// Direct mutant-killing tests for ``SessionSummary/fastScan(path:keyring:)``,
/// ``SessionSummary/fastScanAppended(path:fromOffset:resuming:)``, and ``SessionSummaryCache`` hit/eviction invariants.
@Suite("Direct fast-scan and summary-cache invariants")
struct SessionSummaryFastScanTests {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func `fastScan and fastScanAppended resolve directly across multi-chunk, framed, invalid, and appended logs`()
        throws
    {
        let dir = try makeTempDir("ask-fast-direct")
        defer { try? FileManager.default.removeItem(at: dir) }

        // Multi-chunk (> 262 KiB) plain session forces cross-buffer carry lines and response skipping.
        let bigPath = dir.appending(path: "big.jsonl").path
        do {
            var file = try SessionFile.create(at: FilePath(bigPath), durability: .none)
            try file.append(.user("First big prompt"))
            try file.append(.assistant(String(repeating: "a", count: 300_000)))
            try file.append(.user("Second big prompt"))
            try file.recordThread(.renamed(ThreadRecord.conversation, to: "Big Title"))
        }
        guard case .resolved(let bigSummary?, let bigState?) = SessionSummary.fastScan(path: bigPath, keyring: nil)
        else {
            Issue.record("expected fastScan .resolved for linear multi-chunk session")
            return
        }
        #expect(bigSummary.firstPrompt == "First big prompt")
        #expect(bigSummary.name == "Big Title")
        #expect(bigSummary.prompts == 2)
        #expect(!bigSummary.isThread)

        // Incremental lseek continuation reads only newly appended prompt without full re-scan.
        let sizeBefore = try #require(
            (try FileManager.default.attributesOfItem(atPath: bigPath)[.size] as? NSNumber)?.int64Value
        )
        do {
            var file = try SessionFile.open(at: FilePath(bigPath), durability: .none)
            try file.append(.user("Third appended prompt"))
        }
        guard
            case .resolved(let nextSummary?, _) = SessionSummary.fastScanAppended(
                path: bigPath,
                fromOffset: sizeBefore,
                resuming: bigState
            )
        else {
            Issue.record("expected fastScanAppended .resolved")
            return
        }
        #expect(nextSummary.prompts == 3)
        #expect(nextSummary.firstPrompt == "First big prompt")

        // Compressed framed session resolves directly through fastScanFramed.
        let framedPath = dir.appending(path: "framed.jsonl").path
        do {
            var file = try SessionFile.create(
                at: FilePath(framedPath),
                durability: .none,
                format: SessionFormat(compressed: true, encrypted: false)
            )
            try file.append(.user("Framed prompt"))
        }
        guard case .resolved(let framedSummary?, _) = SessionSummary.fastScan(path: framedPath, keyring: nil) else {
            Issue.record("expected fastScan .resolved for compressed framed session")
            return
        }
        #expect(framedSummary.firstPrompt == "Framed prompt")
        #expect(framedSummary.prompts == 1)

        // Invalid non-session file resolves to nil cleanly.
        let badPath = dir.appending(path: "bad.jsonl").path
        try "not-a-session\n".write(toFile: badPath, atomically: true, encoding: .utf8)
        guard case .resolved(nil, nil) = SessionSummary.fastScan(path: badPath, keyring: nil) else {
            Issue.record("expected .resolved(nil, nil) for invalid header")
            return
        }
    }

    @Test func `summary cache serves persisted hits, prunes stale entries, and enforces hit predicate`() throws {
        // Direct predicate checks kill boolean/operator mutations on summaryCacheHitMatches.
        #expect(SessionSummaryCache.summaryCacheHitMatches(sizeMatches: 1, mtimeMatches: 1, isEncrypted: 0))
        #expect(!SessionSummaryCache.summaryCacheHitMatches(sizeMatches: 1, mtimeMatches: 1, isEncrypted: 1))
        #expect(!SessionSummaryCache.summaryCacheHitMatches(sizeMatches: 0, mtimeMatches: 1, isEncrypted: 0))
        #expect(!SessionSummaryCache.summaryCacheHitMatches(sizeMatches: 1, mtimeMatches: 0, isEncrypted: 0))

        let dir = try makeTempDir("ask-cache-proof")
        defer { try? FileManager.default.removeItem(at: dir) }
        let pathA = dir.appending(path: "a.jsonl").path
        let pathB = dir.appending(path: "b.jsonl").path
        for path in [pathA, pathB] {
            var file = try SessionFile.create(at: FilePath(path), durability: .none)
            try file.append(.user("Prompt A"))
        }
        var cache = SessionSummaryCache(directoryPath: dir.path)
        _ = cache.summary(for: pathA)
        _ = cache.summary(for: pathB)
        cache.save(retaining: ["a.jsonl", "b.jsonl"])

        let cacheFile = dir.appending(path: ".summaries.json").path
        #expect(FileManager.default.fileExists(atPath: cacheFile))

        // Mutate the cached prompt in `.summaries.json` without changing `a.jsonl`: a true cache hit returns the
        // sentinel value (killing any mutation that breaks cache loading, version check, stat, or hit matching).
        let raw = try String(contentsOfFile: cacheFile, encoding: .utf8)
        try raw.replacingOccurrences(of: "Prompt A", with: "FROM_CACHE_SENTINEL")
            .write(toFile: cacheFile, atomically: true, encoding: .utf8)

        var reloaded = SessionSummaryCache(directoryPath: dir.path)
        let fromCacheRaw = reloaded.summary(for: pathA)
        let fromCache = try #require(fromCacheRaw)
        #expect(fromCache.firstPrompt == "FROM_CACHE_SENTINEL")

        // Pruning drops `b.jsonl` and writes the trimmed cache file cleanly.
        reloaded.save(retaining: ["a.jsonl"])
        let pruned = try String(contentsOfFile: cacheFile, encoding: .utf8)
        #expect(pruned.contains("a.jsonl"))
        #expect(!pruned.contains("b.jsonl"))

        // Changing mtime while keeping identical size invalidates the cache hit.
        let older = Date().addingTimeInterval(-3_600)
        try FileManager.default.setAttributes([.modificationDate: older], ofItemAtPath: pathA)
        let afterMtimeChangeRaw = reloaded.summary(for: pathA)
        let afterMtimeChange = try #require(afterMtimeChangeRaw)
        #expect(afterMtimeChange.firstPrompt == "Prompt A")
    }
}
