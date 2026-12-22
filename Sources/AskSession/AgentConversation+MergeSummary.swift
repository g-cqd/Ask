internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import AskBasalt
internal import AskTUI

/// Merge-summary execution with optional local Basalt handoff (`basalt.threadSummaries`) and automatic fallback
/// when the primary/cloud summary model errors.
extension AgentConversation {
    func writeMergeSummary(
        for thread: ThreadTable.Thread,
        question: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async -> String {
        let name = thread.name
        let summaryTask = Task<String, Never> {
            await self.runMergeSummary(for: thread, question: question, update: update)
        }
        let handle = Task<Void, Never> {
            await withTaskCancellationHandler {
                _ = await summaryTask.value
            } onCancel: {
                summaryTask.cancel()
            }
        }
        threads.attachMergeTask(handle, to: name)
        defer { threads.clearMergeTask(handle, from: name) }
        return await summaryTask.value
    }

    private func runMergeSummary(
        for thread: ThreadTable.Thread,
        question: String,
        update: @escaping @Sendable (ConversationUpdate) -> Void
    ) async -> String {
        let name = thread.name
        guard let threadTree = thread.recorder?.tree else { return "" }
        let point = ThreadMerge(name: name, parent: thread.parent)
        let (configAddition, basalt) = current.withLock {
            ($0.settings.configuration.threads.value.summaryAddition, $0.settings.configuration.basalt.value)
        }
        let localModel = basalt.threadSummaries.flatMap {
            BasaltCatalog.resolve($0, in: basalt) != nil ? $0 : nil
        }
        let boundary = threads.isSubagent(name) ? nil : ThreadScope.summaryBoundary(task: thread.prompt)
        do {
            let loop = try await loopForThread(thread).withoutRetries()
            let added = [configAddition].compactMap { $0 } + (await loop.mergeInstructions(point))
            let addition = added.isEmpty ? nil : added.joined(separator: "\n\n")
            let instruction = AgentLoop.mergeInstruction(adding: addition, boundary: boundary)
            if let localModel,
                let localAnswer = await localMergeSummary(
                    question: question,
                    tree: threadTree,
                    instruction: instruction,
                    model: localModel,
                    basalt: basalt
                )
            {
                return await loop.mergedSummary(point, localAnswer)
            }
            let written = try await loop.aside(question, over: threadTree, instruction: instruction)
            usage.withLock { $0.addBeside(written.usage) }
            update(.status(usage.withLock { $0.compact }))
            return await loop.mergedSummary(point, written.answer)
        } catch {
            if let localModel,
                let localAnswer = await localMergeSummary(
                    question: question,
                    tree: threadTree,
                    instruction: AgentLoop.mergeInstruction(adding: configAddition, boundary: boundary),
                    model: localModel,
                    basalt: basalt
                )
            {
                return localAnswer
            }
            let notice = "\(name) could not write its summary: \(error). Closed with its last reply instead."
            update(.thread(id: name, .notice(notice, isError: true)))
            return ""
        }
    }

    private func localMergeSummary(
        question: String,
        tree: SessionTree,
        instruction: String,
        model: String,
        basalt: BasaltSection
    ) async -> String? {
        guard let tools = try? ToolRegistry([]) else { return nil }
        let localLoop = AgentLoop(
            provider: BasaltProvider(section: basalt),
            tools: tools,
            settings: AgentSettings(model: model, maximumTokens: 512, systemPrompt: [], maximumTurns: 1),
            context: ToolContext(workingDirectory: source.workspace),
            retry: RetryPolicy(maximumAttempts: 1, baseDelay: .zero, maximumDelay: .zero, maximumRequestedDelay: .zero)
        )
        guard let written = try? await localLoop.aside(question, over: tree, instruction: instruction),
            !written.answer.allSatisfy(\.isWhitespace)
        else { return nil }
        return written.answer
    }
}
