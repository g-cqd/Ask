/// LLMCompiler-style dependency-preserving tool-call batcher (Kim et al., **ICML 2024** — *An LLM
/// Compiler for Parallel Function Calling*).
///
/// Partitions a single model turn's `[ToolInvocation]` into maximal contiguous waves:
/// - Consecutive concurrency-safe read-only calls (`isReadOnly(call) == true`) are grouped into a
///   `.parallel` wave that runs concurrently via `TaskGroup`, then emits results in exact original
///   index order (preserving deterministic KV-cache prefixes and session transcript order).
/// - Any mutating, interactive, or unknown call acts as a `.serial` barrier so side-effect ordering
///   between reads and writes is never reordered.
public enum ToolBatchScheduler {
    public enum Wave: Sendable, Equatable {
        case parallel([ToolInvocation])
        case serial(ToolInvocation)
    }

    /// Conservative set of built-in read-only, side-effect-free tools that are safe to overlap
    /// concurrently within a single turn when no mutating barrier separates them.
    public static let defaultReadOnlyTools: Set<String> = [
        "read",
        "search_session",
        "search_catalog",
        "skill",
        "fetch"
    ]

    /// Partitions `calls` into minimal execution waves while preserving strict read/write barrier
    /// semantics: consecutive read-only calls coalesce into `.parallel` waves (when >= 2 calls),
    /// while every mutating call becomes a `.serial` barrier.
    public static func partition(
        _ calls: [ToolInvocation],
        isReadOnly: (ToolInvocation) -> Bool = { defaultReadOnlyTools.contains($0.name) }
    ) -> [Wave] {
        var waves: [Wave] = []
        var pendingReads: [ToolInvocation] = []

        func flushReads() {
            guard !pendingReads.isEmpty else { return }
            if pendingReads.count == 1 {
                waves.append(.serial(pendingReads[0]))
            } else {
                waves.append(.parallel(pendingReads))
            }
            pendingReads.removeAll(keepingCapacity: true)
        }

        for call in calls {
            if isReadOnly(call) {
                pendingReads.append(call)
            } else {
                flushReads()
                waves.append(.serial(call))
            }
        }
        flushReads()
        return waves
    }
}
