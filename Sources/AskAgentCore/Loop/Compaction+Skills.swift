internal import AemiJSON
internal import AskAI

extension Compaction {
    /// The skills loaded in `entries` (calls to `skill` with a name), each once, in the order first loaded.
    static func loadedSkills(in entries: some Sequence<SessionEntry>) -> [String] {
        var names: [String] = []
        for entry in entries {
            guard case .response(let response, _) = entry.payload else { continue }
            for case .toolCall(_, let tool, let input) in response.blocks
            // @dl:accept -- coincidental JSON object string-field lookup shared in shape with AgentTool
            where ContextClearing.keptTools.contains(tool) {
                guard let document = try? AemiJSON.parse(input.bytes),
                    case .object(let root) = JSONValue(document.root),
                    case .string(let name)? = root["name"], !name.isEmpty, !names.contains(name)
                else { continue }
                names.append(name)
            }
        }
        return names
    }

    /// What follows a summary of `entries` when skills were loaded in them: their instructions leave with what is summarised, so
    /// the model is told which they were and to load them again if the work still needs them (the Agent Skills guide: a model that
    /// lost them goes on without them and does not know it). A line, not the bodies: most are not needed again.
    static func skillsNote(for entries: some Sequence<SessionEntry>) -> String? {
        let names = loadedSkills(in: entries)
        guard !names.isEmpty else { return nil }
        return "Skills loaded before this summary, whose instructions it does not hold: "
            + names.joined(separator: ", ") + ". Load them again with the skill tool before relying on them."
    }
}
