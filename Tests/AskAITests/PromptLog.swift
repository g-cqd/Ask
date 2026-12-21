internal import AemiKernel

@testable import AskAI

/// The prompts a sign-in showed, in order.
final class PromptLog: Sendable {
    private let prompts = Lock<[SignInPrompt]>([])
    var all: [SignInPrompt] { prompts.withLock { $0 } }
    func add(_ prompt: SignInPrompt) { prompts.withLock { $0.append(prompt) } }
}
