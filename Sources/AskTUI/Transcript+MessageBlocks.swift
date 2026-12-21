// @dl:disable all -- pure @Spec formal contract header and kernel share macro attribute syntax by design
internal import Contracts
internal import Foundation

/// Parses and classifies delivered inter-run and inter-session message blocks (`[message from ...]\n<body>`) so every
/// incoming message from a thread, subagent, parent, child, main, or external peer session renders as a dedicated
/// aside-colored Markdown block (never as a raw `.user` prompt), and outbound `message` tool blocks render Markdown.
enum TranscriptMessageBlocks {
    struct ParsedMessage: Sendable, Equatable {
        /// Compact sender summary for the block header, e.g. `from thread-1` or `from @a56a9eca ("audit")`.
        let summary: String
        /// Clean message body (Markdown rendered when `ui.markdown` is enabled).
        let body: String
    }

    private static let opening = "[message from "

    /// Formally verified block classification kernel:
    /// - `0`: plain user prompt / standard tool block
    /// - `1`: incoming inter-run or external peer message block (open aside-colored Markdown block)
    /// - `2`: summary block (compaction / merged thread: dim Markdown when opened)
    /// - `3`: outbound `message` tool block (renders message text as Markdown when opened)
    @Proof(.realizes, .smt2("classifyBlock"))
    @Spec(
        requires: [
            "isIncomingMessage >= 0", "isIncomingMessage <= 1",
            "isSummaryTool >= 0", "isSummaryTool <= 1",
            "isMessageTool >= 0", "isMessageTool <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 3",
            "implies(isIncomingMessage == 1, result == 1)",
            "implies(isIncomingMessage == 0 && isSummaryTool == 1, result == 2)",
            "implies(isIncomingMessage == 0 && isSummaryTool == 0 && isMessageTool == 1, result == 3)",
            "implies(isIncomingMessage == 0 && isSummaryTool == 0 && isMessageTool == 0, result == 0)"
        ]
    )
    @inline(never)
    static func classifyBlock(
        isIncomingMessage: Int,
        isSummaryTool: Int,
        isMessageTool: Int
    ) -> Int {
        if isIncomingMessage == 1 { return 1 }
        if isSummaryTool == 1 { return 2 }
        if isMessageTool == 1 { return 3 }
        return 0
    }
    // @dl:enable all

    /// Parses a delivered `[message from ...]\n<body>` wire payload into its compact header summary and clean body,
    /// or returns `nil` when `text` is not a delivered inter-run/peer message.
    static func parseIncoming(_ text: String) -> ParsedMessage? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(opening), let newline = trimmed.firstIndex(of: "\n") else { return nil }
        let headerLine = trimmed[..<newline]
        guard headerLine.hasSuffix("]") else { return nil }
        let inner = headerLine.dropFirst(opening.count).dropLast()
        let sender = compactSender(from: inner)
        guard !sender.isEmpty else { return nil }
        let body = String(trimmed[trimmed.index(after: newline)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return ParsedMessage(summary: "from \(sender)", body: body.isEmpty ? "(empty)" : body)
    }

    /// Extracts the clean sender label before `, started with `, `: `, or ` in `.
    private static func compactSender(from header: Substring) -> String {
        var span = header
        if span.hasPrefix("external session ") {
            span = span.dropFirst("external session ".count)
        } else if span.hasPrefix("the person via session ") {
            span = span.dropFirst("the person via session ".count)
        }
        var cut = span.endIndex
        for delimiter in [", started with ", ": ", " in "] {
            if let range = span.range(of: delimiter), range.lowerBound < cut {
                cut = range.lowerBound
            }
        }
        return String(span[..<cut]).trimmingCharacters(in: .whitespaces)
    }

    /// Extracts the clean Markdown body from an outbound `message` tool block's formatted `ToolProse` input
    /// (`To: ...\nText:\n  ...` or `To: ...\nText: ...`), or returns `input` unchanged if already plain.
    static func outboundMessageMarkdown(from input: String) -> String {
        let lines = input.split(separator: "\n", omittingEmptySubsequences: false)
        guard let textIndex = lines.firstIndex(where: { $0.hasPrefix("Text:") }) else { return input }
        let first = lines[textIndex].dropFirst("Text:".count).trimmingCharacters(in: .whitespaces)
        var bodyLines: [String] = first.isEmpty ? [] : [first]
        for line in lines[(textIndex + 1)...] {
            if line.hasPrefix("  ") {
                bodyLines.append(String(line.dropFirst(2)))
            } else {
                bodyLines.append(String(line))
            }
        }
        let joined = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return joined.isEmpty ? input : joined
    }
}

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
