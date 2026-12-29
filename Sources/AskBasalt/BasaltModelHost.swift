public import AskAgentCore
internal import BasaltCore
public import BasaltEngine
public import Foundation

/// Process-wide lazy host for in-process Basalt sessions.
///
/// Zero weights are loaded at startup: a model is loaded on the first request that names it, evicted by LRU
/// once `maxLoadedModels` is exceeded, and unloaded after `idleUnloadSeconds` of inactivity or on explicit
/// ``unloadAll()`` at shutdown.
public actor BasaltModelHost {
    public static let shared = BasaltModelHost()

    private struct Slot {
        let url: URL
        let kvCache: KVCachePrecision
        let session: BasaltEngineSession
        var lastUsed: Date
    }

    private var loaded: [String: Slot] = [:]

    public init() {}

    /// Resolves and lazily loads a ``BasaltEngineSession`` for `requestedModel` under `section`.
    public func session(
        for requestedModel: String?,
        section: BasaltSection
    ) async throws -> (id: String, session: BasaltEngineSession, profile: BasaltModelRegistry.Profile?) {
        let now = Date()
        let idleTTL = TimeInterval(section.idleUnloadSeconds ?? 300)
        if idleTTL > 0 { await evictIdle(olderThan: idleTTL, now: now) }

        guard let resolved = BasaltCatalog.resolve(requestedModel, in: section) else {
            throw BasaltProviderError.noModelFound(
                requested: requestedModel,
                directory: section.resolvedModelsDirectory.path
            )
        }
        let kv = Self.kvPrecision(section.kvCache)
        if var existing = loaded[resolved.id], existing.url == resolved.url, existing.kvCache == kv {
            existing.lastUsed = now
            loaded[resolved.id] = existing
            return (resolved.id, existing.session, resolved.profile)
        }

        let limit = max(1, section.maxLoadedModels ?? 1)
        await evictToCapacity(limit - 1)

        let info = try? ModelInfo.read(url: resolved.url)
        let sizing = Self.sessionSizing(
            info: info,
            physicalMemoryBytes: Int(ProcessInfo.processInfo.physicalMemory),
            kvPrecision: kv
        )
        let created = try await BasaltEngineSession(
            modelURL: resolved.url,
            modelName: resolved.id,
            contextCapacity: sizing.contextCapacity,
            cacheBudgetBytes: sizing.cacheBudgetBytes,
            kvCachePrecision: kv,
            slotCount: sizing.slotCount,
            acceleratorMode: .metal
        )
        loaded[resolved.id] = Slot(url: resolved.url, kvCache: kv, session: created, lastUsed: Date())
        return (resolved.id, created, resolved.profile)
    }

    /// Computes safe `(contextCapacity, cacheBudgetBytes, slotCount)` for `info` on a Mac with
    /// `physicalMemoryBytes` using `MemoryAutoFit.recommend`, preventing `cacheBudgetExceeded` on
    /// hybrid (`qwen35`) and heterogeneous-attention (`gemma4`) checkpoints.
    static func sessionSizing(
        info: ModelInfo?,
        physicalMemoryBytes: Int,
        kvPrecision: KVCachePrecision
    ) -> (contextCapacity: Int, cacheBudgetBytes: Int, slotCount: Int) {
        guard let info else {
            return (contextCapacity: 8_192, cacheBudgetBytes: 512 << 20, slotCount: 1)
        }
        let rec = MemoryAutoFit.recommend(
            info: info,
            physicalMemoryBytes: physicalMemoryBytes,
            kvPrecision: kvPrecision
        )
        return (
            contextCapacity: max(2_048, rec.contextCapacity),
            cacheBudgetBytes: rec.recommendedCacheBudgetBytes,
            slotCount: max(1, rec.slotCount)
        )
    }

    /// Unloads every resident Basalt session and frees GPU KV caches immediately.
    public func unloadAll() async {
        let sessions = loaded.values.map(\.session)
        loaded.removeAll()
        for session in sessions { await session.unload() }
    }

    private func evictIdle(olderThan seconds: TimeInterval, now: Date) async {
        let expired = loaded.filter { now.timeIntervalSince($0.value.lastUsed) > seconds }
        for (id, slot) in expired {
            loaded.removeValue(forKey: id)
            await slot.session.unload()
        }
    }

    private func evictToCapacity(_ target: Int) async {
        while loaded.count > max(0, target) {
            guard let victim = loaded.min(by: { $0.value.lastUsed < $1.value.lastUsed }) else { break }
            loaded.removeValue(forKey: victim.key)
            await victim.value.session.unload()
        }
    }

    static func kvPrecision(_ raw: String?) -> KVCachePrecision {
        switch raw?.lowercased() {
            case "fp16", "f16": .float16
            case "tq4": .tq4
            case "kivi4", "q8", nil: .kivi4
            default: .kivi4
        }
    }
}
