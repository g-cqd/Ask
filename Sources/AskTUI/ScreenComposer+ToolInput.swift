internal import TerminalKitStyle
internal import TerminalKitText

extension ScreenComposer {
    static func toolStatusStyle(_ status: Transcript.ToolStatus) -> Style {
        switch status {
            case .running: Style(dim: true)
            case .succeeded: Style(fg: .indexed(2), dim: true)
            case .failed: Style(fg: .indexed(1))
            case .interrupted: Style(fg: .indexed(208))
        }
    }

    /// The whole input in the default colour, then the output dimmed, a blank row before each and no labels (roadmap 0078).
    static func toolInputLines(
        item: Transcript.Item,
        input: String,
        block: Int,
        columns: Int,
        style: BlockStyle,
        context: ToolContext
    ) -> [Line] {
        guard case .tool(let name, let summary, let status, let output, _) = item else { return [] }
        let shownOutput = context.output ?? output
        let progress = context.progress
        let inset = style.inset
        let width = Swift.max(1, columns - 2 * inset)
        let look = toolStatusStyle(status)
        return blockHeader(
            Transcript.Item.toolHeader(name: name, summary: summary, status: status, output: output, folded: false),
            metadata: blockMetadata(
                status: status,
                output: output,
                progress: progress,
                localizedDurations: style.localizedDurations,
                toolName: name,
                toolSummary: summary,
                replacements: context.replacements
            ),
            block: block,
            width: width,
            inset: inset,
            style: look
        )
            + [Line(text: "", style: .default)]
            + body(
                of: input,
                block: block,
                width: width,
                inset: inset,
                style: .default,
                code: context.code?.part == .input ? context.code : nil,
                diff: name == "edit" ? DiffLook(theme: style.theme) : nil
            )
            + outputSection(
                shownOutput,
                block: block,
                width: width,
                inset: inset,
                firstLine: 1 + TranscriptContent.hardLineCount(of: input),
                look: outputLook(context.code, style: style)
            )
    }

    /// A tool block's dimmed output section: a blank row and the body lines, or empty when there is no output.
    static func outputSection(
        _ text: String,
        block: Int,
        width: Int,
        inset: Int,
        firstLine: Int,
        look: (code: FileCode?, diff: DiffLook?)
    ) -> [Line] {
        guard !text.isEmpty else { return [] }
        return [Line(text: "", style: .default)]
            + body(
                of: text,
                block: block,
                width: width,
                inset: inset,
                style: Style(dim: true),
                firstLine: firstLine,
                code: look.code,
                diff: look.diff
            )
    }
}
