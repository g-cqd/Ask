internal import AemiSearch

extension SkillCatalog {
    /// The skills `selection` lets a model find, each name once (the winner of its precedence), and none that asked not to be offered.
    public func searchable(_ selection: SkillSelection) -> [Skill] {
        var seen = Set<String>()
        return (skills + shadowed)
            .filter {
                guard selection.includes(source: $0.source, scope: $0.scope) else { return false }
                // A user-only winner must not expose a shadowed version of the same name by default.
                return seen.insert($0.name.lowercased()).inserted && $0.modelInvocable
            }
    }

    /// The skills matching `query`, best first; every one, by name, when `query` has no word.
    ///
    /// Ranked by BM25 over metadata only, as `search_session` ranks a session (AemiSearch): a word found in few skills counts more
    /// than one found in most, a skill's name is split at its dashes and capitals and counts three times its description, and a word
    /// also finds the words it is part of and those one or two edits away. Permission filters precede ranking.
    public func search(_ query: String, selection: SkillSelection) -> [Skill] {
        let pool = searchable(selection)
        guard Self.hasSearchWord(query) else { return Self.sortedByName(pool) }
        let index = SearchIndex()
        for (number, skill) in pool.enumerated() {
            _ = index.add(SearchDocument(text: skill.name, fields: ["skill": String(number), "part": "name"]))
            _ = index.add(SearchDocument(text: skill.listedText, fields: ["skill": String(number), "part": "text"]))
        }
        let hits = index.search(
            SearchQuery(String(query.prefix(512)), limit: pool.count * 2, fieldBoosts: ["part": ["name": 3]])
        )
        var scores: [Int: Double] = [:]
        for hit in hits {
            guard let number = hit.fields["skill"].flatMap(Int.init) else { continue }
            scores[number, default: 0] += hit.score
        }
        return Self.rankedByScore(scores, in: pool)
    }

    static func hasSearchWord(_ query: String) -> Bool {
        query.contains(where: { $0.isLetter || $0.isNumber })
    }

    static func sortedByName(_ pool: [Skill]) -> [Skill] {
        pool.sorted { ($0.name.lowercased(), $0.name) < ($1.name.lowercased(), $1.name) }
    }

    static func rankedByScore(_ scores: [Int: Double], in pool: [Skill]) -> [Skill] {
        scores.sorted { left, right in
            if left.value != right.value { return left.value > right.value }
            return (pool[left.key].name.lowercased(), pool[left.key].name)
                < (pool[right.key].name.lowercased(), pool[right.key].name)
        }
        .map { pool[$0.key] }
    }
}
