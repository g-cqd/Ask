public import AskAI

/// ask's effective settings, and where each came from.
///
/// Layers, lowest to highest: built-in defaults, the user's `config.json`, a trusted project's
/// `.ask/config.json`, `ASK_*` environment variables, command-line flags. A higher layer replaces a key it
/// sets and leaves the others alone (ADR-0030).
public struct Configuration: Sendable, Equatable {
    /// Where a setting's value came from.
    public enum Source: Sendable, Equatable, CustomStringConvertible {
        case defaults
        case file(String)
        case environment(String)
        case flag(String)
        /// A command the user ran in this process, such as `/model`; nothing was written to a file.
        case command(String)
        /// The strict sandbox a resumed session recorded (roadmap 0042).
        case session
        /// A connection's model alias, named `connection/alias`.
        case alias(String)
        /// A document the organisation that manages this machine put there (ADR-0168): a requirement, which no other layer changes,
        /// or a default, which a person may.
        case managed(String, required: Bool)

        public var description: String {
            switch self {
                case .defaults: "default"
                case .file(let path): path
                case .environment(let name): "$\(name)"
                case .flag(let name): "--\(name)"
                case .command(let name): "\(name) (this run)"
                case .session: "this session's record"
                case .alias(let name): "alias \(name)"
                case .managed(let path, let required):
                    "\(path) (\(required ? "required by your organisation" : "your organisation's default"))"
            }
        }
    }

    /// One setting's value and where it came from.
    public struct Setting<Value: Sendable & Equatable>: Sendable, Equatable {
        public var value: Value
        public var source: Source
    }

    public var model: Setting<String?>
    public var provider: Setting<String?>
    public var thinking: Setting<ThinkingLevel>
    public var maxTurns: Setting<Int>
    public var compactAt: Setting<CompactionThreshold>
    public var sandbox: Setting<SandboxSection>
    public var ui: Setting<UISection>
    public var skills: Setting<SkillsSection>
    public var mcp: Setting<MCPSection>
    public var environment: Setting<EnvironmentSection>
    /// What ask keeps awake while it works (roadmap 0090): the Mac, by default, so a long turn is not cut short by idle sleep.
    public var keepAwake = Setting(value: KeepAwakeMode.working, source: .defaults)
    /// `keepDisplayAwake`: the display stays on too while ask keeps the Mac awake (roadmap 0154).
    public var keepDisplayAwake = Setting(value: false, source: .defaults)
    /// `sessionEncryption`, `sessionCompression` and `sessionPassword` (roadmap 0182): how new sessions are kept. Unset, encryption and
    /// the password follow the first-start answer (``SessionEncryptionPolicy``). A workspace's file overrides the user's either way.
    public var sessionEncryption = Setting(value: SessionEncryptionMode?.none, source: .defaults)
    public var sessionCompression = Setting(value: false, source: .defaults)
    /// Compress plain sessions older than this many days at startup (`0` disables auto-compression).
    public var sessionCompressAfterDays = Setting(value: SessionArchival.defaultAfterDays, source: .defaults)
    public var sessionPassword = Setting(value: SessionPasswordMode?.none, source: .defaults)
    /// `codemode` (roadmap 0012, ADR-0156): whether the model may run one script over the tools in place of many calls.
    public var codemode = Setting(value: true, source: .defaults)
    /// `taskScope` (roadmap 0179, ADR-0140): a task list for each session, or one for the workspace.
    public var taskScope = Setting(value: TaskScope.session, source: .defaults)
    // @dl:disable near-clone -- declarative default Setting properties share uniform Setting(value:source:) shape
    public var credentials = Setting(value: CredentialStorage.auto, source: .defaults)  // where keys are kept, 0110
    public var approvals = Setting(value: ApprovalsSection(), source: .defaults)  // which calls ask first, 0134
    public var modelScopes = Setting(value: [ModelScope](), source: .defaults)  // which providers serve here, 0094
    public var hooks = Setting(value: HooksSection(), source: .defaults)  // how long hooks keep a run going, 0192
    public var agents = Setting(value: AgentsSection(), source: .defaults)  // subagents, off by default, 0063
    public var openers = Setting(value: OpenersSection(), source: .defaults)  // what a clicked link opens with, 0216
    public var threads = Setting(value: ThreadsSection(), source: .defaults)  // how many threads, how deep, 0195
    public var jobs = Setting(value: JobsSection(), source: .defaults)  // how many finished jobs are kept, t232
    public var gateway = Setting(value: GatewaySection(), source: .defaults)  // ADR-0170
    public var basalt = Setting(value: BasaltSection(), source: .defaults)  // in-process Basalt local models
    public var policy = Setting(value: PolicySection(), source: .defaults)  // an organisation's alone, ADR-0168
    // @dl:enable near-clone
    /// Where each `ui` and `skills` key came from, by its dotted name; read through `source(ofKey:)`.
    var keySources: [String: Source] = [:]
    /// The keys an organisation requires (ADR-0168), written in full, each with the document that requires it.
    var requiredKeys: [String: String] = [:]

