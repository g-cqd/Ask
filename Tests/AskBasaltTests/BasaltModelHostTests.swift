internal import AskAgentCore
internal import BasaltEngine
internal import Foundation
internal import Testing

@testable import AskBasalt

@Suite("BasaltModelHost prefix cache, accelerator mode, and multi-shard catalog tests")
struct BasaltModelHostTests {
    @Test func `BasaltCatalog collapses multi-shard GGUF files into one entry under their stem`() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ask-basalt-shards-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let shard1 = dir.appending(path: "Qwen4-35B-00001-of-00002.gguf")
        let shard2 = dir.appending(path: "Qwen4-35B-00002-of-00002.gguf")
        try Data("GGUF".utf8).write(to: shard1)
        try Data("GGUF".utf8).write(to: shard2)

        var section = BasaltSection()
        section.modelsDir = dir.path
        let entries = BasaltCatalog.resolvedEntries(for: section)
        #expect(entries.keys.sorted() == ["Qwen4-35B"])
        #expect(entries["Qwen4-35B"]?.lastPathComponent == "Qwen4-35B-00001-of-00002.gguf")
    }

    @Test
    func `BasaltModelHost disables disk prefix cache for encrypted sessions and enables it beside modelsDir otherwise`()
    {
        var section = BasaltSection()
        section.modelsDir = "/tmp/basalt-test/models"
        #expect(BasaltModelHost.resolvedPrefixCacheDirectory(for: section, allowDiskPrefixCache: false) == nil)
        #expect(
            BasaltModelHost.resolvedPrefixCacheDirectory(for: section, allowDiskPrefixCache: true)?.path
                == "/tmp/basalt-test/prefixes"
        )
        #expect(BasaltModelHost.acceleratorMode(nil) == .metal)
        #expect(BasaltModelHost.acceleratorMode("metal") == .metal)
        #expect(BasaltModelHost.acceleratorMode("coreml") == .coreML)
        #expect(BasaltModelHost.acceleratorMode("cpu") == .cpu)
    }
}
