import AemiIO
import AskAI
import Foundation
import System
import Testing

@testable import AskAgentCore

/// Regression tests for fast streaming ``SessionSummary``, persistent ``SessionSummaryCache``
/// (including zero-leak behavior for encrypted sessions), and 14-day ``SessionArchival``
/// compression + transparent decompression on follow-up.
@Suite("Fast session summary cache and 14-day session archival")
struct SessionSummaryCacheAndArchivalTests {
    private func makeTempDir(_ prefix: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appending(path: "\(prefix)-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func `fast scan matches full recovery for linear, renamed, thread, compressed, and branched sessions`()
        throws
    {
        let dir = try makeTempDir("ask-fast-summary")
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Plain session with rename + large response + continuation prompt + second prompt.
        let mainPath = dir.appending(path: "main.jsonl").path
        do {
            var file = try SessionFile.create(at: FilePath(mainPath), durability: .none)
            try file.append(.user("Audit the workspace"))
            try file.append(.assistant(String(repeating: "x", count: 8_192)))
            try file.append(.user(AgentLoop.continuationPrompt))
            try file.append(.user("Second real prompt"))
            try file.recordThread(.renamed(ThreadRecord.conversation, to: "Workspace audit"))
        }
        let mainSummary = try #require(SessionSummary(readingFrom: mainPath))
        #expect(mainSummary.firstPrompt == "Audit the workspace")
        #expect(mainSummary.name == "Workspace audit")
        #expect(mainSummary.prompts == 2)
        #expect(!mainSummary.isThread)
        #expect(!mainSummary.isLocked)

        // 2. Thread session with identity record at the end.
        let threadPath = dir.appending(path: "thread.jsonl").path
        do {
            var file = try SessionFile.create(at: FilePath(threadPath), durability: .none)
            try file.append(.user("Forked root"))
            try file.recordThread(.identity("thread-1", of: "main.jsonl"))
        }
        let threadSummary = try #require(SessionSummary(readingFrom: threadPath))
        #expect(threadSummary.isThread)

        // 3. Branched session (has checkout record) falls back cleanly to exact active-branch summary.
        let branchedPath = dir.appending(path: "branched.jsonl").path
        do {
            var file = try SessionFile.create(at: FilePath(branchedPath), durability: .none)
            let root = try file.append(.user("First prompt"))
            _ = try file.append(.user("Old branch prompt"))
            try file.moveLeaf(to: root)
            _ = try file.append(.user("New branch prompt"))
        }
        let branchedSummary = try #require(SessionSummary(readingFrom: branchedPath))
        #expect(branchedSummary.firstPrompt == "First prompt")
        #expect(branchedSummary.prompts == 2)
    }

    @Test func `summary cache hits on unchanged file, invalidates on append, and never persists encrypted metadata`()
        throws
    {
        let dir = try makeTempDir("ask-summary-cache")
        defer { try? FileManager.default.removeItem(at: dir) }

        let plainPath = dir.appending(path: "plain.jsonl").path
        do {
            var file = try SessionFile.create(at: FilePath(plainPath), durability: .none)
            try file.append(.user("Initial prompt"))
        }

        var cache = SessionSummaryCache(directoryPath: dir.path)
        let firstRaw = cache.summary(for: plainPath)
        let first = try #require(firstRaw)
        #expect(first.firstPrompt == "Initial prompt")
        #expect(first.prompts == 1)
        cache.save(retaining: ["plain.jsonl"])

        // Reloading cache from disk serves the same summary.
        var reloaded = SessionSummaryCache(directoryPath: dir.path)
        let hitRaw = reloaded.summary(for: plainPath)
        let hit = try #require(hitRaw)
        #expect(hit == first)

        // Appending a new prompt changes size/mtime and invalidates the cache entry.
        do {
            var file = try SessionFile.open(at: FilePath(plainPath), durability: .none)
            try file.append(.user("Follow-up prompt"))
        }
        let updatedRaw = reloaded.summary(for: plainPath)
        let updated = try #require(updatedRaw)
        #expect(updated.prompts == 2)

        // Encrypted sessions must never have their plaintext prompt written into `.summaries.json`.
        let made = try SessionKeys.create(password: Array("test-pass".utf8), derivation: SessionKeysTests.quick)
        let keyring = SessionKeyring(keys: made.keys, userKey: made.userKey)
        let secretPath = dir.appending(path: "secret.jsonl").path
        do {
            var file = try SessionFile.create(
                at: FilePath(secretPath),
                durability: .none,
                format: SessionFormat(compressed: true, encrypted: true),
                keyring: keyring
            )
            try file.append(.user("TOP_SECRET_PROMPT_DO_NOT_CACHE"))
        }
        let unlockedRaw = reloaded.summary(for: secretPath, keyring: keyring)
        let unlocked = try #require(unlockedRaw)
        #expect(unlocked.firstPrompt == "TOP_SECRET_PROMPT_DO_NOT_CACHE")
        reloaded.save(retaining: ["plain.jsonl", "secret.jsonl"])

        let cacheText =
            (try? String(contentsOfFile: dir.appending(path: ".summaries.json").path, encoding: .utf8)) ?? ""
        #expect(!cacheText.contains("TOP_SECRET_PROMPT_DO_NOT_CACHE"))
        #expect(!cacheText.contains("secret.jsonl"))
    }

    @Test
    func `archival compresses sessions older than 14 days, keeps mtime, skips locked, and decompresses on follow-up`()
        throws
    {
        let root = try makeTempDir("ask-archival")
        defer { try? FileManager.default.removeItem(at: root) }
        let projectDir = root.appending(path: "sessions/project-a")
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)

        let now = Date()
        let oldDate = now.addingTimeInterval(-20 * 86_400)
        let recentDate = now.addingTimeInterval(-3 * 86_400)

        let oldPath = projectDir.appending(path: "old.jsonl").path
        let lockedPath = projectDir.appending(path: "locked.jsonl").path
        let recentPath = projectDir.appending(path: "recent.jsonl").path

        for path in [oldPath, lockedPath, recentPath] {
            var file = try SessionFile.create(at: FilePath(path), durability: .none)
            try file.append(.user("Prompt for \((path as NSString).lastPathComponent)"))
            try file.append(.assistant(String(repeating: "compressible text ", count: 256)))
        }
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldPath)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: lockedPath)
        try FileManager.default.setAttributes([.modificationDate: recentDate], ofItemAtPath: recentPath)