    /// Built-in defaults only.
    public static let defaults = Configuration(
        model: Setting(value: nil, source: .defaults),
        provider: Setting(value: nil, source: .defaults),
        thinking: Setting(value: .providerDefault, source: .defaults),
        maxTurns: Setting(value: noTurnLimit, source: .defaults),
        compactAt: Setting(value: .standard, source: .defaults),
        sandbox: Setting(value: SandboxSection(), source: .defaults),
        ui: Setting(value: UISection(), source: .defaults),
        skills: Setting(value: SkillsSection(), source: .defaults),
        mcp: Setting(value: MCPSection(), source: .defaults),
        environment: Setting(value: EnvironmentSection(), source: .defaults)
    )

    /// `self` with the single-valued keys `file` sets replaced; the sections are layered by ``applying(_:from:)``.
    private func applyingScalars(_ file: ConfigurationFile, from source: Source) -> Configuration {
        var next = self
        // @dl:accept -- one layer entry per key: the table is the data
        if let model = file.model { next.model = Setting(value: model, source: source) }
        // @dl:accept -- one layer entry per key: the table is the data
        if let provider = file.provider { next.provider = Setting(value: provider, source: source) }
        if let thinking = file.thinking { next.thinking = Setting(value: thinking, source: source) }
        if let turns = file.maxTurns { next.maxTurns = Setting(value: turns, source: source) }
        if let compactAt = file.compactAt { next.compactAt = Setting(value: compactAt, source: source) }
        // @dl:accept -- one layer entry per key: the table is the data
        if let keepAwake = file.keepAwake { next.keepAwake = Setting(value: keepAwake, source: source) }
        if let display = file.keepDisplayAwake { next.keepDisplayAwake = Setting(value: display, source: source) }
        next.layerSessions(file, from: source)
        if let credentials = file.credentials { next.credentials = Setting(value: credentials, source: source) }
        if let approvals = file.approvals { next.approvals = Setting(value: approvals, source: source) }
        if let scopes = file.modelScopes { next.modelScopes = Setting(value: scopes, source: source) }
        return next
    }

    /// `self` with every key `file` sets replaced, attributed to `source`.
    public func applying(_ file: ConfigurationFile, from source: Source) -> Configuration {
        var next = recordingKeySources(of: file, from: source).applyingScalars(file, from: source)
        // @dl:accept -- every configuration section is decoded, layered and compared by the same idiom; the keys are the data
        next.sandbox = next.sandbox.layered(file.sandbox, from: source)
        next.ui = next.ui.layered(file.ui, from: source)
        next.skills = next.skills.layered(file.skills, from: source)
        next.hooks = next.hooks.layered(file.hooks, from: source)
        next.threads = next.threads.layered(file.threads, from: source)
        next.agents = next.agents.layered(file.agents, from: source)
        next.openers = next.openers.layered(file.openers, from: source)
        next.jobs = next.jobs.layered(file.jobs, from: source)
        next.gateway = next.gateway.layered(file.gateway, from: source)
        next.basalt = next.basalt.layered(file.basalt, from: source)
        next.policy = next.policy.layered(file.policy, from: source)
        next.mcp = next.mcp.layered(file.mcp, from: source)
        next.environment = next.environment.layered(file.environment, from: source)
        return next
    }

