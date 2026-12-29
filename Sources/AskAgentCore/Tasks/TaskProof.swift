// @dl:disable near-clone -- @Proof/@Spec formal contract attribute block shares macro syntax across verified kernels
internal import Contracts
internal import Foundation

/// Verification proof attached to a ``SessionTask``: an executable command meant to show the proof,
/// a file/artifact path, and/or a brief recorded evidence note.
public struct TaskProof: Sendable, Equatable, Codable {
    /// Executable command meant to prove the task (e.g. `swift test --filter FooTests`).
    public var command: String?
    /// Artifact, test, spec, or proof path showing evidence (e.g. `docs/formal/ScrollHold.tla`).
    public var path: String?
    /// Brief recorded outcome or verification summary.
    public var note: String?

    public init(command: String? = nil, path: String? = nil, note: String? = nil) {
        self.command = command
        self.path = path
        self.note = note
    }

    /// Formally verified non-emptiness predicate: a `TaskProof` holds evidence iff at least one of
    /// `command`, `path`, or `note` is non-empty.
    @Proof(.realizes, .smt2("taskProofHasEvidence"))
    @Spec(
        requires: [
            "hasCommand >= 0", "hasCommand <= 1",
            "hasPath >= 0", "hasPath <= 1",
            "hasNote >= 0", "hasNote <= 1"
        ],
        ensures: [
            "implies(hasCommand == 0 && hasPath == 0 && hasNote == 0, !result)",
            "implies(hasCommand == 1 || hasPath == 1 || hasNote == 1, result)"
        ]
    )
    static func taskProofHasEvidence(hasCommand: Int, hasPath: Int, hasNote: Int) -> Bool {
        hasCommand == 1 || hasPath == 1 || hasNote == 1
    }

    public var isEmpty: Bool {
        !Self.taskProofHasEvidence(
            hasCommand: command == nil ? 0 : 1,
            hasPath: path == nil ? 0 : 1,
            hasNote: note == nil ? 0 : 1
        )
    }

    /// Concatenated non-empty proof fields for full-text task search (`TNI-C3`).
    public var searchableText: String {
        [command, path, note].compactMap(\.self).joined(separator: " ")
    }

    /// Merges updated non-nil fields from `patch` onto `self`; an empty string clears that field.
    public func merging(_ patch: TaskProof) -> TaskProof? {
        func apply(_ existing: String?, _ incoming: String?) -> String? {
            guard let incoming else { return existing }
            let trimmed = incoming.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let merged = TaskProof(
            command: apply(command, patch.command),
            path: apply(path, patch.path),
            note: apply(note, patch.note)
        )
        return merged.isEmpty ? nil : merged
    }
}
