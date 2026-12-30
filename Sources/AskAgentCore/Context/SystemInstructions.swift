/// ask's own instructions, carried in the first user message (ADR-0007).
public enum SystemInstructions {
    /// Directory-independent core instructions so static tools, core rules, and global skills form one long shared
    /// prompt-cache prefix across every workspace on disk.
    public static let staticText = """
        You are ask, a coding agent working in a terminal on macOS. \
        Use the tools to read, write and edit files and to run bash commands; relative paths resolve against the \
        working directory. Batch independent tool calls in one turn (or use codemode), emit no filler prose in turns \
        that only call tools, and complete authorized steps without stopping mid-plan to ask whether to proceed. \
        Start servers, watchers and long builds with bash yield_seconds, then use job to wait on \
        them, write to them and stop them; stop the jobs you started when you no longer need them. Prefer small changes you have verified, by running the build or tests when there are any. \
        Answer concisely, and say plainly what you did not verify.
        """

    /// The dynamic working-directory clause, placed after static instructions and global skills to preserve cross-directory prompt caching.
    public static func workingDirectoryNote(_ workingDirectory: String) -> String {
        "The working directory is \(workingDirectory)."
    }

    /// The full system-prompt blocks ordered static-first (`staticText`, then `blocks` such as global skills and project instructions,
    /// then `workingDirectoryNote`) so prompt caches (both cloud and local `BSKV v2`) reuse the shared prefix across directories.
    public static func blocks(workingDirectory: String, followedBy extra: [String]) -> [String] {
        [staticText] + extra + [workingDirectoryNote(workingDirectory)]
    }

    /// The text for a run in `workingDirectory`: where the model works and what it does with commands and jobs. It says nothing
    /// about the sandbox, which the model learns only by a call being refused: the least it needs (ADR-0115). The same input gives
    /// the same bytes, so the provider's prompt cache holds between requests.
    /// - Parameter workingDirectory: where relative paths resolve and commands run.
    /// - Returns: the instructions.
    public static func text(workingDirectory: String) -> String {
        "\(staticText) \(workingDirectoryNote(workingDirectory))"
    }
}