    /// `self` with `ASK_MODEL`, `ASK_PROVIDER`, `ASK_THINKING`, `ASK_MAX_TURNS` and `ASK_COMPACT_AT` applied. A number that is
    /// not a whole number in range is ignored, and named in `problems`.
    public func applying(environment: [String: String], problems: inout [String]) -> Configuration {
        var next = self
        func text(_ name: String) -> String? { environment[name].flatMap { $0.isEmpty ? nil : $0 } }
        func whole(_ name: String, atLeast minimum: Int) -> Int? {
            guard let value = text(name) else { return nil }
            guard let number = Int(value), number >= minimum else {
                problems.append("$\(name) is \"\(value)\"; it must be a whole number of at least \(minimum); ignored")
                return nil
            }
            return number
        }
        if let model = text("ASK_MODEL") { next.model = Setting(value: model, source: .environment("ASK_MODEL")) }
        if let provider = text("ASK_PROVIDER") {
            next.provider = Setting(value: provider, source: .environment("ASK_PROVIDER"))
        }
        func parsed<Value>(_ name: String, _ parse: (String) -> Value?, must: String) -> Setting<Value>? {
            guard let value = text(name) else { return nil }
            guard let parsed = parse(value) else {
                problems.append("$\(name) is \"\(value)\"; it must be \(must); ignored")
                return nil
            }
            return Setting(value: parsed, source: .environment(name))
        }
        if let thinking = parsed("ASK_THINKING", ThinkingLevel.init(rawValue:), must: "one of \(ThinkingLevel.choices)")
        {
            next.thinking = thinking
        }
        if let mode = parsed(
            "ASK_SESSION_ENCRYPTION",
            SessionEncryptionMode.init(rawValue:),
            must: SessionEncryptionMode.choices
        ) {
            // A run that should not ask the first-start question, a script's, says so here (roadmap 0182).
            next.sessionEncryption = Setting(value: mode.value, source: mode.source)
        }
        if text("ASK_MAX_TURNS") == "none" {
            next.maxTurns = Setting(value: Self.noTurnLimit, source: .environment("ASK_MAX_TURNS"))
        } else if let turns = whole("ASK_MAX_TURNS", atLeast: 1) {
            next.maxTurns = Setting(value: turns, source: .environment("ASK_MAX_TURNS"))
        }
        if let threshold = parsed(
            "ASK_COMPACT_AT",
            CompactionThreshold.init(parsing:),
            must: CompactionThreshold.expected
        ) {
            next.compactAt = threshold
        }
        return next
    }

    /// `self` with the provider and model the user chose while ask was running. Both are replaced together: a
    /// model id means nothing without the provider that serves it.
    /// A provider or model the organisation requires is kept: the choice changes nothing (ADR-0168).
    public func applying(selectedProvider provider: String, model: String, command: String) -> Configuration {
        guard requirement(of: "model") == nil, requirement(of: "provider") == nil else { return self }
        var next = self
        next.provider = Setting(value: provider, source: .command(command))
        next.model = Setting(value: model, source: .command(command))
        return next
    }

    /// `self` with the flags the user gave. A nil flag was not given. `network` and `write` replace what the files
    /// set rather than narrowing it: a flag is the user, and only the user widens the sandbox.
    public func applying(
        model: String?,
        provider: String?,
        maxTurns: Int?,
        compactAt: CompactionThreshold?,
        network: SandboxPolicy.Network? = nil,
        write: PathSetting? = nil,
        read: PathSetting? = nil,
        thinking: ThinkingLevel? = nil
    ) -> Configuration {
        var next = self
        if network != nil || write != nil || read != nil {
            var section = next.sandbox.value
            if let network { section.network = network }
            if let write { section.write = [write] }
            if let read { section.read = [read] }
            // @dl:accept -- a heterogeneous per-key layer table with distinct origins; erasing value types to build a runtime table would lose its checks
            next.sandbox = Setting(value: section, source: .flag("network/write/read"))
        }
        // @dl:accept -- one flag, one layer entry, with its own origin; the same table as above
        if let model { next.model = Setting(value: model, source: .flag("model")) }
        if let provider { next.provider = Setting(value: provider, source: .flag("provider")) }
        if let thinking { next.thinking = Setting(value: thinking, source: .flag("thinking")) }
        if let maxTurns { next.maxTurns = Setting(value: maxTurns, source: .flag("max-turns")) }
        if let compactAt { next.compactAt = Setting(value: compactAt, source: .flag("compact-at")) }
        return next
    }
}
