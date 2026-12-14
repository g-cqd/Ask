internal import AskAI
internal import AskTUI
internal import Contracts

/// A model several accounts of one subscription serve is one row of `/model` (roadmap 0092) when every account serves it with the
/// same context window and thinking capabilities; when accounts differ in thinking modes or context window, each account is shown
/// directly so the person never picks an effort the other account cannot support.
// @dl:disable near-clone -- independent @Spec formal contract whose macro attribute list resembles other integer @Spec declarations
extension ModelChoices {
    private struct AccountCatalogContext {
        let models: [String: [String: CatalogModel]]
        let current: ResolvedModel
        let currentName: String
        let environment: [String: String]
    }
    /// Decides whether two accounts offering the same model ID may collapse into one folded `/model` row (`1`)
    /// or must stay separate top-level rows (`0`) because their thinking/context capabilities differ.
    @Proof(.realizes, .smt2("canFoldSameRootOffers"))
    @Spec(
        requires: [
            "accountCount >= 1",
            "sameThinking >= 0", "sameThinking <= 1",
            "sameWindow >= 0", "sameWindow <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 1",
            "implies(accountCount == 1, result == 0)",
            "implies(sameThinking == 0, result == 0)",
            "implies(sameWindow == 0, result == 0)",
            "implies(accountCount > 1 && sameThinking == 1 && sameWindow == 1, result == 1)"
        ]
    )
    static func canFoldSameRootOffers(
        accountCount: Int,
        sameThinking: Int,
        sameWindow: Int
    ) -> Int {
        accountCount > 1 && sameThinking == 1 && sameWindow == 1 ? 1 : 0
    }

    // @dl:enable near-clone

    static func thinkingCapabilityFact(for model: CatalogModel) -> String? {
        let base = AgyRequestEncoder.familyBase(of: model.id)
        if base != model.id {
            let suffix = String(model.id.dropFirst(base.count + 1))
            return suffix == "none" ? "no thinking (pinned off)" : "pinned \(suffix) effort"
        }
        if !model.reasoningLevels.isEmpty { return "effort " + model.reasoningLevels.joined(separator: " ") }
        if model.thinkingModes.contains(.adaptive) { return "adaptive thinking" }
        if model.thinkingModes.contains(.enabled) || model.supportsThinking == true {
            return model.thinkingModes.contains(.disabled) ? "thinking on/off" : "thinking on"
        }
        return model.supportsThinking == false ? "no thinking" : nil
    }

    /// The rows of `groups`, each offered model looked up in `models` by account and id.
    static func rows(
        _ groups: [ModelOfferGroup],
        models: [String: [String: CatalogModel]],
        current: ResolvedModel,
        currentName: String,
        environment: [String: String]
    ) -> [ChoiceRow] {
        let context = AccountCatalogContext(
            models: models,
            current: current,
            currentName: currentName,
            environment: environment
        )
        return groups.flatMap { groupRows($0, context: context) }
    }

    private static func groupRows(_ group: ModelOfferGroup, context: AccountCatalogContext) -> [ChoiceRow] {
        let first = group.accounts[0]
        guard let model = context.models[first]?[group.model] else { return [] }
        let entries = group.accounts.compactMap { context.models[$0]?[group.model] }
        let baseThinking = thinkingCapabilityFact(for: model)
        let sameThinking = entries.allSatisfy { thinkingCapabilityFact(for: $0) == baseThinking } ? 1 : 0
        let sameWindow = entries.allSatisfy { $0.contextWindow == model.contextWindow } ? 1 : 0
        let foldable = canFoldSameRootOffers(
            accountCount: group.accounts.count,
            sameThinking: sameThinking,
            sameWindow: sameWindow
        )
        guard foldable == 1, let kind = group.kind else {
            return group.accounts.compactMap { account in
                context.models[account]?[group.model]
                    .map {
                        offer($0, provider: account, current: context.current, currentName: context.currentName)
                    }
            }
        }
        return foldedAccountRows(group, kind: kind, model: model, baseThinking: baseThinking, context: context)
    }

    private static func foldedAccountRows(
        _ group: ModelOfferGroup,
        kind: ConnectionKind,
        model: CatalogModel,
        baseThinking: String?,
        context: AccountCatalogContext
    ) -> [ChoiceRow] {
        let isCurrent = group.accounts.contains(context.currentName) && group.model == context.current.model
        let reveal = group.model + " "
        let accounts = group.accounts.joined(separator: " · ")
        let capabilitySuffix = [
            model.contextWindow.map { $0 >= 1000 ? "\($0 / 1000)k ctx" : "\($0) ctx" },
            baseThinking
        ]
        .compactMap(\.self).joined(separator: " · ")
        let prefix = capabilitySuffix.isEmpty ? "" : capabilitySuffix + " · "
        var rows: [ChoiceRow] = []
        if let chosen = ModelAccounts.memory(environment: context.environment).account(for: group.model, kind: kind),
            group.accounts.contains(chosen)
        {
            rows.append(
                ChoiceRow(
                    label: group.model,
                    detail: "\(prefix)\(chosen), of \(accounts) · a space after the model for another",
                    arguments: "\(chosen) \(group.model)",
                    isCurrent: isCurrent
                )
            )
        } else {
            rows.append(
                ChoiceRow(
                    label: group.model,
                    detail: "\(prefix)\(accounts) · choose the account next",
                    arguments: group.model,
                    isCurrent: isCurrent,
                    completes: true
                )
            )
        }
        for account in group.accounts {
            guard let entry = context.models[account]?[group.model] else { continue }
            let row = offer(entry, provider: account, current: context.current, currentName: context.currentName)
            rows.append(
                ChoiceRow(
                    label: "\(group.model) · \(account)",
                    detail: row.detail,
                    arguments: row.arguments,
                    isCurrent: row.isCurrent,
                    revealedBy: reveal
                )
            )
        }
        return rows
    }
}
