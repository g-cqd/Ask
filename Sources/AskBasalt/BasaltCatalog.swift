public import AskAI
public import AskAgentCore
public import BasaltEngine
internal import BasaltFormats
public import Foundation

/// Lightweight, header-only local catalog for the in-process `basalt` provider.
///
/// Combines pre-configured models from `config.json` (`basalt.models`) with `.gguf` files and MLX directories
/// discovered under `basalt.modelsDir` (enforcing `BasaltModelRegistry.discoverModels`'s symlink containment).
/// Never loads weights or compiles Metal pipelines.
public enum BasaltCatalog {
    /// Built-in Basalt provider identifier (`ask --provider basalt`, `/model basalt/<name>`).
    public static let provider = ProviderSettings.basalt

    /// Lists every configured + discovered local model as ``CatalogModel`` entries (without loading weights).
    public static func models(for section: BasaltSection) -> [CatalogModel] {
        let entries = resolvedEntries(for: section)
        let defaultID = section.defaultModel
        let ordered = entries.keys.sorted { a, b in
            if a == defaultID { return true }
            if b == defaultID { return false }
            return a < b
        }
        return ordered.compactMap { id -> CatalogModel? in
            guard let url = entries[id] else { return nil }
            let info = try? ModelInfo.read(url: url)
            let context = info?.contextLength
            let maxOut = context.map { min($0, 32_768) }
            let thinks = info?.reasoningFormat != nil
            return CatalogModel(
                id: id,
                contextWindow: context,
                maxOutputTokens: maxOut,
                reasoningLevels: [],
                supportsThinking: thinks,
                thinkingModes: thinks ? [.adaptive, .enabled] : []
            )
        }
    }

    /// Maps every valid configured and discovered model name to its canonical local file/directory URL.
    /// Configured entries in `basalt.models` take precedence over discovered directory entries.
    public static func resolvedEntries(for section: BasaltSection) -> [String: URL] {
        var result: [String: URL] = [:]
        let discovered = BasaltModelRegistry.discoverModels(in: section.resolvedModelsDirectory)
        for (id, entry) in discovered {
            if let shard = GGUFFormat.parseShardFilename(entry.url.lastPathComponent) {
                guard shard.index == 1 else { continue }
                result[shard.stem] = entry.url
            } else {
                result[id] = entry.url
            }
        }
        for (id, url) in section.configuredModelURLs {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            if FileManager.default.fileExists(atPath: resolved.path) {
                result[id] = resolved
            }
        }
        return result
    }

    /// Resolves a model reference (optionally `"model:profile"`, e.g. `"qwen3-4b:fast"`) to its local URL and profile.
    public static func resolve(
        _ requested: String?,
        in section: BasaltSection
    ) -> (id: String, url: URL, profile: BasaltModelRegistry.Profile?)? {
        let entries = resolvedEntries(for: section)
        let trimmed = requested?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let (baseID, profile) = trimmed.isEmpty ? ("", nil) : BasaltModelRegistry.splitProfile(trimmed)
        if !baseID.isEmpty, let url = entries[baseID] {
            return (baseID, url, profile)
        }
        if let def = section.defaultModel, let url = entries[def] {
            return (def, url, profile)
        }
        guard let first = entries.keys.sorted().first, let url = entries[first] else { return nil }
        return (first, url, profile)
    }
}
