internal import AskAgentCore

/// A `notes` or `ideas` call (ADR-0141, 4p-bSOTA umbrella): `changes`, a `read`, or both.
public struct IdeaRequest: Decodable, Sendable {
    enum Scope: Sendable {
        case notes
        case ideas
    }

    // @dl:accept -- the tasks and the ideas are two lists of one store (ADR-0141): their reads, inputs, tools and records share a shape over different fields
    let changes: [IdeaPlanner.Mark]?
    let read: IdeaQuery?

    public init(from decoder: any Decoder) throws {
        try self.init(from: decoder, scope: .notes)
    }

    init(from decoder: any Decoder, scope: Scope) throws {
        let container = try decoder.container(keyedBy: RecordKey.self)
        try container.only(["list", "changes", "read"], in: "the call", for: "a call")
        var decodedChanges: [IdeaPlanner.Mark]?
        if container.contains(RecordKey("changes")) {
            var array = try container.nestedUnkeyedContainer(forKey: RecordKey("changes"))
            var items: [IdeaPlanner.Mark] = []
            while !array.isAtEnd {
                let entryDecoder = try array.superDecoder()
                let entry = try IdeaMarkInput(from: entryDecoder, allowContentOps: scope == .ideas)
                items.append(entry.mark)
            }
            decodedChanges = items
        }
        var decodedRead =
            container.contains(RecordKey("read"))
            ? try container.decode(IdeaReadInput.self, forKey: RecordKey("read")).query
            : nil
        if scope == .ideas {
            decodedRead?.author = .agent
        }
        guard decodedChanges != nil || decodedRead != nil else {
            throw ToolInputError("the call: give changes, a read, or both.")
        }
        changes = decodedChanges
        read = decodedRead
    }
}
