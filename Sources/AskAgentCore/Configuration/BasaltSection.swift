public import Foundation

/// The `basalt` section of a configuration file: in-process local GGUF/MLX inference on Apple Silicon via Basalt
/// (zero HTTP server, zero network, zero API key) plus pre-configured local models and optional local task handoff.
///
/// The person's own file only: a project cannot redirect local weight loading to arbitrary paths.
public struct BasaltSection: Sendable, Equatable, CustomStringConvertible, LayeredSection {
    /// Directory scanned for local `.gguf` files and MLX directories (default `~/.cache/basalt/models`).
    public var modelsDir: String?
    /// Pre-configured local models: `"name": "/path/to/model.gguf"` (or `"~/..."`).
    public var models: [String: String]?
    /// Default Basalt model id (used when `--provider basalt` is picked with no `--model`).
    public var defaultModel: String?
    /// Maximum number of local models kept resident in memory at once (default 1, LRU eviction).
    public var maxLoadedModels: Int?
    /// Seconds of inactivity before an unpinned local model is unloaded to reclaim RAM (default 300).
    public var idleUnloadSeconds: Int?
    /// KV-cache quantisation preset (`"fp16"`, `"q8"`, `"q4"`, `"tq4"`).
    public var kvCache: String?
    /// Hardware accelerator mode (`"metal"`, `"coreml"`, or `"cpu"`, default `"metal"`).
    public var accelerator: String?
    /// Optional local Basalt model id (or `"model:profile"`) used to name threads and conversations.
    public var threadNames: String?
    /// Optional local Basalt model id used for thread merge summaries (and automatic fallback when a cloud model fails).
    public var threadSummaries: String?
    /// Optional local Basalt model id used for `/goal` judging.
    public var goalJudge: String?
    /// Optional local Basalt model id used for context compaction summaries.
    public var compaction: String?

    public static let kvCacheWords = ["fp16", "q8", "q4", "tq4"]
    public static let acceleratorWords = ["metal", "coreml", "cpu"]

    public init() {}

    public static let keys = settings.all.map(\.name)

    public var description: String { Self.settings.describe(self) }

    /// Whether a pre-configured model name is safe (no slashes, traversal, or control chars).
    public static func isValidModelName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 128, !name.hasPrefix("."), !name.contains(".."),
            !name.contains("/"), !name.contains("\\")
        else { return false }
        return name.utf8.allSatisfy { $0 >= 0x20 && $0 != 0x7F }
    }

    /// Whether a configured path is absolute or under `~/` and contains no NUL bytes.
    public static func isValidLocalPath(_ path: String) -> Bool {
        guard !path.isEmpty, !path.utf8.contains(0) else { return false }
        return path.hasPrefix("/") || path.hasPrefix("~/")
    }

    /// Expands a leading `~/` against the current home directory.
    public static func expandPath(_ path: String) -> String {
        guard path.hasPrefix("~/") else { return path }
        return FileManager.default.homeDirectoryForCurrentUser.path + "/" + path.dropFirst(2)
    }

    /// The resolved local models directory URL.
    public var resolvedModelsDirectory: URL {
        let raw = modelsDir ?? "~/.cache/basalt/models"
        return URL(fileURLWithPath: Self.expandPath(raw), isDirectory: true)
    }

    /// Pre-configured models with expanded file URLs.
    public var configuredModelURLs: [String: URL] {
        var out: [String: URL] = [:]
        for (name, raw) in models ?? [:] where Self.isValidModelName(name) && Self.isValidLocalPath(raw) {
            out[name] = URL(fileURLWithPath: Self.expandPath(raw))
        }
        return out
    }
}
