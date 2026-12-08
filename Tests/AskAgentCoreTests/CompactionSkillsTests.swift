import AemiJSON
import AskAI
import Testing

@testable import AskAgentCore

/// A compaction summarises loaded skills away with the rest; its summary then names them, so the model knows to load them again.
@Suite("A summary names the skills whose instructions it summarised away")
struct CompactionSkillsTests {
    private func call(_ id: String, _ tool: String, _ input: String) throws -> SessionEntry {
        let response = AssembledResponse(
            id: id,
            model: "x",
            blocks: [.toolCall(id: id, name: tool, input: try JSONObject(validating: Array(input.utf8)))],
            stopReason: .toolUse,
            usage: TokenUsage(input: 1),
            unrecognized: []
        )
        return SessionEntry(id: EntryID(id), parentID: nil, payload: .response(response, rewrite: nil))
    }

    @Test func `the skills loaded by name are listed once each, in order; searches and other tools are not`() throws {
        let entries = [
            try call("a", "skill", #"{"name":"probe-before-adopting"}"#), try call("b", "skill", #"{"query":"ci"}"#),
            try call("c", "bash", #"{"name":"not-a-skill"}"#), try call("d", "skill", #"{"name":"ask-structure"}"#),
            try call("e", "skill", #"{"name":"probe-before-adopting"}"#)
        ]
        #expect(Compaction.loadedSkills(in: entries) == ["probe-before-adopting", "ask-structure"])
        let noted = AgentLoop.noting(entries[...], after: "SUMMARY")
        #expect(noted.hasPrefix("SUMMARY\n\nSkills loaded before this summary"))
        #expect(noted.contains("probe-before-adopting, ask-structure") && noted.contains("Load them again"))
    }

    @Test func `a summary with no skill loaded is as the model wrote it`() throws {
        let entries = [try call("a", "bash", #"{"command":"ls"}"#), try call("b", "skill", #"{"query":"x"}"#)]
        #expect(AgentLoop.noting(entries[...], after: "SUMMARY") == "SUMMARY")
    }
}
