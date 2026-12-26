// @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import AskAI
internal import Contracts

extension RunSettings {
    /// Preserves a known positive model limit (`contextWindow` or `maxOutputTokens`) across same-model settings
    /// reloads whenever a transient cache miss or TTL expiry yields `nil`, while never leaking limits across a
    /// model or provider switch.
    @Proof(.realizes, .smt2("preservedModelLimit"))
    @Proof(.realizes, .tla("ModelLimitPersistence!StaleCachePreservesKnownWindow"))
    @Proof(.realizes, .tla("ModelLimitPersistence!NoPremature150kAmnesia"))
    @Spec(
        requires: [
            "fresh >= 0",
            "previous >= 0",
            "sameModel >= 0",
            "sameModel <= 1"
        ],
        ensures: [
            "implies(fresh > 0, result == fresh)",
            "implies(fresh == 0 && sameModel == 1, result == previous)",
            "implies(fresh == 0 && sameModel == 0, result == 0)"
        ]
    )
    static func preservedModelLimit(fresh: Int, previous: Int, sameModel: Int) -> Int {
        if fresh > 0 { return fresh }
        return sameModel == 1 ? previous : 0
    }

    /// Returns `self` with any missing (`nil`) `contextWindow` or `maxOutputTokens` preserved from `previous`
    /// when both describe the same provider, model, and connection.
    func preservingKnownLimits(from previous: RunSettings) -> RunSettings {
        let same =
            (model.provider == previous.model.provider && model.model == previous.model.model
                && model.connection?.id == previous.model.connection?.id) ? 1 : 0
        let window = Self.preservedModelLimit(
            fresh: model.contextWindow ?? 0,
            previous: previous.model.contextWindow ?? 0,
            sameModel: same
        )
        let output = Self.preservedModelLimit(
            fresh: model.maxOutputTokens ?? 0,
            previous: previous.model.maxOutputTokens ?? 0,
            sameModel: same
        )
        var copy = self
        copy.model.contextWindow = window > 0 ? window : nil
        copy.model.maxOutputTokens = output > 0 ? output : nil
        return copy
    }
}
