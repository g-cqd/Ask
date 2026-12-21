import AemiKernel
import Foundation

@testable import AskAI

/// The links a sign-in showed, in order.
final class LinkLog: Sendable {
    private let links = Lock<[URL]>([])
    var all: [URL] { links.withLock { $0 } }
    func add(_ prompt: SignInPrompt) { links.withLock { $0.append(prompt.url) } }
}
