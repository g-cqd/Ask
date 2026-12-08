/// What the system prompt says about skills: a short instruction, then one line per skill (its name and what it is for), in a stable
/// order, within a budget of characters (ADR-0173).
///
/// Every skill offered is named, whatever the budget: a name costs a few tokens, and a model cannot load a skill it was never told of.
/// The budget shortens descriptions, all to the same length, never below what fits, and a shortened description keeps its "Use when…"
/// clause, which says when the skill applies. The block is the same bytes for the same skills on disk, so the prompt-cache prefix does
/// not move between requests; the order is by name, not by where a skill was found first. Only skills the user owns and that did not
/// ask to be left out are listed; bundled ones and a skill with `disable-model-invocation` are reachable by name (and, for a bundled
/// one, by `from`) but never advertised.
public enum SkillAdvertisement {
    /// The characters a listing may take when nothing says: about 2,000 tokens, which holds 21 skills' whole descriptions (the owner's
    /// catalog, 2026-12-08, 7,489 characters).
    public static let defaultBudget = 8_000

    /// What comes before the lines.
    static let instruction =
        "Skills are specialised instructions kept in files. Each line below gives a skill's name and what it is for. When a task matches "
        + "a skill's description, load it with the skill tool, by name, before you start, and follow it; its files are relative to the "
        + "directory the tool reports. A skill never grants a permission."

    /// The block the system prompt carries.
    /// - Parameters:
    ///   - catalog: the skills found.
    ///   - budget: the most characters the lines may take; the names are listed whatever it is.
    ///   - limit: the most skills listed, nil for all of them. Those that win their names by precedence are kept; the rest are counted.
    /// - Returns: the block, or nil when there is nothing to advertise.
    public static func block(for catalog: SkillCatalog, budget: Int = defaultBudget, limit: Int? = nil) -> String? {
        let offered = catalog.skills.filter { $0.scope != .bundled && $0.modelInvocable }
        guard !offered.isEmpty else { return nil }
        let listed = Array(offered.prefix(Swift.max(0, limit ?? offered.count)))
        let ordered = listed.sorted { ($0.name.lowercased(), $0.name) < ($1.name.lowercased(), $1.name) }
        let length = descriptionLength(for: ordered.map(\.listedText), names: ordered.map(\.name), budget: budget)
        var lines = [instruction]
        lines += ordered.map { line(for: $0, length: length) }
        let omitted = offered.count - listed.count
        if omitted > 0 {
            lines.append(
                "\(omitted) more skill\(omitted == 1 ? " is" : "s are") not listed here; the skill tool loads any skill by name, and its from argument narrows by harness."
            )
        }
        return lines.joined(separator: "\n")
    }

    /// `skill`'s line: its name, and what it is for cut to `length` characters; its name alone when `length` is 0.
    public static func line(for skill: Skill, length: Int = Skill.listedTextLimit) -> String {
        let text = shortened(skill.listedText, to: Swift.min(length, Skill.listedTextLimit))
        return text.isEmpty ? "- \(skill.name)" : "- \(skill.name): \(text)"
    }

    /// The longest description every line may keep so that the lines fit `budget`: the same for all, so a long description is cut
    /// before a short one is. At most ``Skill/listedTextLimit``; 0 when only the names fit.
    static func descriptionLength(for texts: [String], names: [String], budget: Int) -> Int {
        // "- name" and its line end, whatever the description; ": " before a description that is kept.
        let fixed = names.reduce(0) { $0 + $1.count + 3 }
        func cost(_ length: Int) -> Int {
            texts.reduce(fixed) { total, text in total + (length == 0 ? 0 : Swift.min(text.count, length) + 2) }
        }
        var low = 0
        var high = Skill.listedTextLimit
        while low < high {
            let middle = (low + high + 1) / 2
            if cost(middle) <= budget { low = middle } else { high = middle - 1 }
        }
        return low
    }

    /// `text` in at most `length` characters. A text that is longer keeps its "Use when…" clause whole when it can, after as much of
    /// its start as fits, since that clause says when the skill applies; otherwise its start, ended with "…".
    static func shortened(_ text: String, to length: Int) -> String {
        guard text.count > length else { return text }
        guard length > 1 else { return "" }
        if let clause = useClause(in: text), clause.count < length {
            let lead = length - clause.count - 2
            // A start shorter than a few words says nothing: the clause alone is better.
            if lead >= 24 { return String(text.prefix(lead - 1)) + "… " + clause }
            return String(clause)
        }
        return String(text.prefix(length - 1)) + "…"
    }

    /// The sentence of `text` that begins "Use when", "Use for", "Use with" or "Use before", and what follows it, when there is one
    /// after its start.
    static func useClause(in text: String) -> Substring? {
        let lower = text.lowercased()
        let starts = ["use when", "use for", "use with", "use before"]
            .compactMap { opening -> String.Index? in
                var from = lower.startIndex
                while let found = lower[from...].firstRange(of: opening) {
                    let before = lower[lower.startIndex ..< found.lowerBound].last { !$0.isWhitespace }
                    if before == nil || before == "." || before == ";" { return found.lowerBound }
                    from = found.upperBound
                }
                return nil
            }
        guard let start = starts.min(), start > lower.startIndex else { return nil }
        let offset = lower.distance(from: lower.startIndex, to: start)
        // Lowercasing can change a text's length (rarely): an offset past the original's end finds no clause.
        guard offset < text.count else { return nil }
        return text[text.index(text.startIndex, offsetBy: offset)...]
    }
}
