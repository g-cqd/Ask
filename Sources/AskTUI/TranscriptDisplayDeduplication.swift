// @dl:disable all -- pure @Spec formal contract header and kernel share macro attribute syntax by design
internal import Contracts
internal import Foundation

/// Strips trailing tool-output confirmation lines that merely repeat what the block's header or diff/content already
/// displays, while keeping `ToolOutput` for the model, `FileCode` syntax highlighting, and failure messages untouched.
enum TranscriptDisplayDeduplication {
    struct SanitizedOutput: Sendable, Equatable {
        let output: String
        let updatedSummary: String?
    }

    @Proof(.realizes, .smt2("shouldSuppressRedundantFooter"))
    @Spec(
        requires: [
            "headerShowsInfo >= 0", "headerShowsInfo <= 1",
            "footerDuplicatesHeader >= 0", "footerDuplicatesHeader <= 1",
            "isError >= 0", "isError <= 1"
        ],
        ensures: [
            "result >= 0",
            "result <= 1",
            "implies(isError == 1, result == 0)",
            "implies(headerShowsInfo == 0, result == 0)",
            "implies(footerDuplicatesHeader == 0, result == 0)",
            "implies(isError == 0 && headerShowsInfo == 1 && footerDuplicatesHeader == 1, result == 1)"
        ]
    )
    @inline(never)
    static func shouldSuppressRedundantFooter(
        headerShowsInfo: Int,
        footerDuplicatesHeader: Int,
        isError: Int
    ) -> Int {
        if isError == 1 || headerShowsInfo == 0 || footerDuplicatesHeader == 0 { return 0 }
        return 1
    }
    // @dl:enable all

    /// Cleans `keptOutput` for display inside `Transcript.finishTool` / `Transcript.updateJob`.
    static func sanitize(
        toolName: String,
        summary: String,
        status: Transcript.ToolStatus,
        input: String,
        keptOutput: String
    ) -> SanitizedOutput {
        if toolName == "bash" || toolName == "!" {
            return SanitizedOutput(
                output: stripRedundantExitFooter(from: keptOutput, status: status),
                updatedSummary: nil
            )
        }
        let isError = status == .succeeded ? 0 : 1
        if toolName == "read" {
            let (lastLine, beforeLast) = splitLastLine(of: keptOutput)
            let isRangeFooter = (lastLine.hasPrefix("[lines ") && lastLine.hasSuffix("]")) ? 1 : 0
            guard
                shouldSuppressRedundantFooter(
                    headerShowsInfo: 1,
                    footerDuplicatesHeader: isRangeFooter,
                    isError: isError
                ) == 1
            else {
                return SanitizedOutput(output: keptOutput, updatedSummary: nil)
            }
            let rangeNote = String(lastLine.dropFirst().dropLast())
            return SanitizedOutput(output: beforeLast, updatedSummary: promoteReadRange(rangeNote, into: summary))
        }
        if toolName == "write" || toolName == "edit" {
            let hasShownContent = input.isEmpty ? 0 : 1
            let isAck = isSingleLineWriteOrEditConfirmation(keptOutput, toolName: toolName) ? 1 : 0
            if shouldSuppressRedundantFooter(
                headerShowsInfo: hasShownContent,
                footerDuplicatesHeader: isAck,
                isError: isError
            ) == 1 {
                return SanitizedOutput(output: "", updatedSummary: nil)
            }
        }
        return SanitizedOutput(output: keptOutput, updatedSummary: nil)
    }

    /// Strips a leading heading or sentence of a merged thread summary when it repeats the block header's prompt or title.
    static func stripLeadingThreadMergeEcho(summary: String, threadName: String, prompt: String) -> String {
        let trimmed = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let firstBreak = trimmed.firstIndex(of: "\n") else { return summary }
        let firstLine = trimmed[..<firstBreak].trimmingCharacters(in: CharacterSet(charactersIn: "#* _:\t"))
        let normFirst = firstLine.lowercased()
        let normPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normName = threadName.lowercased()
        guard !normFirst.isEmpty,
            normFirst == normPrompt
                || normFirst == normName
                || normFirst == "\(normName) summary"
                || normFirst == "summary of \(normName)"
        else { return summary }
        return String(trimmed[trimmed.index(after: firstBreak)...]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripRedundantExitFooter(from output: String, status: Transcript.ToolStatus) -> String {
        let expectedFooter: String? =
            switch status {
                case .succeeded: "[exit 0]"
                case .failed(let reason)
                where reason.hasPrefix("[exit ") && reason.hasSuffix("]") && Int(reason.dropFirst(6).dropLast()) != nil:
                    reason
                default: nil
            }
        guard let expectedFooter else { return output }
        if output == expectedFooter { return "" }
        let suffix = "\n" + expectedFooter
        return output.hasSuffix(suffix) ? String(output.dropLast(suffix.count)) : output
    }

    private static func promoteReadRange(_ rangeNote: String, into summary: String) -> String {
        if summary.isEmpty { return rangeNote }
        let parts = summary.components(separatedBy: " · ")
        if let first = parts.first,
            first.hasPrefix("lines ") || first.hasPrefix("line ") || first.hasPrefix("from line ")
        {
            return ([rangeNote] + parts.dropFirst()).joined(separator: " · ")
        }
        return rangeNote + " · " + summary
    }

    private static func isSingleLineWriteOrEditConfirmation(_ output: String, toolName: String) -> Bool {
        guard !output.contains("\n"), output.hasSuffix(".") else { return false }
        return toolName == "write"
            ? (output.hasPrefix("Wrote ") && output.contains(" to "))
            : (output.hasPrefix("Replaced ") && output.contains(" occurrence"))
    }

    private static func splitLastLine(of text: String) -> (last: Substring, rest: String) {
        guard let idx = text.lastIndex(of: "\n") else { return (text[...], "") }
        return (text[text.index(after: idx)...], String(text[..<idx]))
    }
}
