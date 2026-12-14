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

    static func vectorHits(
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
            let hits = try? tq.search(query: qVec, topK: topK, mode: .full(rescoreFactor: 4))
        else { return nil }
        return hits
    }
}
