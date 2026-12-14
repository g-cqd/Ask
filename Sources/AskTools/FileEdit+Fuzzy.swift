internal import AemiDiff
internal import Foundation

/// Trailing-whitespace / CRLF byte-level line matching and nearest-window diagnostics when an exact `FileEdit` misses.
extension FileEdit {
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
    static func replaceLineNormalized(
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
        let fileLines = indexByteLines(textBytes)
        let matchRanges = findNormalizedLineMatches(needle: oldLines, in: fileLines)
        guard !matchRanges.isEmpty else { return nil }
        guard matchRanges.count == 1 || replaceAll else {
            return .ambiguous(matchRanges.count)
        }
        let edited = spliceNormalizedMatches(
            matchRanges,
            in: textBytes,
            fileLines: fileLines,
            newBytes: Array(newText.utf8),
            oldHasTrailingLF: oldHasTrailingLF
        )
        return .replaced(edited, matchRanges.count)
    }

    private static func findNormalizedLineMatches(needle: [ByteLine], in haystack: [ByteLine]) -> [Range<Int>] {
        guard !needle.isEmpty, haystack.count >= needle.count else { return [] }
        var matchRanges: [Range<Int>] = []
        var idx = 0
        while idx <= haystack.count - needle.count {
            if linesMatch(needle: needle, haystack: haystack, at: idx) {
                matchRanges.append(idx ..< (idx + needle.count))
                idx += needle.count
            } else {
                idx += 1
            }
        }
        return matchRanges
    }

    private static func linesMatch(needle: [ByteLine], haystack: [ByteLine], at start: Int) -> Bool {
        for offset in 0 ..< needle.count where haystack[start + offset].trimmed != needle[offset].trimmed {
            return false
        }
        return true
    }

    private static func spliceNormalizedMatches(
        _ matchRanges: [Range<Int>],
        in textBytes: [UInt8],
        fileLines: [ByteLine],
        newBytes: [UInt8],
        oldHasTrailingLF: Bool
    ) -> String {
        let usesCRLF = fileLines.contains { $0.endingBytes.elementsEqual([0x0D, 0x0A]) }
        let normalizedNew = normalizeLineEndings(
            newBytes,
            toCRLF: usesCRLF,
            ensureTrailingNewline: oldHasTrailingLF
        )
        let trimmedReplacement = stripTrailingNewlineIfNeeded(
            normalizedNew,
            usesCRLF: usesCRLF,
            keepTrailingNewline: oldHasTrailingLF
        )
        var out: [UInt8] = []
        out.reserveCapacity(textBytes.count + matchRanges.count * trimmedReplacement.count)
        var cursor = 0
        for span in matchRanges {
            let lower = fileLines[span.lowerBound].start
            let lastLine = fileLines[span.upperBound - 1]
            let upper = oldHasTrailingLF ? lastLine.nextStart : lastLine.contentEnd
            if cursor < lower { out += textBytes[cursor ..< lower] }
            out += trimmedReplacement
            cursor = upper
        }
        if cursor < textBytes.count { out += textBytes[cursor...] }
        return String(decoding: out, as: UTF8.self)
    }

    private static func stripTrailingNewlineIfNeeded(
        _ bytes: [UInt8],
        usesCRLF: Bool,
        keepTrailingNewline: Bool
    ) -> ArraySlice<UInt8> {
        guard !keepTrailingNewline else { return bytes[...] }
        if usesCRLF, bytes.suffix(2).elementsEqual([0x0D, 0x0A]) {
            return bytes.dropLast(2)
        }
        if !usesCRLF, bytes.last == 0x0A {
            return bytes.dropLast()
        }
        return bytes[...]
    }

    private static func trimTrailingHorizontalSpace(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        var end = bytes.endIndex
        while end > bytes.startIndex {
            let b = bytes[end - 1]
            guard b == 0x20 || b == 0x09 || b == 0x0D else { break }
            end -= 1
        }
        return bytes[bytes.startIndex ..< end]
    }

    private static func indexByteLines(_ bytes: [UInt8]) -> [ByteLine] {
        var out: [ByteLine] = []
        var cursor = 0
        while cursor < bytes.count {
            guard let lf = bytes[cursor...].firstIndex(of: 0x0A) else {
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
    static func nearestWindowHint(in text: String, for oldText: String) -> String {
        let fileLines = DiffModel.lines(of: text).map(String.init)
        let needleLines = DiffModel.lines(of: oldText)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !fileLines.isEmpty, !needleLines.isEmpty else { return "" }
        let probes = Array(needleLines.prefix(5))
        let (bestLine, bestScore) = bestAnchorLine(in: fileLines, probes: probes)
        guard bestScore >= 2, bestLine >= 0 else { return "" }
        let start = Swift.max(0, bestLine - 2)
        let span = Swift.min(12, Swift.max(probes.count + 4, 6))
        let end = Swift.min(fileLines.count, start + span)
        let numbered = (start ..< end)
            .map { "\($0 + 1): \(fileLines[$0])" }
            .joined(separator: "\n")
        return "\nClosest match (lines \(start + 1)–\(end) of \(fileLines.count)):\n\(numbered)"
    }

    private static func bestAnchorLine(in fileLines: [String], probes: [String]) -> (line: Int, score: Int) {
        var bestLine = -1
        var bestScore = 0
        for (idx, rawLine) in fileLines.enumerated() where !rawLine.trimmingCharacters(in: .whitespaces).isEmpty {
            let score = anchorScore(at: idx, in: fileLines, probes: probes)
            if score > bestScore {
                bestScore = score
                bestLine = idx
            }
        }
        return (bestLine, bestScore)
    }

    private static func anchorScore(at idx: Int, in fileLines: [String], probes: [String]) -> Int {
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
        return score
    }
}
