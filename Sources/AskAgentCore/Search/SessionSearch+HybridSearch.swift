public import AemiSearch
internal import AemiVector
internal import Foundation

extension SessionSearch {
    /// Hybrid BM25 + `AemiVector.TurboQuantIndex` semantic search over `session`'s entries, fused via
    /// reciprocal rank fusion (`k = 60`).
    public func hybridSearch(
        _ query: SearchQuery,
        in session: SessionRecorder,
        embed: ([String]) -> [[Float]]
    ) -> [HybridSessionHit] {
        let lexicalHits = search(query, in: session)
        let docs = session.tree.entries.flatMap { SessionSearchDocuments.documents(of: $0, time: 0) }
        guard !docs.isEmpty,
            let vectorHits = HybridSessionHit.vectorHits(
                query: query.text,
                documents: docs.map(\.text),
                topK: query.limit * 2,
                embed: embed
            )
        else {
            return lexicalHits.map { HybridSessionHit(score: $0.score, snippet: $0.snippet, fields: $0.fields) }
        }
        return Self.fuseSessionHits(
            docs: docs,
            lexicalHits: lexicalHits,
            vectorHits: vectorHits,
            limit: query.limit
        )
    }

    private static func fuseSessionHits(
        docs: [SearchDocument],
        lexicalHits: [SearchHit],
        vectorHits: [VectorSearchHit],
        limit: Int
    ) -> [HybridSessionHit] {
        let rrfK = 60.0
        var scores: [Int: Double] = [:]
        var snippets: [Int: String] = [:]
        var textToIdx: [String: Int] = [:]
        for (i, doc) in docs.enumerated() { textToIdx[doc.text] = i }

        for (rank, hit) in lexicalHits.enumerated() {
            if let idx = textToIdx[hit.snippet] ?? docs.firstIndex(where: { $0.fields == hit.fields }) {
                scores[idx, default: 0] += 1.0 / (rrfK + Double(rank + 1))
                snippets[idx] = hit.snippet
            }
        }
        for (rank, vh) in vectorHits.enumerated() {
            let idx = Int(vh.id)
            guard idx >= 0, idx < docs.count else { continue }
            scores[idx, default: 0] += 1.0 / (rrfK + Double(rank + 1))
            if snippets[idx] == nil { snippets[idx] = String(docs[idx].text.prefix(160)) }
        }
        let ordered = scores.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key < rhs.key
        }
        return ordered.prefix(limit)
            .map { entry in
                HybridSessionHit(
                    score: entry.value,
                    snippet: snippets[entry.key] ?? "",
                    fields: docs[entry.key].fields
                )
            }
    }
}
