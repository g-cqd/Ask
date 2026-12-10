/// An agent definition (roadmap 0063 phase 3, ADR-0146): who a subagent is told it is, which of the subagent's tools it keeps, and
/// which model it would rather use.
public struct AgentDefinition: Sendable, Equatable {
    public let name: String
    public let description: String
    /// What the subagent is told before its task.
    public let instructions: String
    /// The tools it keeps, as written; none named narrows nothing. A name ask does not know grants nothing.
    public let tools: [ToolReference]
    /// Tools explicitly denied by the definition (`disallowedTools`, `disabled_tools`, or OpenCode `permission` denials).
    public let disallowedTools: [ToolReference]
    /// Whether another agent may invoke this definition automatically (`disable-model-invocation: true` turns it off).
    public let modelInvocable: Bool
    /// Preferred reasoning effort (`reasoning-effort`, `reasoningEffort`, `model_reasoning_effort`, or `effort`), if named.
    public let effort: String?
    /// Skills the definition asks to preload (`skills`), if any.
    public let skills: [String]
    public let models: ModelPreference
    public let file: String
    /// The file's path with links resolved, which trust is kept under; `file` when it was read from text.
    public var realFile: String = ""
    /// The SHA-256 of the file's bytes, which a project's definition is trusted as (roadmap 0063 phase 3).
    public var digest: String = ""
    public let diagnostics: [String]

    /// The definition in `text`, the file at `file`; nil when it gives neither a description nor a body to take one from.
    public static func read(file: String, text: String) -> AgentDefinition? {
        let isTOML = file.lowercased().hasSuffix(".toml")
        let head = DefinitionFile(parsing: text, isTOML: isTOML)
        // Codex and Vibe keep the instructions in a field; Markdown files keep them in the body.
        let written = head.text("developer_instructions", "instructions", "prompt") ?? head.body
        let instructions = written.trimmingWhitespace()
        guard let description = head.text("description") ?? SkillDiscovery.derivedDescription(instructions) else {
            return nil
        }
        let name = head.text("name") ?? Self.fallbackName(ofPath: file)
        let (tools, disallowed) = Self.parseTools(from: head)
        let unknown = (tools + disallowed).filter { $0.ask == nil }.map(\.token)
        var diagnostics = head.diagnostics
        if !unknown.isEmpty {
            diagnostics.append("tools ask does not know (kept, and grant nothing): \(unknown.joined(separator: ", "))")
        }
        let modelInvocable = !Self.isTrue(head.text("disable-model-invocation"))
        let effort = head.text("reasoning-effort", "model_reasoning_effort", "effort")?.lowercased()
        let skills = (head.value("skills")?.scalars ?? []).flatMap(ToolReference.split)
        return AgentDefinition(
            name: name,
            description: description,
            instructions: instructions,
            tools: tools,
            disallowedTools: disallowed,
            modelInvocable: modelInvocable,
            effort: effort,
            skills: skills,
            models: ModelPreference(head),
            file: file,
            diagnostics: diagnostics
        )
    }

    /// Reads allowed and denied tools across Claude (`tools`, `disallowedTools`), Copilot (`tools: ["*"]`), Vibe
    /// (`enabled_tools`, `disabled_tools`), Agy (`tools`), and OpenCode (`permission` allow/deny maps).
    private static func parseTools(from head: DefinitionFile) -> (allowed: [ToolReference], denied: [ToolReference]) {
        let rawAllowed = ToolReference.parse(head.value("tools", "enabled_tools"))
        // Copilot `tools: ["*"]` means all tools: no restriction and not an unknown tool name.
        var allowed = rawAllowed.contains { $0.token == "*" } ? [] : rawAllowed
        var denied = ToolReference.parse(head.value("disallowed-tools", "disabled_tools"))
        if case .map(let entries) = head.value("permission") {
            let defaultAllow = entries.first { $0.key == "*" }?.value.scalar?.lowercased() != "deny"
            var permAllowed: [DefinitionValue] = []
            var permDenied: [DefinitionValue] = []
            for entry in entries where entry.key != "*" {
                let decision = entry.value.scalar?.lowercased()
                if decision == "allow", !defaultAllow {
                    permAllowed.append(.text(entry.key))
                } else if decision == "deny" {
                    permDenied.append(.text(entry.key))
                }
            }
            if allowed.isEmpty, !permAllowed.isEmpty { allowed = ToolReference.parse(.list(permAllowed)) }
            if !permDenied.isEmpty { denied += ToolReference.parse(.list(permDenied)) }
        }
        return (allowed, denied)
    }

    private static func isTrue(_ text: String?) -> Bool {
        guard let text else { return false }
        return ["true", "yes", "1", "on"].contains(text.lowercased())
    }

    /// Fallback name from a path: parent directory for Agy's `<name>/agent.md`, otherwise the file name without suffix.
    static func fallbackName(ofPath path: String) -> String {
        let parts = path.split(separator: "/")
        let fileName = String(parts.last ?? "")
        if fileName.lowercased() == "agent.md", parts.count >= 2 {
            return String(parts[parts.count - 2])
        }
        return name(ofFile: fileName)
    }

    /// A file's name without what marks it a definition: `.agent.md` (Copilot), `.md`, `.toml` (Codex/Vibe).
    static func name(ofFile fileName: String) -> String {
        for suffix in [".agent.md", ".md", ".toml"] where fileName.lowercased().hasSuffix(suffix) {
            return String(fileName.dropLast(suffix.count))
        }
        return fileName
    }
}
