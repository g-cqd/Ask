internal import AemiJSON

extension AgyModelListing {
    /// Canonical ordering for thinking efforts when synthesizing families from variant ids.
    private static let effortRank: [String: Int] = [
        "minimal": 0, "low": 1, "medium": 2, "high": 3, "xhigh": 4, "max": 5
    ]

    /// Coalesces Antigravity effort variants (`<family>-<effort>`, e.g. `gemini-4-neon-high`, `gemini-helium-low`,
    /// `gemini-4-hydrogen-tiered-xhigh`, `claude-opus-5-5-medium`) into deduplicated family entries, whether the
    /// server advertised them in `groupedModels` or only as separate effort-suffixed ids.
    static func families(_ root: JSON, variants: [String: CatalogModel], order: [String], standard: String?)
        -> [CatalogModel]
    {
        coalescedFamilies(root, variants: variants, order: order, standard: standard).families
    }

    static func coalescedFamilies(_ root: JSON, variants: [String: CatalogModel], order: [String], standard: String?)
        -> (families: [CatalogModel], memberVariants: Set<String>)
    {
        var levelsByFamily = explicitGroupedLevels(in: root, variants: variants)
        let tieredMembers = foldInferredVariants(
            order: order,
            variants: variants,
            into: &levelsByFamily
        )
        var members = tieredMembers
        var found: [(position: Int, model: CatalogModel)] = []
        for (family, rawLevels) in levelsByFamily {
            guard
                let built = makeFamily(
                    id: family,
                    rawLevels: rawLevels,
                    variants: variants,
                    order: order,
                    standard: standard
                )
            else { continue }
            for suffix in built.model.reasoningLevels { members.insert("\(family)-\(suffix)") }
            found.append(built)
        }
        let sorted = found.sorted { ($0.position, $0.model.id) < ($1.position, $1.model.id) }.map(\.model)
        return (sorted, members)
    }

    private static func explicitGroupedLevels(
        in root: JSON,
        variants: [String: CatalogModel]
    ) -> [String: [String]] {
        var levelsByFamily: [String: [String]] = [:]
        root["groupedModels"]
            .forEachMember { name, entry in
                let family = String(name)
                guard CatalogModel.validID(family), variants[family] == nil else { return }
                let suffixes = (entry["supportedThinkingLevels"].array ?? []).compactMap { $0["thinkingSuffix"].string }
                var levels: [String] = []
                for suffix in suffixes where ThinkingLevel(rawValue: suffix)?.isEffort == true {
                    let variantID = "\(family)-\(suffix)"
                    guard variants[variantID] != nil, variants[variantID]?.unsuitable == nil,
                        !levels.contains(suffix)
                    else { continue }
                    levels.append(suffix)
                }
                if !levels.isEmpty { levelsByFamily[family] = levels }
            }
        return levelsByFamily
    }

    private static func foldInferredVariants(
        order: [String],
        variants: [String: CatalogModel],
        into levelsByFamily: inout [String: [String]]
    ) -> Set<String> {
        var inferredByFamily: [String: [String]] = [:]
        var tieredMembers = Set<String>()
        for id in order {
            guard let model = variants[id], model.unsuitable == nil else { continue }
            let base = AgyRequestEncoder.familyBase(of: id)
            guard base != id, CatalogModel.validID(base), variants[base] == nil else { continue }
            let suffix = String(id.dropFirst(base.count + 1))
            guard ThinkingLevel(rawValue: suffix)?.isEffort == true else { continue }
            if base.hasSuffix("-tiered") {
                let canonical = String(base.dropLast("-tiered".count))
                if levelsByFamily[canonical] != nil {
                    tieredMembers.insert(id)
                    continue
                }
            }
            if var existing = levelsByFamily[base] {
                if !existing.contains(suffix) {
                    existing.append(suffix)
                    levelsByFamily[base] = existing
                }
            } else {
                var bucket = inferredByFamily[base] ?? []
                if !bucket.contains(suffix) { bucket.append(suffix) }
                inferredByFamily[base] = bucket
            }
        }
        for (family, suffixes) in inferredByFamily where suffixes.count >= 2 {
            levelsByFamily[family] = suffixes
        }
        return tieredMembers
    }

    private static func makeFamily(
        id family: String,
        rawLevels: [String],
        variants: [String: CatalogModel],
        order: [String],
        standard: String?
    ) -> (position: Int, model: CatalogModel)? {
        let levels = rawLevels.sorted { (effortRank[$0] ?? 99, $0) < (effortRank[$1] ?? 99, $1) }
        guard let fallback = levels.last else { return nil }
        let named = standard.flatMap { id in levels.first { "\(family)-\($0)" == id } }
        let chosen = named ?? (levels.contains("high") ? "high" : fallback)
        let limits = variants["\(family)-\(chosen)"]
        let position = levels.compactMap { order.firstIndex(of: "\(family)-\($0)") }.min() ?? order.count
        return (
            position,
            CatalogModel(
                id: family,
                contextWindow: limits?.contextWindow,
                maxOutputTokens: limits?.maxOutputTokens,
                reasoningLevels: levels,
                defaultReasoningLevel: chosen,
                supportsThinking: true,
                thinkingModes: [.adaptive]
            )
        )
    }

    /// Annotates each variant belonging to a coalesced family (`<family>-<suffix>` or `<family>-tiered-<suffix>`)
    /// with its family's effort levels, its own suffix as default effort, and `.adaptive` thinking mode. Variants
    /// already represented by a family entry are marked with `unsuitable: "effort variant of <family>"` so `/model`
    /// and `ask models` deduplicate them by default while still allowing explicit `--model <family>-<effort>` or
    /// `ask models --all`.
    static func withFamilyEfforts(_ models: [CatalogModel], families: [CatalogModel]) -> [CatalogModel] {
        var variantInfo: [String: (family: String, levels: [String], suffix: String)] = [:]
        for family in families {
            for suffix in family.reasoningLevels {
                variantInfo["\(family.id)-\(suffix)"] = (family.id, family.reasoningLevels, suffix)
                variantInfo["\(family.id)-tiered-\(suffix)"] = (family.id, family.reasoningLevels, suffix)
            }
        }
        guard !variantInfo.isEmpty else { return models }
        return models.map { model in
            guard let info = variantInfo[model.id] else { return model }
            return CatalogModel(
                id: model.id,
                contextWindow: model.contextWindow,
                maxOutputTokens: model.maxOutputTokens,
                reasoningLevels: info.levels,
                defaultReasoningLevel: info.suffix,
                supportsThinking: model.supportsThinking ?? true,
                thinkingModes: [.adaptive],
                api: model.api,
                acceptsImages: model.acceptsImages,
                imageLimits: model.imageLimits,
                unsuitable: model.unsuitable ?? "effort variant of \(info.family)"
            )
        }
    }
}
