import Testing

@testable import AskAgentCore

@Suite("The system prompt names every skill in a stable order, within a budget, and says how many a limit left out")
struct SkillAdvertisementTests {
    private func catalog(_ names: [String], extra: (SkillScratch) throws -> Void = { _ in }) throws -> (
        SkillScratch, SkillCatalog
    ) {
        let scratch = try SkillScratch()
        for name in names { try scratch.skill(name, in: ".agents/skills", description: "About \(name).") }
        return (scratch, scratch.discover(["user", "bundled"]))
    }

    @Test func `each skill is a line of name and description, after an instruction, and nothing else`() throws {
        let (_, catalog) = try catalog(["beta", "alpha"])
        let block = try #require(SkillAdvertisement.block(for: catalog))
        let lines = block.split(separator: "\n").map(String.init)
        #expect(lines.count == 3 && lines[0].hasPrefix("Skills are specialised instructions"))
        #expect(lines[1] == "- alpha: About alpha.")
        #expect(lines[2].hasPrefix("- beta: About beta."))
        #expect(block.contains("grants a permission"))
    }

    @Test func `the order is by name whatever order they were found in, and the bytes are the same twice`() throws {
        let scratch = try SkillScratch()
        // Found in the order agents, claude, codex: c, a, b. Listed by name: a, b, c.
        try scratch.skill("c", in: ".agents/skills")
        try scratch.skill("a", in: ".claude/skills")
        try scratch.skill("b", in: ".codex/skills")
        let catalog = scratch.discover(["user"])
        #expect(catalog.skills.map(\.name) == ["c", "a", "b"])
        let first = try #require(SkillAdvertisement.block(for: catalog))
        let names = first.split(separator: "\n").dropFirst().map { String($0.prefix(5)) }
        #expect(names == ["- a: ", "- b: ", "- c: "])
        #expect(SkillAdvertisement.block(for: scratch.discover(["user"])) == first)
    }

    @Test func `over the limit it keeps the first by precedence, lists them by name, and counts the rest`() throws {
        let (scratch, _) = try catalog([])
        for name in ["d", "c", "b", "a"] { try scratch.skill(name, in: ".agents/skills") }
        let catalog = scratch.discover(["user"])
        let block = try #require(SkillAdvertisement.block(for: catalog, limit: 2))
        let lines = block.split(separator: "\n")
        #expect(lines.count == 4 && lines.last?.contains("2 more skills are not listed here") == true)
        let listed: [String] = lines.dropFirst().prefix(2).map { (line: Substring) -> String in String(line.prefix(5)) }
        #expect(listed == listed.sorted())
        let one = try #require(SkillAdvertisement.block(for: catalog, limit: 3))
        #expect(one.contains("1 more skill is not listed here"))
        #expect(!(try #require(SkillAdvertisement.block(for: catalog, limit: 4))).contains("not listed"))
    }

    @Test func `a limit of zero lists none and still says they exist`() throws {
        let (_, catalog) = try catalog(["a", "b"])
        let block = try #require(SkillAdvertisement.block(for: catalog, limit: 0))
        #expect(block.split(separator: "\n").count == 2 && block.contains("2 more skills are not listed here"))
    }

    @Test func `bundled skills and skills that ask not to be offered are never listed`() throws {
        let scratch = try SkillScratch()
        try scratch.skill("shown", in: ".agents/skills")
        try scratch.skill("quiet", in: ".agents/skills", extra: "disable-model-invocation: true\n")
        try scratch.skill("builtin", in: ".gemini/antigravity-cli/builtin/skills")
        let block = try #require(SkillAdvertisement.block(for: scratch.discover(["user", "bundled"])))
        #expect(block.contains("- shown:") && !block.contains("quiet") && !block.contains("builtin"))
    }

