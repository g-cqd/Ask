internal import TerminalKitStyle
internal import TerminalKitText

extension ScreenComposer {
    /// Cells between the header text and the status that trails it.
    static let headerGap = 4

    /// A header that is one row whatever its length: the text takes the row up to the gap before `metadata`, and text wider than that is cut
    /// with `…`, counted in display cells. A selection takes the text that is shown, not the ellipsis.
    static func oneRowHeader(
        _ text: String,
        metadata: String,
        block: Int,
        width: Int,
        inset: Int,
        style: Style
    ) -> [Line] {
        var flat = text
        if flat.utf8.contains(where: { $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
            flat = flat.replacing("\r\n", with: " ").replacing("\r", with: " ").replacing("\n", with: " ")
                .replacing("\t", with: "    ")
        }
        let status = ColumnSlicer.split(metadata, columns: 0 ..< width).selected
        let statusCells = UnicodeWidth.displayWidth(of: status)
        let available = Swift.max(0, width - statusCells - (status.isEmpty ? 0 : headerGap))
        let (shown, mark, cells) = ellipsized(flat, cells: available)
        let gap = String(repeating: " ", count: Swift.max(0, width - cells - statusCells))
        return [
            Line(
                text: String(repeating: " ", count: inset) + shown + mark + gap + status,
                style: style,
                source: Source(block: block, line: 0, offset: 0, col: inset, text: shown)
            )
        ]
    }

    /// Only row zero reserves the right-hand status. Selection sources describe content, never the status or its gap.
    static func blockHeader(
        _ text: String,
        metadata: String,
        block: Int,
        width: Int,
        inset: Int,
        style: Style
    ) -> [Line] {
        let hardLines = TranscriptContent.hardLines(of: text)
        let text = hardLines[0]
        let available = Swift.max(0, width - UnicodeWidth.displayWidth(of: metadata) - headerGap)
        var prefix = ""
        var cells = 0
        for character in text {
            let next = UnicodeWidth.displayWidth(of: String(character))
            guard cells + next <= available else { break }
            prefix.append(character)
            cells += next
        }
        let suffix = String(text.dropFirst(prefix.count))
        let margin = String(repeating: " ", count: inset)
        let status = ColumnSlicer.split(metadata, columns: 0 ..< width).selected
        let gap = String(repeating: " ", count: Swift.max(0, width - cells - UnicodeWidth.displayWidth(of: status)))
        var result = [
            Line(
                text: margin + prefix + gap + status,
                style: style,
                source: Source(block: block, line: 0, offset: 0, col: inset, text: prefix)
            )
        ]
        if !suffix.isEmpty {
            result += TextWrap.rows(suffix, width: width)
                .map { row in
                    Line(
                        text: margin + row.text,
                        style: style,
                        source: Source(
                            block: block,
                            line: 0,
                            offset: prefix.count + row.offset,
                            col: inset,
                            text: row.text
                        )
                    )
                }
        }
        if hardLines.count > 1 {
            // @dl:accept -- continuation rows and tool body rows use the same source coordinates but different header layout
            result += TextWrap.rows(hardLines.dropFirst().joined(separator: "\n"), width: width)
                .map { row in
                    Line(
                        text: margin + row.text,
                        style: style,
                        source: Source(block: block, line: row.line + 1, offset: row.offset, col: inset, text: row.text)
                    )
                }
        }
        return result
    }

    static func blockMetadata(
        status: Transcript.ToolStatus,
        output: String,
        progress: BlockProgress?,
        localizedDurations: Bool = true,
        lineCount: Int? = nil,
        toolName: String? = nil,
        toolSummary: String? = nil,
        replacements: Int? = nil
    ) -> String {
        var parts: [String] = []
        if case .running = status, let note = progress?.note { parts.append(note) }
        if let duration = progress?.duration(localized: localizedDurations) { parts.append(duration) }
        // Write and edit answer in one sentence; a sliced `read` whose header already says `lines X–Y of Z` needs no second line count.
        let headerStatesLineRange =
            toolName == "read"
            && (toolSummary?.hasPrefix("lines ") == true || toolSummary?.hasPrefix("line ") == true)
        let suppressCount = toolName == "write" || toolName == "edit" || headerStatesLineRange
        let count =
            suppressCount
            ? 0
            : (lineCount ?? (output.isEmpty ? 0 : TranscriptContent.hardLineCount(of: output)))
        if count > 0 {
            parts.append("\(count) \(count == 1 ? "line" : "lines")")
        }
        // What an edit did, as its tool reported it (roadmap 0078), where a read counts what it returned.
        if let replacements { parts.append("\(replacements) \(replacements == 1 ? "replacement" : "replacements")") }
        switch status {
            case .running: parts.append(progress?.indicator ?? "|")
            case .succeeded: parts.append("✓")
            case .failed(let reason):
                // The tool's strict exit marker is not prose; other errors stay in its output, not the status column.
                let code =
                    reason.hasPrefix("[exit ") && reason.hasSuffix("]") ? Int(reason.dropFirst(6).dropLast()) : nil
                parts.append(code.map { "[\($0)] ✗" } ?? "✗")
            case .interrupted: parts.append("[interrupted] ⊘")
        }
        return parts.joined(separator: " · ")
    }
}
