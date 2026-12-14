/// One persisted line. Internal so the wire format can evolve independently of the domain types.
///
/// Shapes, keys sorted on encode:
/// `{"type":"session","version":1}`, `{"id":…,"parent":…,"payload":{…},"time":…,"type":"entry"}`,
/// `{"id":…|null,"type":"leaf"}`, `{"network":…,"type":"sandbox","write":[…]}`.
enum SessionLogRecord: Sendable, Equatable {
    case header(version: Int)
    case entry(SessionEntry)
    /// A checkout. Without one, replay leaves the leaf at the most recent entry, as `append` does.
    case leaf(EntryID?)
    /// The strict sandbox the session runs under from here on: its write scopes and network level only.
    case sandbox(SandboxSection)
    /// A fact about a thread (roadmap 0195).
    case thread(ThreadRecord)
}

extension SessionLogRecord: Codable {
    private enum CodingKeys: String, CodingKey { case type, version, id, parent, payload, time }
    /// The sandbox record's own key set, so every other line matches no more keys than before. It repeats `type` so
    /// the record is written through one container: one encoder, one keyed container.
    private enum SandboxKeys: String, CodingKey { case type, write, read, network }
    /// The thread record's own key set, as the sandbox record has one.
    private enum ThreadKeys: String, CodingKey {
        case type, event, id, parent, prompt, file, at, summary, title, subagent, model, thinking
    }
    private enum Kind: String, Codable, CaseIterable { case session, entry, leaf, sandbox, thread }
    /// A thread record's optional text fields, each under its key: read and written the same way.
    private static var threadTexts: [(ThreadKeys, WritableKeyPath<ThreadRecord, String?>)] {
        [
            (.parent, \.parent), (.prompt, \.prompt), (.file, \.file), (.summary, \.summary), (.title, \.title),
            (.subagent, \.subagent), (.model, \.model), (.thinking, \.thinking)
        ]
    }

    /// The record types this build reads; a line of any other is a newer ask's, kept and not read (ADR-0144).
    static let knownTypes = Set(Kind.allCases.map(\.rawValue))

    /// A write or read scope on the wire: `"workspace"`, `"anywhere"`, or an array of paths.
    private struct WireScope: Codable {
        let setting: PathSetting

        init(_ setting: PathSetting) { self.setting = setting }

        init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let paths = try? container.decode([String].self) {
                setting = .paths(paths)
                return
            }
            switch try container.decode(String.self) {
                case "workspace": setting = .workspace
                case "anywhere": setting = .anywhere
                default: throw DecodingError.dataCorruptedError(in: container, debugDescription: "unknown write scope")
            }
        }

        func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            switch setting {
                case .workspace: try container.encode("workspace")
                case .anywhere: try container.encode("anywhere")
                case .paths(let paths): try container.encode(paths)
            }
        }
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
            case .session:
                self = .header(version: try container.decode(Int.self, forKey: .version))
            case .entry:
                self = .entry(
                    SessionEntry(
                        id: EntryID(try container.decode(String.self, forKey: .id)),
                        parentID: try container.decodeIfPresent(String.self, forKey: .parent).map(EntryID.init),
                        payload: try container.decode(WirePayload.self, forKey: .payload).value,
                        recordedAt: try container.decodeIfPresent(Int.self, forKey: .time)
                    )
                )
            case .leaf:
                self = .leaf(try container.decodeIfPresent(String.self, forKey: .id).map(EntryID.init))
            case .thread:
                let fields = try decoder.container(keyedBy: ThreadKeys.self)
                let name = try fields.decode(String.self, forKey: .event)
                guard let event = ThreadRecord.Event(rawValue: name) else {
                    throw DecodingError.dataCorruptedError(
                        forKey: .event,
                        in: fields,
                        debugDescription: "unknown thread event"
                    )
                }
                var record = ThreadRecord(event, id: try fields.decode(String.self, forKey: .id))
                for (key, path) in Self.threadTexts {
                    record[keyPath: path] = try fields.decodeIfPresent(String.self, forKey: key)
                }
                record.at = try fields.decodeIfPresent(String.self, forKey: .at).map(EntryID.init)
                self = .thread(record)
            case .sandbox:
                let fields = try decoder.container(keyedBy: SandboxKeys.self)
                let network = try fields.decodeIfPresent(String.self, forKey: .network)
                    .map { name throws in
                        guard let level = SandboxPolicy.Network(named: name) else {
                            throw DecodingError.dataCorruptedError(
                                forKey: .network,
                                in: fields,
                                debugDescription: "unknown network level"
                            )
                        }
                        return level
                    }
                self = .sandbox(
                    SandboxSection(
                        write: try fields.decode([WireScope].self, forKey: .write).map(\.setting),
                        read: try fields.decodeIfPresent([WireScope].self, forKey: .read)?.map(\.setting) ?? [],
                        network: network
                    )
                )
        }
    }

    func encode(to encoder: any Encoder) throws {
        if case .thread(let record) = self {
            var fields = encoder.container(keyedBy: ThreadKeys.self)
            try fields.encode(Kind.thread, forKey: .type)
            try fields.encode(record.event.rawValue, forKey: .event)
            try fields.encode(record.id, forKey: .id)
            for (key, path) in Self.threadTexts { try fields.encodeIfPresent(record[keyPath: path], forKey: key) }
            try fields.encodeIfPresent(record.at?.description, forKey: .at)
            return
        }
        if case .sandbox(let section) = self {
            // @dl:accept -- explicit coding keeps the session format ours (ADR-0013); one container per record (AemiJSON #4)
            var fields = encoder.container(keyedBy: SandboxKeys.self)
            try fields.encode(Kind.sandbox, forKey: .type)
            try fields.encode(section.write.map(WireScope.init), forKey: .write)
            // Absent when unset, so a session without a read scope writes the record as before.
            if !section.read.isEmpty { try fields.encode(section.read.map(WireScope.init), forKey: .read) }
            try fields.encodeIfPresent(section.network?.description, forKey: .network)
            return
        }
        var container = encoder.container(keyedBy: CodingKeys.self)
        // @dl:accept -- explicit coding keeps the session format ours, not Swift's synthesized shape (ADR-0013)
        switch self {
            // @dl:accept -- explicit kind/value encoding is shared wire-format shape, not shared routing or session behavior
            case .header(let version):
                try container.encode(Kind.session, forKey: .type)
                try container.encode(version, forKey: .version)
            case .entry(let entry):
                try container.encode(Kind.entry, forKey: .type)
                try container.encode(entry.id.description, forKey: .id)
                try container.encodeIfPresent(entry.parentID?.description, forKey: .parent)
                try container.encode(WirePayload(value: entry.payload), forKey: .payload)
                // When it was recorded (roadmap 0239); an older ask reads past it, as a keyed container ignores a key it does not know.
                try container.encodeIfPresent(entry.recordedAt, forKey: .time)
            case .sandbox, .thread: break  // written above
            case .leaf(let id):
                try container.encode(Kind.leaf, forKey: .type)
                // An explicit null, so "start a new root" is distinguishable from a missing key.
                if let id {
                    try container.encode(id.description, forKey: .id)
                } else {
                    try container.encodeNil(forKey: .id)
                }
        }
    }
}
