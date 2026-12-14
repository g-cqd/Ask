internal import AemiDiff
internal import AemiKernel
internal import AskAI
internal import AskAgentCore
internal import Foundation
internal import Synchronization

/// The part of `write` that changes a part of a file: replaces an exact piece of text that occurs once, or everywhere when asked.
/// Not a tool of its own (ADR-0160): a model is offered `write`, and this is what `old_text` reaches.
enum FileEdit {
    struct Change: Sendable {
        let path: String
        let oldText: String
        let newText: String
        let replaceAll: Bool?
    }

    /// Held from an edit's reading of its file to its writing of it. A script makes its calls at once (ADR-0156), and of
    /// sixteen edits at once to one file each read the same text and wrote its own change over the others': all said they were
    /// made, two or three were. One lock for every file: an edit takes about a millisecond, and none waits on another's model.
    private static let turn = Mutex(())

    /// Makes `change`, one edit at a time (``turn``).
    static func apply(_ change: Change, in context: ToolContext) throws(ToolFailure) -> ToolOutput {
        guard !change.oldText.isEmpty else { return .error("old_text must not be empty.") }
        return try turn.withLock { (_: inout Void) throws(ToolFailure) -> ToolOutput in
            try edit(change, in: context)
        }
    }

    /// Reads the file, replaces, and writes it back.
    private static func edit(_ arguments: Change, in context: ToolContext) throws(ToolFailure) -> ToolOutput {
        let url = try FileTools.authorized(arguments.path, for: [.read, .write], in: context)
        let text = try FileTools.text(at: url, shownAs: arguments.path, in: context)
        // Exact UTF-8 bytes, not canonically equivalent characters: the model must reproduce what the file holds,
        // and an edit must never land on text written differently from what it quoted.
        let pieces = ByteSearch.split(Array(text.utf8), on: Array(arguments.oldText.utf8))
        let count = pieces.count - 1
        if count == 0 {
            if let normalized = replaceLineNormalized(in: text, oldText: arguments.oldText, newText: arguments.newText, replaceAll: arguments.replaceAll == true) {
                switch normalized {
                    case .replaced(let edited, let matches):
                        try FileTools.write(edited, to: url, shownAs: arguments.path, in: context)
                        context.readCache?.invalidate(path: url.path)
                        var output = ToolOutput(
                            "Replaced \(matches) occurrence\(matches == 1 ? "" : "s") in \(arguments.path)."
                        )
                        output.facts.replacements = matches
                        return output
                    case .ambiguous(let matches):
                        return .error(
                            "old_text occurs \(matches) times in \(arguments.path); add context to make it unique, or set replace_all."
                        )
                }
            }
            let hint = nearestWindowHint(in: text, for: arguments.oldText)
            return .error("old_text was not found in \(arguments.path)." + hint)
        }
        guard count == 1 || arguments.replaceAll == true else {
            return .error(
                "old_text occurs \(count) times in \(arguments.path); add context to make it unique, or set replace_all."
            )
        }
        let replacement = Array(arguments.newText.utf8)
        var editedBytes: [UInt8] = []
        editedBytes.reserveCapacity(text.utf8.count + count * replacement.count)
        for (index, piece) in pieces.enumerated() {
            if index > 0 { editedBytes += replacement }
            editedBytes += piece
        }
        let edited = String(decoding: editedBytes, as: UTF8.self)
        try FileTools.write(edited, to: url, shownAs: arguments.path, in: context)
        context.readCache?.invalidate(path: url.path)
        var output = ToolOutput("Replaced \(count) occurrence\(count == 1 ? "" : "s") in \(arguments.path).")
        output.facts.replacements = count
        return output
    }

    private enum NormalizedOutcome {
        case replaced(String, Int)
        case ambiguous(Int)
    }

    private struct ByteLine {
        let trimmed: ArraySlice<UInt8>
        let start: Int
        let contentEnd: Int
        let nextStart: Int
        let endingBytes: ArraySlice<UInt8>
    }

