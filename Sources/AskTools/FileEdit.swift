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

    enum NormalizedOutcome {
        case replaced(String, Int)
        case ambiguous(Int)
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
            if let normalized = replaceLineNormalized(
                in: text,
                oldText: arguments.oldText,
                newText: arguments.newText,
                replaceAll: arguments.replaceAll == true
            ) {
                switch normalized {
                    case .replaced(let edited, let matches):
                        return try commitReplacement(
                            edited,
                            count: matches,
                            to: url,
                            shownAs: arguments.path,
                            in: context
                        )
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
        return try commitReplacement(edited, count: count, to: url, shownAs: arguments.path, in: context)
    }

    private static func commitReplacement(
        _ edited: String,
        count: Int,
        to url: URL,
        shownAs path: String,
        in context: ToolContext
    ) throws(ToolFailure) -> ToolOutput {
        try FileTools.write(edited, to: url, shownAs: path, in: context)
        context.readCache?.invalidate(path: url.path)
        var output = ToolOutput("Replaced \(count) occurrence\(count == 1 ? "" : "s") in \(path).")
        output.facts.replacements = count
        return output
    }
}
