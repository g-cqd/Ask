extension Transcript {
    /// Appends a delivered inter-run or inter-session message as an open, aside-colored Markdown block.
    mutating func addIncomingMessage(_ parsed: TranscriptMessageBlocks.ParsedMessage) {
        startTool(name: "message", summary: parsed.summary)
        let index = items.count - 1
        finishTool(.succeeded, output: parsed.body)
        summaryBlocks.insert(index)
        asideBlocks.insert(index)
    }

    /// Replaces the item at `index` (e.g. a promoted `.queued` message) with an open, aside-colored Markdown block.
    mutating func replaceWithIncomingMessage(at index: Int, _ parsed: TranscriptMessageBlocks.ParsedMessage) {
        let item = Item.tool(
            name: "message",
            summary: parsed.summary,
            status: .succeeded,
            output: keep(parsed.body, at: index)
        )
        replace(at: index, with: item)
        summaryBlocks.insert(index)
        asideBlocks.insert(index)
    }

    /// Routes `text` through the formal block-classification kernel: delivered inter-run/peer messages become
    /// dedicated open Markdown blocks; ordinary prompts stay `.user(text)`.
    mutating func addPromptOrMessage(_ text: String) {
        let parsed = TranscriptMessageBlocks.parseIncoming(text)
        let kind = TranscriptMessageBlocks.classifyBlock(
            isIncomingMessage: parsed == nil ? 0 : 1,
            isSummaryTool: 0,
            isMessageTool: 0
        )
        if kind == 1, let parsed {
            addIncomingMessage(parsed)
        } else {
            addUser(text)
        }
    }
}
