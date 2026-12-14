internal import AskAI
internal import AskAgentCore

/// Text window slicing and `ReadCache` unchanged-file deduplication for `ReadTool`.
extension ReadTool {
    func readTextWindow(
        text: String,
        bytes: [UInt8],
        canonicalPath: String,
        arguments: Arguments,
        in context: ToolContext
    ) -> ToolOutput {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        if let cache = context.readCache,
            cache.checkAndRecord(
                path: canonicalPath,
                offset: arguments.offset,
                limit: arguments.limit,
                bytes: bytes,
                lineCount: lines.count
            )
        {
            let rangeNote: String
            if arguments.offset != nil || arguments.limit != nil {
                let first = Self.clampedFirstLine(arguments.offset ?? 1)
                let last =
                    first <= lines.count
                    ? Self.clampedLastLine(
                        first: first,
                        limit: min(Self.clampedFirstLine(arguments.limit ?? lines.count), lines.count),
                        totalLines: lines.count
                    )
                    : lines.count
                rangeNote = "lines \(first)–\(last) of \(lines.count)"
            } else {
                rangeNote = "\(lines.count) lines, \(bytes.count) bytes"
            }
            return ToolOutput(
                "[\(arguments.path) is unchanged since your earlier read in this context (\(rangeNote)); reuse those lines.]"
            )
        }
        guard arguments.offset != nil || arguments.limit != nil else { return ToolOutput(text) }
        let first = Self.clampedFirstLine(arguments.offset ?? 1)
        guard first <= lines.count else {
            return .error("\(arguments.path) has \(lines.count) lines; offset \(first) is past the end.")
        }
        let requestedLimit = Self.clampedFirstLine(arguments.limit ?? lines.count)
        let last = Self.clampedLastLine(first: first, limit: min(requestedLimit, lines.count), totalLines: lines.count)
        return ToolOutput(
            lines[(first - 1) ..< last].joined(separator: "\n") + "\n[lines \(first)–\(last) of \(lines.count)]"
        )
    }
}
