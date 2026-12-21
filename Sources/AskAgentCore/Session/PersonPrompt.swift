internal import Contracts
internal import Foundation

// @dl:disable all -- pure @Spec formal contract kernels share macro attribute syntax with sibling @Spec enums by design
/// Recovers and classifies what the person typed vs automatic/system/envelope `.user` entries so Up/Down prompt history
/// stays isolated per lane and free of job endings, shell reports, peer/thread messages, and merged thread summaries.
public enum PersonPrompt {
    /// Proves that `PromptHistory` admits an entry if and only if it originated from the person (`isPersonOrigin == 1`),
    /// is non-empty (`isBlank == 0`), is not a pure automatic/system report (`isSystemReport == 0`), and targets the
    /// active lane (`targetLane == activeLane`).
    @Proof(.realizes, .smt2("promptHistoryAdmits"))
    @Spec(
        requires: [
            "isPersonOrigin >= 0", "isPersonOrigin <= 1",
            "isBlank >= 0", "isBlank <= 1",
            "isSystemReport >= 0", "isSystemReport <= 1",
            "targetLane >= 0", "activeLane >= 0"
        ],
        ensures: [
            "result >= 0",
            "result <= 1",
            "implies(isPersonOrigin == 0, result == 0)",
            "implies(isBlank == 1, result == 0)",
            "implies(isSystemReport == 1, result == 0)",
            "implies(targetLane != activeLane, result == 0)",
            "implies(isPersonOrigin == 1 && isBlank == 0 && isSystemReport == 0 && targetLane == activeLane, result == 1)"
        ]
    )
    @inline(never)
    public static func promptHistoryAdmits(
        isPersonOrigin: Int,
        isBlank: Int,
        isSystemReport: Int,
        targetLane: Int,
        activeLane: Int
    ) -> Int {
        if isPersonOrigin == 0 || isBlank == 1 || isSystemReport == 1 { return 0 }
        return targetLane == activeLane ? 1 : 0
    }
    // @dl:enable all

    private static let messagePrefixes = [
        "[message from ",
        "[loop ",
        "[recurring prompt ",
        "[goal ",
        "What the threads merged into this one reported:",
        "--- thread ",
        "--- from ",
        ThreadSync.reportedPrefix
    ]

    /// Extracts the clean prompt the person actually typed from a recorded `.user` entry, stripping prepended `!!` shell
    /// blocks, `[Thread lane: ...]` headers, and appended `--- notes / tasks / thread / forge / skill / sync ---` envelopes.
    /// Returns `nil` when the `.user` entry was purely system/model-generated (background job ending, inter-thread/peer
    /// message, `/sync` marker or report, `!!` shell report alone, or continuation notice).
    public static func extract(from raw: String) -> String? {
        if AgentLoop.isCarryOnPrompt(raw) { return nil }
        var text = stripLeadingShellReports(from: raw)
        text = stripLeadingThreadLaneHeader(from: text)
        text = stripTrailingEnvelopes(from: text)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let isBlank = trimmed.isEmpty ? 1 : 0
        let isSystem = isSystemPayload(trimmed) ? 1 : 0
        guard
            promptHistoryAdmits(
                isPersonOrigin: 1,
                isBlank: isBlank,
                isSystemReport: isSystem,
                targetLane: 0,
                activeLane: 0
            ) == 1
        else { return nil }
        return trimmed
    }

    private static func isSystemPayload(_ trimmed: String) -> Bool {
        if messagePrefixes.contains(where: { trimmed.hasPrefix($0) }) { return true }
        if isThreadSyncPayload(trimmed) { return true }
        if isJobEndingReport(trimmed) { return true }
        return trimmed.hasPrefix("$ ") && trimmed.contains("\n[exit ")
    }

    private static func isThreadSyncPayload(_ text: String) -> Bool {
        guard text.hasPrefix("--- "), let firstLine = text.split(separator: "\n", maxSplits: 1).first else {
            return false
        }
        return firstLine.contains(" started here, on ")
            || firstLine.contains(" was told what happened here up to this line.")
            || firstLine.contains("'s report so far (")
    }

    private static func isJobEndingReport(_ text: String) -> Bool {
        guard text.hasPrefix("[job-") || text.hasPrefix("[#") else { return false }
        guard let firstLine = text.split(separator: "\n", maxSplits: 1).first else { return false }
        return firstLine.contains("which you left running")
            || firstLine.contains("): exited ")
            || firstLine.contains("): stopped")
            || firstLine.contains("): signal ")
            || firstLine.contains("): could not start")
    }

    private static func stripLeadingShellReports(from text: String) -> String {
        var rest = text[...]
        while rest.hasPrefix("$ ") {
            guard let exitStart = rest.range(of: "\n[exit ") else { break }
            let afterExit = rest[exitStart.upperBound...]
            guard let closeBracket = afterExit.firstIndex(of: "]") else { break }
            let afterClose = rest.index(after: closeBracket)
            if afterClose == rest.endIndex { return "" }
            guard rest[afterClose...].hasPrefix("\n\n") else { break }
            rest = rest[rest.index(afterClose, offsetBy: 2)...]
        }
        return String(rest)
    }

    private static func stripLeadingThreadLaneHeader(from text: String) -> String {
        guard text.hasPrefix("[Thread lane: ") else { return text }
        let marker = " Do not write files outside its scope unless asked.]\n\n"
        guard let range = text.range(of: marker) else { return text }
        return String(text[range.upperBound...])
    }

    private static func stripTrailingEnvelopes(from text: String) -> String {
        var cut = text.endIndex
        for marker in [
            ThreadScope.marker,
            "\n\n[message from ",
            "\n\n--- notes",
            "\n\n--- tasks",
            "\n\n--- thread ",
            "\n\n--- from ",
            "\n\n" + ThreadSync.reportedPrefix,
            "\n\n--- skill ",
            "\n\n--- referenced forge "
        ] {
            if let range = text.range(of: marker), range.lowerBound < cut {
                cut = range.lowerBound
            }
        }
        // Also strip any `\n\n--- <thread> started here / was told / 's report so far` appended via `place(...)`.
        var scan = text.startIndex
        while scan < cut, let range = text[scan ..< cut].range(of: "\n\n--- ") {
            let tail = String(text[text.index(range.lowerBound, offsetBy: 2) ..< cut])
            if isThreadSyncPayload(tail) {
                cut = range.lowerBound
                break
            }
            scan = range.upperBound
        }
        let candidate = String(text[..<cut])
        for leading in ["--- notes", "--- tasks", "--- thread ", "--- from "] where candidate.hasPrefix(leading) {
            return ""
        }
        return candidate
    }
}
