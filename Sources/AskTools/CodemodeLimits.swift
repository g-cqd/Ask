internal import AemiJSON
internal import AskAgentCore
internal import Contracts

/// What bounds one script (ADR-0156): the limits are the design, and each is a failure that says why, never a silent cut.
struct CodemodeLimits: Sendable, Equatable {
    /// The longest a script may ask to run: what `bash` allows a command.
    static let maximumDeadline: Duration = .seconds(600)
    /// The most a script may ask to have returned, in tokens.
    static let maximumOutputTokens = 100_000

    /// How long the script may run before it is stopped.
    var deadline: Duration = .seconds(120)
    /// How much of what it said goes back to the model, in tokens of about four bytes; the rest is in a file.
    var outputTokens = 10_000
    /// What the process that runs it may take of memory before it ends itself.
    var memoryMiB = 256
    /// How many of its tool calls run at once; the others wait their turn.
    var callsInFlight = 16

    /// Converts a positive deadline in seconds into milliseconds without overflow.
    @Proof(.realizes, .smt2("deadlineMilliseconds"))
    @Spec(
        requires: ["maxSeconds >= 1", "maxSeconds <= 3600"],
        ensures: ["result == maxSeconds * 1000", "result >= 1000", "result <= 3_600_000"]
    )
    static func deadlineMilliseconds(maxSeconds: Int) -> Int {
        maxSeconds * 1000
    }

    /// Validates that a script budget (`timeout_ms` or `max_output_tokens`) lies within `1 ... maximum`.
    @Proof(.realizes, .smt2("isWithinPositiveBudget"))
    @Spec(
        requires: ["maximum >= 1", "maximum <= 3_600_000"],
        ensures: ["result == (value >= 1 && value <= maximum)"]
    )
    static func isWithinPositiveBudget(_ value: Int, maximum: Int) -> Bool {
        value >= 1 && value <= maximum
    }

    /// The limits for `code`: ask's, with what its first line sets (`// @options: {"timeout_ms": …, "max_output_tokens": …}`, or
    /// the same after `#` in Python).
    static func parse(_ code: String) -> Result<CodemodeLimits, ToolFailure> {
        var limits = CodemodeLimits()
        let first = code.prefix { !$0.isNewline }.drop { $0 == " " || $0 == "\t" }
        // A comment of JavaScript, or of Python.
        guard first.hasPrefix("//") || first.hasPrefix("#") else { return .success(limits) }
        let comment = first.drop { $0 == "/" || $0 == "#" }.drop { $0 == " " }
        guard comment.hasPrefix("@options:") else { return .success(limits) }
        let json = Array(comment.dropFirst("@options:".count).utf8)
        guard let options = (try? AemiJSON.parse(json))?.root.object else {
            return .failure(ToolFailure("The options on the first line are not a JSON object."))
        }
        for (name, value) in options {
            switch name {
                case "timeout_ms":
                    let most = Self.deadlineMilliseconds(maxSeconds: Int(maximumDeadline.components.seconds))
                    guard let milliseconds = value.int, Self.isWithinPositiveBudget(milliseconds, maximum: most) else {
                        return .failure(ToolFailure("timeout_ms must be between 1 and \(most)."))
                    }
                    limits.deadline = .milliseconds(milliseconds)
                case "max_output_tokens":
                    guard let tokens = value.int, Self.isWithinPositiveBudget(tokens, maximum: maximumOutputTokens)
                    else {
                        return .failure(ToolFailure("max_output_tokens must be between 1 and \(maximumOutputTokens)."))
                    }
                    limits.outputTokens = tokens
                default:
                    return .failure(ToolFailure("\(name) is not an option: timeout_ms and max_output_tokens are."))
            }
        }
        return .success(limits)
    }
}