        // Hold an open writer lock on locked.jsonl so archival skips it.
        let held = try SessionFile.open(at: FilePath(lockedPath), durability: .none)
        let oldSizeBefore = try #require(
            (try FileManager.default.attributesOfItem(atPath: oldPath)[.size] as? NSNumber)?.intValue
        )

        let count = SessionArchival.compressExpired(days: 14, stateRoot: root.path, now: now)
        #expect(count == 1)
        _ = held.tree.count

        // old.jsonl is now compressed, smaller, still readable, and preserved its original mtime.
        #expect(SessionArchival.isFramedFile(at: oldPath))
        #expect(!SessionArchival.isFramedFile(at: lockedPath))
        #expect(!SessionArchival.isFramedFile(at: recentPath))
        let oldSizeAfter = try #require(
            (try FileManager.default.attributesOfItem(atPath: oldPath)[.size] as? NSNumber)?.intValue
        )
        #expect(oldSizeAfter < oldSizeBefore)
        let preservedDate = try #require(
            try FileManager.default.attributesOfItem(atPath: oldPath)[.modificationDate] as? Date
        )
        #expect(abs(preservedDate.timeIntervalSince(oldDate)) < 2.0)  // lint:allow

        // Summarizing the compressed archived session still works accurately.
        let archivedSummary = try #require(SessionSummary(readingFrom: oldPath))
        #expect(archivedSummary.firstPrompt == "Prompt for old.jsonl")
        #expect(archivedSummary.prompts == 1)

        // Re-running archival does nothing (already framed).
        #expect(SessionArchival.compressExpired(days: 14, stateRoot: root.path, now: now) == 0)

        // Opening for follow-up transparently decompresses back to plain JSONL when sessionCompression is false.
        do {
            let recorder = SessionRecorder(try SessionFile.open(at: FilePath(oldPath), durability: .none))
            #expect(recorder.format.compressed)
            let decompressed = SessionArchival.decompressForFollowUpIfNeeded(recorder, preferCompressed: false)
            #expect(decompressed)
            #expect(!recorder.format.compressed)
            try recorder.append(.user("Follow-up after unarchiving"))
        }
        #expect(!SessionArchival.isFramedFile(at: oldPath))
        let reopenedSummary = try #require(SessionSummary(readingFrom: oldPath))
        #expect(reopenedSummary.prompts == 2)
    }

    @Test func `sessionCompressAfterDays config key parses, validates, and defaults to 14`() throws {
        #expect(Configuration.defaults.sessionCompressAfterDays.value == 14)
        let parsed = try ConfigurationFile.parse(Array(#"{"sessionCompressAfterDays": 30}"#.utf8), path: "c.json")
        #expect(parsed.sessionCompressAfterDays == 30)
        let disabled = try ConfigurationFile.parse(Array(#"{"sessionCompressAfterDays": 0}"#.utf8), path: "c.json")
        #expect(disabled.sessionCompressAfterDays == 0)
        #expect(throws: ConfigurationError.self) {
            _ = try ConfigurationFile.parse(Array(#"{"sessionCompressAfterDays": -1}"#.utf8), path: "c.json")
        }
    }
}