    /// Fallback when exact byte search misses solely due to `\r\n` vs `\n` or trailing spaces/tabs on whole lines.
    /// Operates strictly on raw UTF-8 bytes (`0x0A`, `0x0D`, `0x20`, `0x09`) so Swift's `\r\n` grapheme-cluster coalescing
    /// and Unicode canonical equivalence can never alter or miss line boundaries.
    private static func replaceLineNormalized(
        in text: String,
        oldText: String,
        newText: String,
        replaceAll: Bool
    ) -> NormalizedOutcome? {
        let textBytes = Array(text.utf8)
        let oldBytes = Array(oldText.utf8)
        guard oldBytes.contains(0x0A) || textBytes.contains(0x0D) else { return nil }
        let oldHasTrailingLF = oldBytes.last == 0x0A
        var oldLines = indexByteLines(oldBytes)
        if oldHasTrailingLF, let last = oldLines.last, last.start == oldBytes.count {
            oldLines.removeLast()
        }
        guard !oldLines.isEmpty else { return nil }
        let fileLines = indexByteLines(textBytes)
        guard fileLines.count >= oldLines.count else { return nil }

        var matchRanges: [Range<Int>] = []
        var idx = 0
        while idx <= fileLines.count - oldLines.count {
            var matches = true
            for offset in 0 ..< oldLines.count where fileLines[idx + offset].trimmed != oldLines[offset].trimmed {
                matches = false
                break
            }
            if matches {
                matchRanges.append(idx ..< (idx + oldLines.count))
                idx += oldLines.count
            } else {
                idx += 1
            }
        }
        guard !matchRanges.isEmpty else { return nil }
        guard matchRanges.count == 1 || replaceAll else {
            return .ambiguous(matchRanges.count)
        }
        let usesCRLF = fileLines.contains { $0.endingBytes.elementsEqual([0x0D, 0x0A]) }
        let normalizedNew = normalizeLineEndings(Array(newText.utf8), toCRLF: usesCRLF, ensureTrailingNewline: oldHasTrailingLF)

        var out: [UInt8] = []
        out.reserveCapacity(textBytes.count + matchRanges.count * normalizedNew.count)
        var cursor = 0
        for span in matchRanges {
            let lower = fileLines[span.lowerBound].start
            let lastLine = fileLines[span.upperBound - 1]
            let upper = oldHasTrailingLF ? lastLine.nextStart : lastLine.contentEnd
            if cursor < lower { out += textBytes[cursor ..< lower] }
            if !oldHasTrailingLF, usesCRLF, normalizedNew.suffix(2).elementsEqual([0x0D, 0x0A]) {
                out += normalizedNew.dropLast(2)
            } else if !oldHasTrailingLF, !usesCRLF, normalizedNew.last == 0x0A {
                out += normalizedNew.dropLast()
            } else {
                out += normalizedNew
            }
            cursor = upper
        }
        if cursor < textBytes.count { out += textBytes[cursor...] }
        return .replaced(String(decoding: out, as: UTF8.self), matchRanges.count)
    }

    private static func trimTrailingHorizontalSpace(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var end = bytes.endIndex
        while end > bytes.startIndex {
            let b = bytes[end - 1]
            if b == 0x20 || b == 0x09 || b == 0x0D {
                end -= 1
            } else {
                break
            }
        }
        return bytes[bytes.startIndex ..< end]
    }

    private static func indexByteLines(_ bytes: [UInt8]) -> [ByteLine] {
        var out: [ByteLine] = []
        var cursor = 0
        while cursor < bytes.count {
            if let lf = bytes[cursor...].firstIndex(of: 0x0A) {
                let hasCR = lf > cursor && bytes[lf - 1] == 0x0D
                let contentEnd = hasCR ? (lf - 1) : lf
                let next = lf + 1
                out.append(
                    ByteLine(
                        trimmed: trimTrailingHorizontalSpace(bytes[cursor ..< contentEnd]),
                        start: cursor,
                        contentEnd: contentEnd,
                        nextStart: next,
                        endingBytes: bytes[contentEnd ..< next]
                    )
                )
                cursor = next
            } else {
                out.append(
                    ByteLine(
                        trimmed: trimTrailingHorizontalSpace(bytes[cursor ..< bytes.count]),
                        start: cursor,
                        contentEnd: bytes.count,
                        nextStart: bytes.count,
                        endingBytes: bytes[bytes.count ..< bytes.count]
                    )
                )
                break
            }
        }
        return out
    }

    private static func normalizeLineEndings(
        _ bytes: [UInt8],
        toCRLF: Bool,
        ensureTrailingNewline: Bool
    ) -> [UInt8] {
        var lfOnly: [UInt8] = []
        lfOnly.reserveCapacity(bytes.count + 2)
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x0D, i + 1 < bytes.count, bytes[i + 1] == 0x0A {
                lfOnly.append(0x0A)
                i += 2
            } else {
                lfOnly.append(bytes[i])
                i += 1
            }
        }
        if ensureTrailingNewline, !lfOnly.isEmpty, lfOnly.last != 0x0A {
            lfOnly.append(0x0A)
        }
        guard toCRLF else { return lfOnly }
        var crlf: [UInt8] = []
        crlf.reserveCapacity(lfOnly.count + 8)
        for b in lfOnly {
            if b == 0x0A { crlf.append(0x0D) }
            crlf.append(b)
        }
        return crlf
    }

    /// Finds the closest line window in `text` for `oldText` so a failed edit need not spend an extra `read` turn.
    private static func nearestWindowHint(in text: String, for oldText: String) -> String {
        let fileLines = DiffModel.lines(of: text)
        let needleLines = DiffModel.lines(of: oldText)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !fileLines.isEmpty, !needleLines.isEmpty else { return "" }
        let probes = Array(needleLines.prefix(5))
        var bestLine = -1
        var bestScore = 0
        for (idx, rawLine) in fileLines.enumerated() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            var score = 0
            for (offset, probe) in probes.enumerated() where idx + offset < fileLines.count {
                let candidate = fileLines[idx + offset].trimmingCharacters(in: .whitespaces)
                if candidate == probe {
                    score += 4
                } else if candidate.count >= 6, probe.count >= 6,
                    candidate.contains(probe) || probe.contains(candidate)
                {
                    score += 2
                }
            }
            if score > bestScore {
                bestScore = score
                bestLine = idx
            }
        }
        guard bestScore >= 2, bestLine >= 0 else { return "" }
        let start = Swift.max(0, bestLine - 2)
        let span = Swift.min(12, Swift.max(probes.count + 4, 6))
        let end = Swift.min(fileLines.count, start + span)
        let numbered = (start ..< end)
            .map { "\($0 + 1): \(fileLines[$0])" }
            .joined(separator: "\n")
        return "\nClosest match (lines \(start + 1)–\(end) of \(fileLines.count)):\n\(numbered)"
    }
}
