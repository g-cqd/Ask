internal import TerminalKitStyle
internal import TerminalKitText

/// A tool block's header fills its row (roadmap 0080), and a command block opens in place: the command's first line stays where it was and the
/// rest of it continues below, so the command is never shown twice.
extension ScreenComposer {
    /// What a tool block's header shows on its right: its status, duration, size and replacements.
    private static func toolMetadata(
        name: String,
        summary: String,
        status: Transcript.ToolStatus,
        output: String,
        style: BlockStyle,
        context: ToolContext
    ) -> String {
        blockMetadata(
            status: status,
            output: output,
            progress: context.progress,
            localizedDurations: style.localizedDurations,
            toolName: name,
            toolSummary: summary,
            replacements: context.replacements
        )
    }

    private static func foldedToolRow(
        item: Transcript.Item,
        metadata: String,
        block: Int,
        width: Int,
        inset: Int,
        context: ToolContext
    ) -> [Line] {
        guard case .tool(let name, let summary, let status, let output, let input) = item else { return [] }
        let fullMeta = pictureSummary(context.images).map { $0 + " · " + metadata } ?? metadata
        let header =
            context.command
            ? Transcript.Item.commandHeader(name: name, parameters: summary, command: input, folded: true)
            : Transcript.Item.toolHeader(name: name, summary: summary, status: status, output: output, folded: true)
        return oneRowHeader(
            header,
            metadata: fullMeta,
            block: block,
            width: width,
            inset: inset,
            style: toolStatusStyle(status)
        )
    }

    /// A tool block's rows: folded, its one-row header; open, a command block, or a tool's header, its input and its output.
    static func toolContentLines(
        _ item: Transcript.Item,
        folded: Bool,
        block: Int,
        columns: Int,
        style: BlockStyle,
        context: ToolContext
    ) -> [Line] {
        guard case .tool(let name, let summary, let status, let output, let input) = item else { return [] }
        // What the body shows: the output with its middle folded away (roadmap 0078); the header counts all of it.
        let shownOutput = context.output ?? output
        let inset = style.inset
        let width = Swift.max(1, columns - 2 * inset)
        let metadata = toolMetadata(
            name: name,
            summary: summary,
            status: status,
            output: output,
            style: style,
            context: context
        )
        if folded {
            return foldedToolRow(
                item: item,
                metadata: metadata,
                block: block,
                width: width,
                inset: inset,
                context: context
            )
        }
        if context.command {
            return commandLines(
                item,
                block: block,
                width: width,
                inset: inset,
                style: style,
                context: (context.progress, context.toolInput, shownOutput),
                look: outputLook(context.code, style: style),
                highlight: context.highlight
            )
        }
        if !input.isEmpty {
            return toolInputLines(
                item: item,
                input: context.toolInput?.text ?? ShownToolInput(input, isFolded: { _ in true }).text,
                block: block,
                columns: columns,
                style: style,
                context: context
            )
        }
        let header = Transcript.Item.toolHeader(
            name: name,
            summary: summary,
            status: status,
            output: output,
            folded: false
        )
        return openBlock(
            header,
            metadata: metadata,
            item: item.showing(shownOutput),
            block: block,
            width: width,
            inset: inset,
            output: outputLook(context.code, style: style)
        )
    }

    /// An open command block: its header row starts the command, the command's other rows follow it, then the output.
    static func commandLines(
        _ item: Transcript.Item,
        block: Int,
        width: Int,
        inset: Int,
        style: BlockStyle,
        context: (progress: BlockProgress?, toolInput: ShownToolInput?, output: String),
        look: (code: FileCode?, diff: DiffLook?) = (nil, nil),
        highlight: Bool = true
    ) -> [Line] {
        guard case .tool(let name, let parameters, let status, let output, let input) = item else { return [] }
        let shownCommand = context.toolInput?.text ?? input
        let header = Transcript.Item.commandHeader(
            name: name,
            parameters: parameters,
            command: shownCommand,
            folded: false
        )
        let metadata = blockMetadata(
            status: status,
            output: output,
            progress: context.progress,
            localizedDurations: style.localizedDurations,
            toolName: name
        )
        let leadText = Transcript.Item.commandHeader(name: name, parameters: parameters, command: "", folded: false)
        let commandLines = TranscriptContent.hardLineCount(of: header)
        let built = openBlock(
            header,
            metadata: metadata,
            item: item.showing(context.output),
            block: block,
            width: width,
            inset: inset,
            output: look
        )
        guard highlight, !shownCommand.isEmpty else {
            return built.map { brightened($0, block: block, lead: leadText.count, commandLines: commandLines) }
        }
        var accents = CommandAccents(command: shownCommand, lead: leadText)
        return built.map { accents.applying(to: $0, block: block, commandLines: commandLines) }
    }

    /// Open, the command is the block's subject, so it is drawn at full brightness, not in the dim of the lead and the status. Only the
    /// rows of the command change: the header row from the end of the lead to the end of the command, and every row that continues it.
    private static func brightened(_ line: Line, block: Int, lead: Int, commandLines: Int) -> Line {
        guard let source = line.source, source.block == block, source.line < commandLines
        else { return line }
        var line = line
        guard source.line == 0, source.offset < lead else {
            line.style = commandStyle
            return line
        }
        let shown = source.text.dropFirst(lead - source.offset)
        let start = source.col + UnicodeWidth.displayWidth(of: String(source.text.prefix(lead - source.offset)))
        let end = start + UnicodeWidth.displayWidth(of: String(shown))
        if end > start { line.accents.append(Accent(columns: start ..< end, style: commandStyle)) }
        return line
    }

    /// The style of an open command: the terminal's own foreground, not dimmed.
    static let commandStyle = Style()

    /// An open tool block: its header, then a blank row and its output, dimmed, counted from the line after the header's last.
    private static func openBlock(
        _ header: String,
        metadata: String,
        item: Transcript.Item,
        block: Int,
        width: Int,
        inset: Int,
        output: (code: FileCode?, diff: DiffLook?) = (nil, nil)
    ) -> [Line] {
        guard case .tool(_, _, let status, let shownOutput, _) = item else { return [] }
        let lines = blockHeader(
            header,
            metadata: metadata,
            block: block,
            width: width,
            inset: inset,
            style: toolStatusStyle(status)
        )
        return lines
            + outputSection(
                shownOutput,
                block: block,
                width: width,
                inset: inset,
                firstLine: TranscriptContent.hardLineCount(of: header),
                look: output
            )
    }

    /// What colours a tool's output: its file's or recognised language, and a unified diff's row tints (roadmap 0152).
    static func outputLook(_ code: FileCode?, style: BlockStyle) -> (code: FileCode?, diff: DiffLook?) {
        guard let code, code.part == .output else { return (nil, nil) }
        return (code, code.diff == .unified ? DiffLook(theme: style.theme, format: .unified) : nil)
    }

    /// Whether the item is one of the kinds set apart by a blank row from a neighbour of the same sort.
    static func isSpaced(_ item: Transcript.Item) -> Bool {
        switch item {
            case .user, .tool: true
            case .notice(_, let isError): !isError
            default: false
        }
    }
}
