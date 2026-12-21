internal import TerminalKitStyle
internal import TerminalKitText

/// A summary block opened (roadmap 0176): its header, then the summary drawn as Markdown and dim, as reasoning is. The summary's rows say
/// they show lines 1 and on of the block's text, under its header at line 0, so a selection copies the summary as written.
/// Outbound `message` tool blocks also render their message text as Markdown when opened.
extension ScreenComposer {
    private struct SummaryPayload {
        let markdown: String
        let dim: Bool
        let trailingOutput: String?
    }

    static func summaryBlockLines(in transcript: Transcript, at index: Int, columns: Int, style: BlockStyle) -> [Line]?
    {
        guard !transcript.isFolded(index),
            case .tool(let name, let summary, let status, let output, let input) = transcript.items[index],
            let payload = summaryPayload(in: transcript, at: index, name: name, output: output, input: input)
        else { return nil }
        let width = Swift.max(1, columns - 2 * style.inset)
        let header = blockHeader(
            Transcript.Item.toolHeader(name: name, summary: summary, status: status, output: output, folded: false),
            metadata: blockMetadata(
                status: status,
                output: output,
                progress: transcript.progress[index],
                localizedDurations: style.localizedDurations,
                toolName: name
            ),
            block: index,
            width: width,
            inset: style.inset,
            style: toolStatusStyle(status)
        )
        let body = markdownLines(
            payload.markdown,
            in: transcript,
            at: index,
            columns: columns,
            style: style,
            paths: true
        )
        .map { shiftedSummaryRow($0, dim: payload.dim) }
        var rows = header + [Line(text: "", style: .default)] + body
        if let trailing = payload.trailingOutput {
            rows += outputSection(
                trailing,
                block: index,
                width: width,
                inset: style.inset,
                firstLine: 1 + TranscriptContent.hardLineCount(of: input),
                look: (nil, nil)
            )
        }
        for row in rows.indices { rows[row].foldBlock = index }
        return rows
    }

    private static func summaryPayload(
        in transcript: Transcript,
        at index: Int,
        name: String,
        output: String,
        input: String
    ) -> SummaryPayload? {
        let kind = TranscriptMessageBlocks.classifyBlock(
            isIncomingMessage: 0,
            isSummaryTool: transcript.summaryBlocks.contains(index) ? 1 : 0,
            isMessageTool: (name == "message" && !input.isEmpty) ? 1 : 0
        )
        switch kind {
            case 2:
                guard !output.isEmpty else { return nil }
                // A summary ask wrote is dim, as reasoning is; an aside or incoming message is at full brightness.
                return SummaryPayload(
                    markdown: output,
                    dim: !transcript.asideBlocks.contains(index),
                    trailingOutput: nil
                )
            case 3:
                let markdown = TranscriptMessageBlocks.outboundMessageMarkdown(from: input)
                guard !markdown.isEmpty else { return nil }
                return SummaryPayload(markdown: markdown, dim: false, trailingOutput: output.isEmpty ? nil : output)
            default:
                return nil
        }
    }

    private static func shiftedSummaryRow(_ row: Line, dim: Bool) -> Line {
        var row = row
        if dim {
            row.style.dim = true
            for accent in row.accents.indices { row.accents[accent].style.dim = true }
        }
        if var source = row.source {
            source.line += 1
            row.source = source
        }
        for segment in row.segments.indices { row.segments[segment].line += 1 }
        return row
    }
}
