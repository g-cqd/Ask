/// A skill found on disk, read permissively. Everything in it is what a file said; nothing is a promise about what the skill does.
public struct Skill: Sendable, Equatable {
    public let name: String
    public let description: String
    /// More on when to use it (`when_to_use`, Claude Code's key), listed after the description; nil when the head has none.
    public let whenToUse: String?
    /// The skill file where it was found (possibly through a symlink).
    public let file: String
    /// The skill file with every symlink resolved: what two paths to one skill have in common.
    public let realFile: String
    /// The directory the skill's bundled files are relative to.
    public let directory: String
    public let source: String
    public let scope: SkillScope
    /// False when the skill asked not to be offered to the model on its own (`disable-model-invocation`); the user can still invoke it.
    public let modelInvocable: Bool
    /// The tools it names (`allowed-tools`, `tools`), as written and as ask reads them. Shown, never honoured: a skill grants nothing.
    public let tools: [ToolReference]
    public let disallowedTools: [ToolReference]
    /// The models it prefers, if it says (Claude's skills may).
    public let models: ModelPreference
    /// The other keys its head carries, as written.
    public let otherKeys: [String]
    /// What was noticed and tolerated while reading it.
    public let diagnostics: [String]
    /// The SHA-256 of the file's bytes, so two copies of one skill are one.
    public let digest: String

    /// The most characters of a skill's text a listing or a search result shows: the Agent Skills spec's longest description.
    public static let listedTextLimit = 1_024

    /// What a listing says the skill is for: its description, then its `when_to_use`.
    public var listedText: String {
        guard let whenToUse, !whenToUse.isEmpty else { return description }
        return description + " " + whenToUse
    }
}
