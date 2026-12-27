extension Configuration {
    /// One line per setting that differs from `previous`, with its new value and where that came from: what a
    /// reload tells the user.
    public func changes(from previous: Configuration) -> [String] {
        var lines: [String] = []
        func compare<Value: Sendable & Equatable>(_ name: String, _ old: Setting<Value>, _ new: Setting<Value>) {
            guard old != new else { return }
            lines.append("\(name): \(Self.show(old.value)) → \(Self.show(new.value)) (\(new.source))")
        }
        // @dl:disable all -- one compare per setting key: the change table is declarative data
        compare("model", previous.model, model)
        compare("provider", previous.provider, provider)
        compare("thinking", previous.thinking, thinking)
        compare("maxTurns", previous.maxTurns, maxTurns)
        compare("compactAt", previous.compactAt, compactAt)
        compare("keepAwake", previous.keepAwake, keepAwake)
        compare("keepDisplayAwake", previous.keepDisplayAwake, keepDisplayAwake)
        compare("sessionEncryption", previous.sessionEncryption, sessionEncryption)
        compare("sessionCompression", previous.sessionCompression, sessionCompression)
        compare("sessionCompressAfterDays", previous.sessionCompressAfterDays, sessionCompressAfterDays)
        compare("sessionPassword", previous.sessionPassword, sessionPassword)
        compare("taskScope", previous.taskScope, taskScope)
        compare("codemode", previous.codemode, codemode)
        // @dl:accept -- every configuration section is decoded, layered and compared by the same idiom; the keys are the data
        compare("credentials", previous.credentials, credentials)
        compare("approvals", previous.approvals, approvals)
        compare("modelScopes", previous.modelScopes, modelScopes)
        compare("hooks", previous.hooks, hooks)
        compare("threads", previous.threads, threads)
        compare("agents", previous.agents, agents)
        compare("jobs", previous.jobs, jobs)
        compare("gateway", previous.gateway, gateway)
        compare("basalt", previous.basalt, basalt)
        compare("openers", previous.openers, openers)
        compare("policy", previous.policy, policy)
        compare("sandbox", previous.sandbox, sandbox)
        compare("ui", previous.ui, ui)
        compare("skills", previous.skills, skills)
        compare("mcp", previous.mcp, mcp)
        compare("environment", previous.environment, environment)
        // @dl:enable all
        return lines
    }

    /// `maxTurns` with no limit (`"none"`, roadmap 0098): a count the loop never reaches.
    public static let noTurnLimit = Int.max

    /// The turn limit a run uses: uncapped (``noTurnLimit``) by default unless `maxTurns` is explicitly set.
    public func turnLimit(sandboxed _: Bool = true) -> Int {
        maxTurns.value
    }

    /// A turn limit as written: a whole number of at least 1, or `none`. Nil for anything else.
    public static func turnLimit(parsing text: String) -> Int? {
        if text == "none" { return noTurnLimit }
        return Int(text).flatMap { $0 >= 1 ? $0 : nil }
    }

    /// A turn limit as a file takes it: `null` for no limit.
    public static func describeTurns(_ turns: Int) -> String { turns == noTurnLimit ? "null" : String(turns) }

    private static func show<Value>(_ value: Value) -> String {
        if let turns = value as? Int, turns == noTurnLimit { return "null" }
        if let text = value as? String { return "\"\(text)\"" }
        if let optional = value as? String?, optional == nil { return "default" }
        if let optional = value as? String? { return "\"\(optional ?? "")\"" }
        return "\(value)"
    }
}
