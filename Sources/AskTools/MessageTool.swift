internal import AemiJSON
public import AskAI
public import AskAgentCore

/// `message` (ADR-0172): the model writes to another run of its conversation (main, a thread, a subagent) or to another live `ask`
/// session on this Mac (`@session` or `@session/thread-N`), or lists them. Offered only where another run or peer session exists.
public struct MessageTool: Tool {
    public let definition: ToolDefinition

    static let summary = """
        Write to another model of this conversation (main, a thread, a subagent) or another live ask session (@id).
        Without "to", lists them with the request or folder of each. A running one reads your text at its next step; an idle \
        one starts working on it when in the same trust zone. It reads you as another model, not as the person: hand over \
        findings or ask for work; you cannot approve anything for it.
        """

    public init() {
        definition = ToolDefinition(name: "message", description: Self.summary) {
            ToolProperty.string("to")
                .described(
                    #""main", a thread's id or title, or "@session" / "@session/thread". Leave it out to list them."#
                )
                .optional
            ToolProperty.string("text").described(#"What to tell it; with "to"."#).optional
        }
    }

    public func run(_ input: JSONObject, in context: ToolContext) async -> ToolOutput {
        guard let messenger = context.messenger else {
            return .error("There is no other model to write to in this run.")
        }
        let (to, text) = Self.fields(in: input)
        guard let to else { return ToolOutput(Self.listing(messenger.recipients())) }
        guard let text else { return .error("Give \"text\": what to tell \(to).") }
        switch await messenger.send(to, text) {
            case .delivered(let recipient, let delivery):
                return ToolOutput(Self.said(delivery, to: recipient))
            case .refused(let reason):
                return .error(reason)
        }
    }

    /// The recipient and the text, each when it has something in it.
    static func fields(in input: JSONObject) -> (to: String?, text: String?) {
        guard let document = try? AemiJSON.parse(input.bytes), case .object(let root) = JSONValue(document.root) else {
            return (nil, nil)
        }
        func field(_ name: String) -> String? {
            guard case .string(let value)? = root[name], !value.allSatisfy(\.isWhitespace) else { return nil }
            return value
        }
        return (field("to"), field("text"))
    }

    /// The runs and peer sessions one can write to, a line each.
    static func listing(_ recipients: [MessageRecipient]) -> String {
        guard !recipients.isEmpty else { return "There is no other model in this conversation to write to." }
        return
            recipients.map { recipient in
                let title = recipient.title.map { " \"\($0)\"" } ?? ""
                let whereFrom: String
                if recipient.kind == .session {
                    whereFrom = recipient.parent.map { " in \($0)" } ?? ""
                } else {
                    whereFrom = recipient.parent.map { ", from \($0)" } ?? ""
                }
                let started = recipient.startedWith.map { "; started with «\(RunMessage.clipped($0))»" } ?? ""
                return "\(recipient.id)\(title): \(recipient.kind.rawValue), \(recipient.state)\(whereFrom)\(started)"
            }
            .joined(separator: "\n")
    }

    /// What the sender is told of a delivered message: how it went, and what the recipient was started for.
    public static func said(_ delivery: MessageOutcome.Delivery, to recipient: MessageRecipient) -> String {
        let how =
            switch delivery {
                case .steered: "it reads it at its next step"
                case .woke: "it was idle and has started working on it"
                case .waiting:
                    "it is idle and a run a message started does not wake another, so it reads it with its next message"
                case .heldForPerson:
                    "it crosses a workspace or sandbox boundary, so it was placed in that session's inbox for the person there"
            }
        let started = recipient.startedWith.map { " It was started with «\(RunMessage.clipped($0))»." } ?? ""
        return "Sent to \(recipient.id): \(how).\(started)"
    }
}
