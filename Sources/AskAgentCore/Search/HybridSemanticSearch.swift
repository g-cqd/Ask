public import AemiSearch
internal import AemiVector
internal import Foundation

/// One fused BM25 + `AemiVector.TurboQuantIndex` hit returned by ``SessionSearch/hybridSearch(_:in:embed:)``.
public struct HybridSessionHit: Sendable, Equatable {
    public let score: Double
    public let snippet: String
    public let fields: [String: String]

    public init(score: Double, snippet: String, fields: [String: String]) {
        self.score = score
        self.snippet = snippet
        self.fields = fields
    }
}

private func turboQuantVectorHits(
    query: String,
    documents: [String],
    topK: Int,
    embed: ([String]) -> [[Float]]
) -> [VectorSearchHit]? {
    let texts = [query] + documents
    let embeddings = embed(texts)
    guard embeddings.count == texts.count,
        let qVec = embeddings.first,
        qVec.count >= 8, qVec.count % 8 == 0
    else { return nil }

    let docVecs = Array(embeddings.dropFirst())
    guard
        let tq = try? TurboQuantIndex.build(
            vectors: docVecs,
            ids: (0 ..< documents.count).map { UInt64($0) },
            bitWidth: 4,
            centered: documents.count >= 4,
            includeSignPlane: false
        ),
        let vectorHits = try? tq.search(query: qVec, topK: topK, mode: .full(rescoreFactor: 4))
    else { return nil }
    return vectorHits
}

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
        guard let vectorHits = turboQuantVectorHits(query: query, documents: documents, topK: pool.count, embed: embed)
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
            let vectorHits = turboQuantVectorHits(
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
