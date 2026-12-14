internal import AemiVector
internal import Foundation

extension SkillCatalog {
    /// Hybrid BM25 + `AemiVector.TurboQuantIndex` semantic search over `selection`, fused via
    /// reciprocal rank fusion (`k = 60`). Falls back to pure lexical ``search(_:selection:)``
    /// if `embed` returns empty, mismatched, or non-multiple-of-8 embeddings.
    public func hybridSearch(
        _ query: String,
        selection: SkillSelection,
        embed: ([String]) -> [[Float]]
    ) -> [Skill] {
        let pool = searchable(selection)
        guard !pool.isEmpty else { return [] }
        guard Self.hasSearchWord(query) else { return Self.sortedByName(pool) }

        let lexical = search(query, selection: selection)
        let documents = pool.map { "\($0.name): \($0.listedText)" }
        guard
            let vectorHits = HybridSessionHit.vectorHits(
                query: query,
                documents: documents,
                topK: pool.count,
                embed: embed
            )
        else { return lexical }

        let rrfK = 60.0
        var fused: [Int: Double] = [:]
        var nameToIdx: [String: Int] = [:]
        for (idx, skill) in pool.enumerated() { nameToIdx[skill.name.lowercased()] = idx }
        for (rank, skill) in lexical.enumerated() {
            if let idx = nameToIdx[skill.name.lowercased()] {
                fused[idx, default: 0] += 1.0 / (rrfK + Double(rank + 1))
            }
        }
        for (rank, hit) in vectorHits.enumerated() {
            let idx = Int(hit.id)
            if idx >= 0, idx < pool.count {
                fused[idx, default: 0] += 1.0 / (rrfK + Double(rank + 1))
            }
        }
        return Self.rankedByScore(fused, in: pool)
    }
}
