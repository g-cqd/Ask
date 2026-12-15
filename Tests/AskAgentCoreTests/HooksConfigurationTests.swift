import Testing

@testable import AskAgentCore

/// The `hooks` section (roadmap 0192, ADR-0143): how many times hooks may continue one run. Only the person's own file sets it, since a
/// repository must not make runs go on longer.
@Suite("The hooks section limits continues, and only the person's file sets it")
struct HooksConfigurationTests {
    private func parse(_ text: String, project: Bool = false) throws(ConfigurationError) -> ConfigurationFile {
        try ConfigurationFile.parse(Array(text.utf8), path: "c.json", isProject: project)
    }

    @Test func `the file reads maxContinues, and zero turns continuing off`() throws {
        #expect(try parse("{hooks:{maxContinues:5}}").hooks == HooksSection(maxContinues: 5))
        #expect(try parse("{hooks:{maxContinues:0}}").hooks?.maxContinues == 0)
    }

    @Test func `unset, hook continues are uncapped`() {
        #expect(Configuration.defaults.hooks.value.continues == HooksSection.defaultMaxContinues)
        #expect(HooksSection.defaultMaxContinues == Int.max)
        let settings = AgentSettings(model: "m", maximumTokens: 1, systemPrompt: [], maximumTurns: 1)
        #expect(HooksSection.defaultMaxContinues == settings.maximumHookContinues)
    }

    @Test
    func `an unknown key, a negative count and a wrong type are refused by name, while null and large counts work`()
        throws
    {
        #expect(throws: ConfigurationError.self) { try parse("{hooks:{claude:true}}") }
        #expect(throws: ConfigurationError.self) { try parse("{hooks:{maxContinues:-1}}") }
        #expect(try parse("{hooks:{maxContinues:500}}").hooks?.continues == 500)
        #expect(try parse("{hooks:{maxContinues:null}}").hooks?.continues == HooksSection.defaultMaxContinues)
        #expect(throws: ConfigurationError.self) { try parse("{hooks:{maxContinues:'3'}}") }
    }

    @Test func `a project's file may not set it`() {
        #expect(throws: ConfigurationError.self) { try parse("{hooks:{maxContinues:1}}", project: true) }
    }

    @Test func `the check and its deadline are read, from a trusted project's file too`() throws {
        let file = try parse("{hooks:{check:'swift test',checkTimeout:300}}", project: true)
        #expect(file.hooks == HooksSection(check: "swift test", checkTimeout: 300))
        #expect(HooksSection().checkSeconds == 600 && HooksSection(checkTimeout: 30).checkSeconds == 30)
        #expect(try parse("{hooks:{checkTimeout:600}}").hooks?.checkTimeout == 600)
    }

    @Test func `a blank check, or a deadline outside 1 to 600 seconds, is refused`() {
        #expect(throws: ConfigurationError.outOfRange(path: "c.json", key: "hooks.check", reason: "must be a command"))
        {
            try parse("{hooks:{check:'  '}}")
        }
        for seconds in [0, 601] {
            #expect(
                throws: ConfigurationError.outOfRange(
                    path: "c.json",
                    key: "hooks.checkTimeout",
                    reason: "must be from 1 to 600 seconds"
                )
            ) { try parse("{hooks:{checkTimeout:\(seconds)}}") }
        }
        #expect(throws: ConfigurationError.self) { try parse("{hooks:{check:true}}") }
    }

    @Test func `a layer that sets it wins, one that does not leaves it`() {
        var file = ConfigurationFile()
        file.hooks = HooksSection(maxContinues: 7)
        let user = Configuration.defaults.applying(file, from: .file("user"))
        #expect(user.hooks.value.continues == 7 && user.hooks.source == .file("user"))
        file.hooks = HooksSection()
        let next = user.applying(file, from: .file("other"))
        #expect(next.hooks.value.continues == 7)
        file.hooks = HooksSection(check: "make test")
        let checked = next.applying(file, from: .file("project"))
        #expect(checked.hooks.value == HooksSection(maxContinues: 7, check: "make test"))
        file.hooks = HooksSection(checkTimeout: 5)
        #expect(
            checked.applying(file, from: .file("later")).hooks.value
                == HooksSection(maxContinues: 7, check: "make test", checkTimeout: 5)
        )
    }

    @Test func `the file says it sets hooks, and a change is reported`() throws {
        let file = try parse("{hooks:{maxContinues:2}}")
        #expect(file.sets("hooks") && !ConfigurationFile().sets("hooks"))
        let changed = Configuration.defaults.applying(file, from: .file("user"))
        #expect(changed.changes(from: .defaults).contains { $0.contains("hooks") })
    }
}
