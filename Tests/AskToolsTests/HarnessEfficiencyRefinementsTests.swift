internal import AemiJSON
internal import AskAI
internal import AskAgentCore
internal import Foundation
internal import Testing

@testable import AskTools

@Suite("Harness tooling refinements save turns on cwd, fuzzy edits, duplicate reads and idle job polls")
struct HarnessEfficiencyRefinementsTests {
    @Test func `BashTool runs inside an explicit cwd parameter without needing cd`() async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ask-cwd-\(UUID().uuidString)")
        let sub = root.appendingPathComponent("nested")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let tool = BashTool(jobs: JobTable())
        let args = try JSONObject(validating: Array(#"{"command":"pwd","cwd":"nested"}"#.utf8))
        let out = await tool.run(args, in: ToolContext(workingDirectory: root.path))
        #expect(!out.isError)
        #expect(out.content.contains(sub.standardizedFileURL.lastPathComponent))
    }

    @Test func `FileEdit recovers from trailing-whitespace or CRLF drift and shows closest numbered lines on miss`()
        async throws
    {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ask-edit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("Sample.swift")
        try "func alpha() {   \r\n    let value = 41\t\r\n}\r\n".write(to: file, atomically: true, encoding: .utf8)
        let write = WriteTool()
        let context = ToolContext(workingDirectory: dir.path)

        let okArgs = try JSONObject(
            validating: Array(
                #"{"path":"Sample.swift","old_text":"func alpha() {\n    let value = 41\n}","new_text":"func alpha() {\n    let value = 42\n}"}"#
                    .utf8
            )
        )
        let ok = await write.run(okArgs, in: context)
        #expect(!ok.isError)
        let updated = try String(contentsOf: file, encoding: .utf8)
        #expect(updated.contains("let value = 42"))

        let missArgs = try JSONObject(
            validating: Array(
                #"{"path":"Sample.swift","old_text":"func alpha() {\n    let value = 999\n}","new_text":"noop"}"#.utf8
            )
        )
        let miss = await write.run(missArgs, in: context)
        #expect(miss.isError)
        #expect(miss.content.contains("Closest match (lines"))
        #expect(miss.content.contains("let value = 42"))
    }

    @Test func `ReadTool deduplicates unchanged reads via ReadCache and invalidates after WriteTool edits`()
        async throws
    {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ask-read-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let file = dir.appendingPathComponent("Notes.txt")
        try "line one\nline two\n".write(to: file, atomically: true, encoding: .utf8)

        let cache = ReadCache()
        let context = ToolContext(workingDirectory: dir.path).withReadCache(cache)
        let read = ReadTool()
        let write = WriteTool()
        let readArgs = try JSONObject(validating: Array(#"{"path":"Notes.txt"}"#.utf8))

        let first = await read.run(readArgs, in: context)
        #expect(first.content == "line one\nline two\n")

        let second = await read.run(readArgs, in: context)
        #expect(second.content.contains("unchanged since your earlier read"))

        let editArgs = try JSONObject(
            validating: Array(#"{"path":"Notes.txt","old_text":"line two","new_text":"line three"}"#.utf8)
        )
        _ = await write.run(editArgs, in: context)

        let third = await read.run(readArgs, in: context)
        #expect(third.content == "line one\nline three\n")
    }

    @Test func `JobTable tracks consecutive empty status polls and resets when output arrives`() {
        let jobs = JobTable()
        #expect(jobs.recordStatusPoll(for: "job-1", printed: false) == 1)
        #expect(jobs.recordStatusPoll(for: "job-1", printed: false) == 2)
        #expect(jobs.recordStatusPoll(for: "job-1", printed: true) == 0)
        #expect(jobs.recordStatusPoll(for: "job-1", printed: false) == 1)
        jobs.resetStatusPolls(for: "job-1")
        #expect(jobs.recordStatusPoll(for: "job-1", printed: false) == 1)
    }
}
