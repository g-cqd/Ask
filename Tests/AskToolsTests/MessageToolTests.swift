import AskAI
import AskAgentCore
import Synchronization
import Testing

@testable import AskTools

/// `message` (ADR-0172): lists the other runs without "to", sends with it, and says what the recipient was started for.
@Suite("The message tool")
struct MessageToolTests {
    private static let thread = MessageRecipient(
        id: "thread-1",
        title: "tests",
        kind: .thread,
        state: "running",
        parent: "main",
        startedWith: "check the tests"
    )

    /// A messenger with `thread` to write to; what it was sent, kept.
    private final class Sent: Sendable {
        let all = Mutex<[String]>([])
    }

    private static func context(_ sent: Sent, answering outcome: MessageOutcome) -> ToolContext {
        let messenger = Messenger(
            recipients: { [thread] },
            send: { to, text in
                sent.all.withLock { $0.append("\(to): \(text)") }
                return outcome
            }
        )
        return ToolContext(workingDirectory: "/", messenger: messenger)
    }

    private static func input(_ json: String) throws -> JSONObject { try JSONObject(validating: Array(json.utf8)) }

    @Test func `without "to" it lists the runs with what started each`() async throws {
        let output = await MessageTool().run(try Self.input("{}"), in: Self.context(Sent(), answering: .refused("no")))
        #expect(!output.isError)
        #expect(output.content == "thread-1 \"tests\": thread, running, from main; started with «check the tests»")
    }

    @Test func `with "to" and "text" it sends, and says how it went and what the recipient was started for`()
        async throws
    {
        let sent = Sent()
        let output = await MessageTool()
            .run(
                try Self.input(#"{"to": "tests", "text": "look at the parser"}"#),
                in: Self.context(sent, answering: .delivered(Self.thread, .woke))
            )
        #expect(sent.all.withLock { $0 } == ["tests: look at the parser"])
        #expect(
            output.content
                == "Sent to thread-1: it was idle and has started working on it. It was started with «check the tests»."
        )
    }

    @Test func `a refusal is an error, and "to" without "text" sends nothing`() async throws {
        let sent = Sent()
        let refused = await MessageTool()
            .run(try Self.input(#"{"to": "x", "text": "y"}"#), in: Self.context(sent, answering: .refused("No.")))
        #expect(refused.isError && refused.content == "No.")
        let empty = await MessageTool()
            .run(try Self.input(#"{"to": "x", "text": "  "}"#), in: Self.context(sent, answering: .refused("No.")))
        #expect(empty.isError)
        #expect(sent.all.withLock { $0 }.count == 1)
    }

    @Test func `with no other run there is nothing to write to`() async throws {
        let output = await MessageTool().run(try Self.input("{}"), in: ToolContext(workingDirectory: "/"))
        #expect(output.isError)
        #expect(MessageTool.listing([]) == "There is no other model in this conversation to write to.")
    }
}