    @Test(arguments: [15, 16, 17, 40, 120])
    func `every skill is named, however many there are`(_ count: Int) throws {
        let scratch = try SkillScratch()
        for index in 0 ..< count { try scratch.skill("item\(index)", in: ".agents/skills") }
        try scratch.skill("quiet", in: ".agents/skills", extra: "disable-model-invocation: true\n")
        let block = try #require(SkillAdvertisement.block(for: scratch.discover()))
        for index in 0 ..< count { #expect(block.contains("- item\(index)")) }
        #expect(!block.contains("- quiet") && !block.contains("not listed"))
    }

    @Test func `a budget too small for descriptions still names every skill`() throws {
        let (_, catalog) = try catalog(["alpha", "beta", "gamma"])
        let block = try #require(SkillAdvertisement.block(for: catalog, budget: 0))
        #expect(block.split(separator: "\n").dropFirst() == ["- alpha", "- beta", "- gamma"])
    }

    @Test func `over budget, the long descriptions are cut to one length and the short ones kept whole`() throws {
        let scratch = try SkillScratch()
        try scratch.skill("short", in: ".agents/skills", description: "Short.")
        try scratch.skill("long", in: ".agents/skills", description: String(repeating: "a", count: 600))
        try scratch.skill("longer", in: ".agents/skills", description: String(repeating: "b", count: 900))
        let catalog = scratch.discover()
        let block = try #require(SkillAdvertisement.block(for: catalog, budget: 500))
        let lines = block.split(separator: "\n").dropFirst().map(String.init)
        #expect(lines.reduce(0) { $0 + $1.count + 1 } <= 500, "the lines fit the budget")
        #expect(lines.contains("- short: Short."))
        let cut = lines.filter { $0.hasSuffix("…") }.map { $0.split(separator: ":", maxSplits: 1)[1].count }
        #expect(cut.count == 2 && Set(cut).count == 1, "both long ones cut to the same length: \(cut)")
        let whole = try #require(SkillAdvertisement.block(for: catalog, budget: 8_000))
        #expect(!whole.contains("…"), "the default budget keeps them whole")
    }

    @Test func `a shortened description keeps its Use-when clause`() {
        let text =
            "Runs a probe before acting on any claim, and records what it found in the diary for later sessions to "
            + "read. Use when adopting a belief about a toolchain."
        let short = SkillAdvertisement.shortened(text, to: 90)
        #expect(short.count <= 90 && short.hasSuffix("Use when adopting a belief about a toolchain."))
        #expect(short.hasPrefix("Runs a probe") && short.contains("… Use when"))
        #expect(SkillAdvertisement.shortened(text, to: 50) == "Use when adopting a belief about a toolchain.")
        #expect(SkillAdvertisement.shortened("No clause here, only a long sentence.", to: 12) == "No clause h…")
        #expect(SkillAdvertisement.useClause(in: "Use when first.") == nil, "a clause at the start is the whole text")
        #expect(SkillAdvertisement.useClause(in: "Tools for X; use with care. Y") == "use with care. Y")
        #expect(SkillAdvertisement.useClause(in: "Do not use when tired.") == nil, "only at a sentence's start")
    }

    @Test func `twenty-one skills of the owner's lengths fit the default budget whole`() throws {
        let scratch = try SkillScratch()
        for index in 0 ..< 21 {
            let description = String(repeating: "w", count: 220 + index * 4)
            try scratch.skill("skill-\(index)", in: ".agents/skills", description: description)
        }
        let block = try #require(SkillAdvertisement.block(for: scratch.discover()))
        #expect(!block.contains("…"))
    }

    @Test func `nothing to advertise is no block at all`() throws {
        let scratch = try SkillScratch()
        #expect(SkillAdvertisement.block(for: scratch.discover()) == nil)
        try scratch.skill("only-quiet", in: ".agents/skills", extra: "disable-model-invocation: true\n")
        #expect(SkillAdvertisement.block(for: scratch.discover()) == nil)
    }

    @Test func `a long description is cut at the spec's limit in the line and whole in the skill`() throws {
        let scratch = try SkillScratch()
        try scratch.skill("long", in: ".agents/skills", description: String(repeating: "word ", count: 400))
        let block = try #require(SkillAdvertisement.block(for: scratch.discover()))
        let expected = String(String(repeating: "word ", count: 205).prefix(Skill.listedTextLimit - 1)) + "…"
        #expect(block.hasSuffix("- long: \(expected)"))
    }
}
