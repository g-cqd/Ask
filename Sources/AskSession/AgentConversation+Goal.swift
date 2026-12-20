internal import AemiRuntime
internal import AemiSearch
internal import AskAI
internal import AskAgentCore
internal import AskBasalt
internal import AskTUI
internal import Foundation
internal import Synchronization

/// `/goal` (roadmap 0227): the conversation's goal, its judge on the provider's cheap model, and the person asked at a bound.
extension AgentConversation {
    /// How long the person has to say whether a goal goes on past its bound.
    static let goalBoundWait: Duration = .seconds(120)
    /// The most of the run the judge reads, from its end.
    static let goalRecentCharacters = 16_000

    /// `/goal CONDITION` sets the goal and sends it as the next message; `/goal` shows it; `/goal clear` drops it.
    func goalCommand(_ arguments: String, update: @escaping @Sendable (ConversationUpdate) -> Void) {
        let condition = arguments.trimmingCharacters(in: .whitespacesAndNewlines)
        switch condition {
            case "": update(.notice(Self.describe(goal.goal), isError: false))
            case "clear", "off", "stop":
                let ended = goal.end(.cleared)
                update(.notice(ended.map { "Goal cleared: \($0.condition)" } ?? "No goal is set.", isError: false))
            default:
                goal.set(condition)
                update(
                    .notice(
                        "Goal set: \(condition)\nJudged when each run ends; /goal shows it, /goal clear drops it.",
                        isError: false
                    )
                )
                // Sent once this command's run has ended, so it starts a turn rather than waiting in the editor.
                let directive =
                    "Goal: \(condition)\n\nWork toward it until it holds. When you believe it does, show the evidence in this "
                    + "conversation (run the check that proves it): a separate judge reads what you show."
                Task {
                    try? await Task.sleep(for: .milliseconds(50))
                    update(.submitPrompt(directive))
                }
        }
    }

    /// The goal's hook for `settings`' loop.
    func goalHook(_ settings: RunSettings) -> GoalHook {
        GoalHook(
            state: goal,
            judge: { [weak self] question in await self?.judgeGoal(question, settings: settings) },
            recent: { [weak self] in self?.recentForJudge() ?? "" },
            atBound: { [weak self] bound in await self?.goesOnPastBound(bound) ?? false },
            notice: { [weak self] text in self?.approvals.withLock { $0.ask }?(.notice(text, isError: false)) }
        )
    }

    /// One request to `basalt.goalJudge` when configured locally (with JSON Schema constrained decoding), else the
    /// provider's cheap model (the session's model when it lists none).
    private func judgeGoal(_ question: String, settings: RunSettings) async -> String? {
        let basalt = settings.configuration.basalt.value
        if let localModel = basalt.goalJudge, BasaltCatalog.resolve(localModel, in: basalt) != nil {
            let reply = await OneShotReply.text(
                question,
                by: BasaltProvider(section: basalt, jsonSchema: Self.goalJudgeSchema),
                model: localModel,
                maxTokens: 400,
                within: .seconds(30)
            )
            if let reply, !reply.allSatisfy(\.isWhitespace) { return reply }
        }
        let provider = settings.model.connection?.name ?? settings.model.providerName
        let listed = await ModelChoices.listed(provider: provider, environment: LaunchEnvironment.values)
        var model = settings.model
        if let cheap = ModelResolution.cheapModel(in: listed),
            let found = try? await self.settings(forModel: provider + "/" + cheap)
        {
            model = found.model
        }
        return await OneShotReply.text(
            question,
            by: makeProvider(model, transport: AemiHTTPTransport.shared, basalt: basalt),
            model: model.model,
            maxTokens: 400,
            within: .seconds(60)
        )
    }

    /// JSON Schema for Basalt's grammar-constrained local `/goal` evaluation.
    private static let goalJudgeSchema =
        #"{"type":"object","properties":{"met":{"type":"boolean"},"impossible":{"type":"boolean"},"reason":{"type":"string"}},"required":["met","reason"]}"#

    /// The session's recent entries as text, oldest first, the most recent kept whole up to ``goalRecentCharacters``.
    private func recentForJudge() -> String {
        guard let entries = session.withLock({ $0?.tree.entries }) else { return "" }
        var kept: [String] = []
        var size = 0
        for entry in entries.reversed() {
            for document in SessionSearchDocuments.documents(of: entry, time: 0).reversed() {
                let text =
                    document.text.count > 1_500 ? String(document.text.prefix(1_500)) + " [clipped]" : document.text
                let line = (document.fields["kind"] ?? "") + ": " + text
                guard size + line.count <= Self.goalRecentCharacters else {
                    return kept.reversed().joined(separator: "\n\n")
                }
                kept.append(line)
                size += line.count
            }
        }
        return kept.reversed().joined(separator: "\n\n")
    }

    /// Asks the person whether the goal goes on past `bound`; no answer within ``goalBoundWait`` is a no.
    private func goesOnPastBound(_ bound: String) async -> Bool {
        let question = PersonQuestion(
            question: "The goal reached its bound (\(bound)) without being met. Keep going for as much again?",
            header: "Goal",
            choices: [.init(label: "Keep going"), .init(label: "Stop the goal")],
            note: .none
        )
        let answer = try? await withTimeLimit(Self.goalBoundWait) { [weak self] in await self?.askPerson([question]) }
        return answer?.first?.chosen == [0]
    }

    static func describe(_ goal: GoalState.Goal?) -> String {
        guard let goal else { return "No goal is set. /goal CONDITION sets one." }
        let minutes = Int((ContinuousClock.now - goal.started).components.seconds / 60)
        let state: String =
            switch goal.outcome {
                case nil: "active"
                case .met: "met"
                case .impossible(let why): "judged impossible: \(why)"
                case .stoppedAtBound: "stopped at its bound"
                case .cleared: "cleared"
            }
        let progress =
            goal.maxTurns.map { "\(goal.turns) of \($0) turns judged" } ?? "\(goal.turns) turns judged"
        return "Goal (\(state)): \(goal.condition)\n\(progress), \(minutes) min"
            + (goal.lastReason.map { "\nLast: \($0)" } ?? "")
    }
}
