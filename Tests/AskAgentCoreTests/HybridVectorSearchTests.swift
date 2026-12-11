import AemiSearch
import Foundation
import Testing

@testable import AskAgentCore

@Suite("Ask AemiVector hybrid semantic search")
struct HybridVectorSearchTests {
    @Test func `SkillCatalog.hybridSearch surfaces semantic matches with zero lexical overlap via TurboQuantIndex`()
        throws
    {
        let scratch = try SkillScratch()
        try scratch.skill(
            "swift-concurrency",
            in: ".agents/skills",
            description: "Structured concurrency actors and async streams"
        )
        try scratch.skill(
            "metal-shaders",
            in: ".agents/skills",
            description: "Apple Silicon GPU kernels and simdgroup matrix multiply"
        )
        try scratch.skill(
            "sqlite-migrations",
            in: ".agents/skills",
            description: "Relational schema upgrades and WAL checkpoints"
        )
        try scratch.skill(
            "tls-certificates",
            in: ".agents/skills",
            description: "X.509 pinning and key rotation"
        )
        let catalog = scratch.discover(["user", "bundled"])
        let selection = SkillSelection(tokens: [], knownSources: SkillSource.fixtureIDs)

        let embed: ([String]) -> [[Float]] = { texts in
            texts.map { text -> [Float] in
                var v = [Float](repeating: 0.05, count: 64)
                let lower = text.lowercased()
                if lower.contains("graphics") || lower.contains("metal") || lower.contains("gpu") {
                    for i in 0 ..< 16 { v[i] = 1.0 }
                } else if lower.contains("actor") || lower.contains("concurrency") {
                    for i in 16 ..< 32 { v[i] = 1.0 }
                } else if lower.contains("sqlite") || lower.contains("schema") {
                    for i in 32 ..< 48 { v[i] = 1.0 }
                } else {
                    for i in 48 ..< 64 { v[i] = 1.0 }
                }
                let inv = 1.0 / v.reduce(Float(0)) { $0 + $1 * $1 }.squareRoot()
                return v.map { $0 * inv }
            }
        }

        let lexicalOnly = catalog.search("graphics pipeline compute", selection: selection)
        let hybrid = catalog.hybridSearch("graphics pipeline compute", selection: selection, embed: embed)
        #expect(lexicalOnly.isEmpty)
        #expect(hybrid.first?.name == "metal-shaders")
    }
}
