internal import AemiJSON
internal import AskAI
internal import AskAgentCore
internal import BasaltEngine
internal import Foundation
internal import Testing

@testable import AskBasalt

/// Offline tests for the in-process `AskBasalt` connector:
/// - `BasaltSection` validation (rejects project-level `basalt`, traversal names, relative paths, out-of-range limits)
/// - `BasaltCatalog` discovery + pre-configured model precedence + symlink escape protection + `:profile` splitting
/// - `BasaltRequestBridge` translation of system prompt, multi-turn tool calls/results, thinking modes, profiles & JSON Schema
/// - `BasaltModelHost` KV-cache precision mapping & clean error when no local model exists
@Suite("In-process Basalt connector, catalog, configuration, and request bridge")
struct AskBasaltTests {
    @Test func `BasaltSection parses user config and refuses project-level basalt or unsafe paths`() throws {
        let valid = """
            {
              "basalt": {
                "modelsDir": "~/.cache/basalt/models",
                "models": { "qwen3-4b": "~/.cache/basalt/models/Qwen3-4B-Q4_K_M.gguf" },
                "defaultModel": "qwen3-4b",
                "maxLoadedModels": 2,
                "idleUnloadSeconds": 120,
                "kvCache": "tq4",
                "threadNames": "qwen3-4b:fast",
                "threadSummaries": "qwen3-4b:concise",
                "goalJudge": "qwen3-4b:concise",
                "compaction": "qwen3-4b"
              }
            }
            """
        let parsed = try ConfigurationFile.parse(Array(valid.utf8), path: "config.json", isProject: false)
        let basalt = try #require(parsed.basalt)
        #expect(basalt.defaultModel == "qwen3-4b")
        #expect(basalt.maxLoadedModels == 2)
        #expect(basalt.kvCache == "tq4")
        #expect(basalt.threadNames == "qwen3-4b:fast")
        #expect(basalt.goalJudge == "qwen3-4b:concise")
        #expect(basalt.compaction == "qwen3-4b")

        // Project files MUST NOT set `basalt` (prevents untrusted repos redirecting weight loading).
        #expect(throws: ConfigurationError.self) {
            _ = try ConfigurationFile.parse(Array(valid.utf8), path: ".ask/config.json", isProject: true)
        }

