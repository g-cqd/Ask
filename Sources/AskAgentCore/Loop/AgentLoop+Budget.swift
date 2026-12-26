internal import AskAI
internal import Contracts

extension AgentLoop {
    /// How many times in a row the window may fill and be compacted before the run stops: a compaction that cannot
    /// make room would otherwise repeat until the turn limit (diary 14).
    public static let fullWindowCompactionsBeforeGivingUp = 3

    /// The reply limit, compaction threshold and kept tail for the next request: the configured ones, narrowed to
    /// fit a window the server showed it has (``ContextBudget``'s rules). Never wider than configured.
    var budget: ContextBudget { Self.budget(for: settings, window: learnedWindow.window) }

    /// The budget for `settings` once the server showed a window of `window` tokens, or the configured one when none was shown.
    /// A threshold asked as a share is taken of that window (roadmap 0104).
    static func budget(for settings: AgentSettings, window: Int?) -> ContextBudget {
        let configured = ContextBudget(
            maximumTokens: settings.maximumTokens,
            compactAtTokens: settings.compactAtTokens,
            keepRecentBytes: settings.keepRecentBytes,
            toolOutputBytes: settings.toolOutputBytes
        )
        guard let window else { return configured }
        let fitted = ContextBudget(
            contextWindow: window,
            maxOutputTokens: settings.maximumTokens,
            requestedCompactAt: settings.compactAtShare.map { window * $0 / 100 } ?? settings.compactAtTokens
        )
        return ContextBudget(
            maximumTokens: Swift.min(configured.maximumTokens, fitted.maximumTokens),
            compactAtTokens: fitted.compactAtTokens,
            keepRecentBytes: Swift.min(configured.keepRecentBytes, fitted.keepRecentBytes),
            toolOutputBytes: [configured.toolOutputBytes, fitted.toolOutputBytes].compactMap(\.self).min()
        )
    }

    /// Records a discovered context window (such as from a deferred catalog lookup) on the shared loop state,
    /// so an active loop that started without a cached window immediately adopts the model's full compaction budget.
    @Proof(.realizes, .tla("ModelLimitPersistence!FreshCacheAlwaysFullBudget"))
    public func learnContextWindow(_ tokens: Int) {
        learnedWindow.learn(tokens)
    }

    /// The tokens a response's context held: its prompt, read from cache or not, plus its reply.
    static func contextTokens(of response: AssembledResponse) -> Int {
        let usage = response.usage
        return (usage.input ?? 0) + (usage.cacheRead ?? 0) + (usage.cacheCreation ?? 0) + (usage.output ?? 0)
    }
}
