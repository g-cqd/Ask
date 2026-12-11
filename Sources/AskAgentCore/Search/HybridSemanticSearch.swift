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
        guard query.contains(where: { $0.isLetter || $0.isNumber }) else {
            return pool.sorted { ($0.name.lowercased(), $0.name) < ($1.name.lowercased(), $1.name) }
        }

        let lexical = search(query, selection: selection)
        let texts = [query] + pool.map { "\($0.name): \($0.listedText)" }
        let embeddings = embed(texts)
        guard embeddings.count == texts.count,
            let qVec = embeddings.first,
            qVec.count >= 8, qVec.count % 8 == 0
        else { return lexical }

        let docVecs = Array(embeddings.dropFirst())
        guard
            let tq = try? TurboQuantIndex.build(
                vectors: docVecs,
                ids: (0 ..< pool.count).map { UInt64($0) },
                bitWidth: 4,
                centered: pool.count >= 4,
                includeSignPlane: false
            ),
            let vectorHits = try? tq.search(query: qVec, topK: pool.count, mode: .full(rescoreFactor: 4))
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
        return
            fused
            .sorted { a, b in
                if a.value != b.value { return a.value > b.value }
                return (pool[a.key].name.lowercased(), pool[a.key].name)
                    < (pool[b.key].name.lowercased(), pool[b.key].name)
            }
            .map { pool[$0.key] }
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
        guard !docs.isEmpty else {
            return lexicalHits.map { HybridSessionHit(score: $0.score, snippet: $0.snippet, fields: $0.fields) }
        }

        let texts = [query.text] + docs.map(\.text)
        let embeddings = embed(texts)
        guard embeddings.count == texts.count,
            let qVec = embeddings.first,
            qVec.count >= 8, qVec.count % 8 == 0
        else {
            return lexicalHits.map { HybridSessionHit(score: $0.score, snippet: $0.snippet, fields: $0.fields) }
        }

        let docVecs = Array(embeddings.dropFirst())
        guard
            let tq = try? TurboQuantIndex.build(
                vectors: docVecs,
                ids: (0 ..< docs.count).map { UInt64($0) },
                bitWidth: 4,
                centered: docs.count >= 4,
                includeSignPlane: false
            ),
            let vectorHits = try? tq.search(query: qVec, topK: query.limit * 2, mode: .full(rescoreFactor: 4))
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
