import AskAgentCore
import Foundation
import Synchronization
import Testing

@testable import AskTools

/// A framework that opens only a path reads a verified copy of the file, and the copy goes once the work on it is done. The video
/// test looked for leftovers in the whole temporary folder, where any other test or process can have a copy in use: it failed
/// whenever one did (the mutation run of 2026-12-07). Here the copy is the one this read made.
@Suite("A verified copy is removed once the work on it ends, however it ends")
struct ScopedFileCopyTests {
    private let world: SandboxWorld
    private var file: URL { URL(filePath: world.workspace + "/file.txt") }

    init() throws { world = try SandboxWorld() }

    /// Where the copy was, seen from inside the work.
    private final class Seen: Sendable {
        private let copy = Mutex<URL?>(nil)
        func record(_ url: URL) { copy.withLock { $0 = url } }
        var directory: URL? { copy.withLock { $0?.deletingLastPathComponent() } }
    }

    @Test func `the copy holds the file while the work runs, and is gone after it`() async throws {
        let seen = Seen()
        let text = try await ScopedFile.withCopy(of: file, shownAs: "file.txt", limit: 1 << 20, in: world.context) {
            copy throws(ToolFailure) in
            seen.record(copy)
            return (try? String(contentsOf: copy, encoding: .utf8)) ?? ""
        }
        #expect(text == "workspace file")
        let directory = try #require(seen.directory)
        #expect(directory.lastPathComponent.hasPrefix("ask-read-"))
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test func `the copy is gone after work that fails`() async throws {
        let seen = Seen()
        await #expect(throws: ToolFailure("the work failed")) {
            try await ScopedFile.withCopy(of: file, shownAs: "file.txt", limit: 1 << 20, in: world.context) {
                copy throws(ToolFailure) in
                seen.record(copy)
                throw ToolFailure("the work failed")
            }
        }
        let directory = try #require(seen.directory)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }
}