        // Unsafe model names or relative paths are refused.
        let badName = #"{"basalt":{"models":{"../escape":"/tmp/m.gguf"}}}"#
        #expect(throws: ConfigurationError.self) {
            _ = try ConfigurationFile.parse(Array(badName.utf8), path: "config.json", isProject: false)
        }
        let badPath = #"{"basalt":{"models":{"m":"relative/m.gguf"}}}"#
        #expect(throws: ConfigurationError.self) {
            _ = try ConfigurationFile.parse(Array(badPath.utf8), path: "config.json", isProject: false)
        }
    }

    @Test func `BasaltCatalog resolves pre-configured models, directory models, profiles, and blocks symlink escapes`()
        throws
    {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("ask-basalt-\(UUID().uuidString)", isDirectory: true)
        let dir = root.appendingPathComponent("models", isDirectory: true)
        let outside = root.appendingPathComponent("outside", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)

        let discoveredFile = dir.appendingPathComponent("local-auto.gguf")
        let configuredFile = outside.appendingPathComponent("pinned.gguf")
        try Data("GGUF".utf8).write(to: discoveredFile)
        try Data("GGUF".utf8).write(to: configuredFile)
        // Symlink inside modelsDir pointing outside MUST be ignored by directory discovery.
        try fm.createSymbolicLink(
            at: dir.appendingPathComponent("escape.gguf"),
            withDestinationURL: configuredFile
        )

        var section = BasaltSection()
        section.modelsDir = dir.path
        section.models = ["qwen-pinned": configuredFile.path]
        section.defaultModel = "qwen-pinned"

        let entries = BasaltCatalog.resolvedEntries(for: section)
        #expect(entries["local-auto"] != nil)
        #expect(entries["qwen-pinned"] != nil)
        #expect(entries["escape"] == nil)

        let withProfile = try #require(BasaltCatalog.resolve("qwen-pinned:fast", in: section))
        #expect(withProfile.id == "qwen-pinned")
        #expect(withProfile.profile?.name == "fast")
        #expect(withProfile.profile?.thinking == .disabled)
    }

    @Test func `BasaltRequestBridge maps system prompt, tool calls, tool results, thinking, profile, and JSON schema`()
        throws
    {
        let schema = try JSONObject(validating: Array(#"{"type":"object","properties":{"x":{"type":"string"}}}"#.utf8))
        let args = try JSONObject(validating: Array(#"{"x":"ok"}"#.utf8))
        let request = ModelRequest(
            model: "qwen3-4b:concise",
            maxTokens: 2048,
            systemPrompt: ["System instructions."],
            messages: [
                ModelMessage(role: .user, blocks: [.text("Run tool")]),
                ModelMessage(
                    role: .assistant,
                    blocks: [.thinking(text: "plan", signature: ""), .toolCall(id: "c1", name: "check", input: args)]
                ),
                ModelMessage(role: .user, blocks: [.toolResult(id: "c1", content: "done", isError: false)])
            ],
            tools: [ToolDefinition(name: "check", description: "Check status", inputSchema: schema)],
            thinking: .budget(tokens: 512, effort: nil)
        )
        let profile = BasaltCatalog.resolve("qwen3-4b:concise", in: BasaltSection())?.profile
        let gen = BasaltRequestBridge.makeGenerationRequest(
            from: request,
            profile: profile,
            jsonSchema: #"{"type":"object"}"#
        )
        #expect(gen.turns.count == 4)
        #expect(gen.turns[0].role == "system")
        #expect(gen.turns[2].role == "assistant")
        #expect(gen.turns[2].reasoning == "plan")
        #expect(gen.turns[2].toolCalls.first?.function.name == "check")
        #expect(gen.turns[3].role == "tool")
        #expect(gen.turns[3].name == "check")
        #expect(gen.thinking == BasaltEngineSession.ThinkingMode.enabled)
        #expect(gen.thinkingBudget == 512)
        #expect(gen.jsonSchema == #"{"type":"object"}"#)
        #expect(gen.tools.count == 1)
    }

    @Test func `BasaltModelHost fails with a clear message when no local model exists`() async {
        var section = BasaltSection()
        section.modelsDir = "/tmp/nonexistent-basalt-dir-\(UUID().uuidString)"
        let host = BasaltModelHost()
        await #expect(throws: BasaltProviderError.self) {
            _ = try await host.session(for: "missing", section: section)
        }
    }

    @Test
    func `BasaltModelHost auto-fits context, slot count, and KV budget for 16 GiB Macs without cacheBudgetExceeded`() {
        #expect(BasaltModelHost.kvPrecision("q8") == .kivi4)
        #expect(BasaltModelHost.kvPrecision("fp16") == .float16)
        #expect(BasaltModelHost.kvPrecision("tq4") == .tq4)

        let qwen35 = ModelInfo(
            url: URL(fileURLWithPath: "/tmp/qwen35-9b.gguf"),
            name: "DeepSeek-V4-Pro-Qwen3.5-9B",
            format: "gguf",
            architecture: "qwen35",
            layerCount: 32,
            embeddingDimension: 4096,
            headCount: 16,
            keyValueHeadCount: 4,
            headDimension: 256,
            vocabularySize: 248_320,
            contextLength: 262_144,
            parameterCount: 8_950_000_000,
            quantisation: "Q4_K_M",
            chatTemplateFamily: "chatml",
            fileSizeBytes: 5_780_000_000,
            isHybrid: true,
            kvOwnerLayerCount: 8,
            maxAttentionHeadDimension: 256,
            hasHeterogeneousKV: false,
            recurrentBytesPerSlot: 50_331_648,
            isSparseMoE: false,
            recommendedSampling: SamplingDefaults(),
            reasoningFormat: nil
        )
        let qwenSizing = BasaltModelHost.sessionSizing(
            info: qwen35,
            physicalMemoryBytes: 16 << 30,
            kvPrecision: .kivi4
        )
        #expect(qwenSizing.slotCount == 1)
        #expect(qwenSizing.contextCapacity == 32_768)
        let qwenEst = qwen35.estimatedMemory(
            contextCapacity: qwenSizing.contextCapacity,
            kvCachePrecision: .kivi4,
            slotCount: qwenSizing.slotCount
        )
        #expect(qwenSizing.cacheBudgetBytes >= Int(qwenEst.kvCacheBytesPerSlot))

        let gemma26B = ModelInfo(
            url: URL(fileURLWithPath: "/tmp/gemma4-26b-a4b.gguf"),
            name: "Gemma4-26B-A4B",
            format: "gguf",
            architecture: "gemma4",
            layerCount: 30,
            embeddingDimension: 2816,
            headCount: 16,
            keyValueHeadCount: 8,
            headDimension: 256,
            vocabularySize: 262_144,
            contextLength: 262_144,
            parameterCount: 26_000_000_000,
            quantisation: "Q4_K_M",
            chatTemplateFamily: "gemma4",
            fileSizeBytes: 16_790_000_000,
            isHybrid: false,
            kvOwnerLayerCount: 30,
            maxAttentionHeadDimension: 512,
            hasHeterogeneousKV: true,
            recurrentBytesPerSlot: 0,
            isSparseMoE: true,
            recommendedSampling: SamplingDefaults(),
            reasoningFormat: nil
        )
        let gemmaSizing = BasaltModelHost.sessionSizing(
            info: gemma26B,
            physicalMemoryBytes: 16 << 30,
            kvPrecision: .kivi4
        )
        #expect(gemmaSizing.slotCount == 1)
        #expect(gemmaSizing.contextCapacity >= 4_096)
        let gemmaEst = gemma26B.estimatedMemory(
            contextCapacity: gemmaSizing.contextCapacity,
            kvCachePrecision: .kivi4,
            slotCount: gemmaSizing.slotCount
        )
        #expect(gemmaSizing.cacheBudgetBytes >= Int(gemmaEst.kvCacheBytesPerSlot))
    }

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
