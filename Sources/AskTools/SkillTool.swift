public import AskAI
public import AskAgentCore
internal import Foundation

/// `skill`: a skill's full instructions, by name (roadmap 0061).
///
/// Small catalogs are listed in the instructions; larger ones are searched here without loading bodies. Loading by name returns an ordinary
/// tool result, so a resumed session replays it and no session record had to change. The tool takes **no path**: a name finds a skill the discovery
/// already found in a harness's directory, and `from` can only narrow to harnesses, never name a place. A skill grants no permission.
public struct SkillTool: ArgumentTool {
    /// `from` as a model writes it: a string of words, or a list of them.
    public struct Words: Decodable, Sendable {
        let list: [String]

        public init(from decoder: any Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let one = try? container.decode(String.self) {
                list = one.split(whereSeparator: { $0 == "," || $0.isWhitespace }).map(String.init)
            } else {
                list = try container.decode([String].self)
            }
        }
    }

    public struct Arguments: Decodable, Sendable {
        let name: String?
        let query: String?
        let from: Words?
    }

    public let definition = ToolDefinition(
        name: "skill",
        description: """
            Load a skill's instructions by name, or search the skills with query.
            A search shows the 8 best, each with its name, what it is for and where it comes from; an empty one lists every name.
            """
    ) {
        // @dl:accept -- a tool declares its arguments and what each says through one builder: the lists are data
        ToolProperty.string("name", minLength: 1).described("The skill to load. Not with query.").optional
        ToolProperty.string("query")
            .described("Words from the task to search names and descriptions for; empty lists every name.").optional
        ToolProperty.string("from")
            .described("Only these sources or scopes, space-separated.").optional
    }

    /// The most matches a search shows.
    static let shownMatches = 8

    private let shelf: SkillShelf

    /// - Parameters:
    ///   - catalog: the skills found, which this tool serves and never adds to.
    ///   - knownSources: the harness ids that exist, so a word in `from` can be told from a mistake.
    public init(catalog: SkillCatalog, knownSources: [String]) {
        shelf = SkillShelf(catalog: catalog, knownSources: knownSources)
    }

    /// A tool serving what `shelf` holds when it is called, which the session replaces as the person trusts more.
    public init(shelf: SkillShelf) {
        self.shelf = shelf
    }

    public func run(_ arguments: Arguments, in context: ToolContext) async throws(ToolFailure) -> ToolOutput {
        let catalog = shelf.catalog
        let selection = SkillSelection(tokens: arguments.from?.list ?? [], knownSources: shelf.knownSources)
        guard let name = arguments.name else {
            let query = arguments.query ?? ""
            let found = catalog.search(query, selection: selection)
            let note =
                selection.unknown.isEmpty ? "" : "\nIgnored in from: \(selection.unknown.joined(separator: ", "))"
            guard !found.isEmpty else {
                return ToolOutput("No skill matches. Try other words or an empty query to browse." + note)
            }
            guard query.contains(where: { $0.isLetter || $0.isNumber }) else {
                // Every name: a few tokens each, and the words to search with.
                return ToolOutput(
                    "\(found.count) skill\(found.count == 1 ? "" : "s"):\n"
                        + found.map { "- \($0.name)" }.joined(separator: "\n")
                        + "\nSearch with words from a task, or load one with skill(name: …)." + note
                )
            }
            let shown = found.prefix(Self.shownMatches)
            let lines = shown.map { skill in
                SkillAdvertisement.line(for: skill) + " (\(skill.source), \(skill.scope.rawValue))"
            }
            let more = found.count - shown.count
            let rest = more > 0 ? "\n\(more) more match; add words to narrow." : ""
            return ToolOutput(
                lines.joined(separator: "\n") + rest + "\nLoad full instructions with skill(name: …)." + note
            )
        }
        guard arguments.query == nil else { return .error("Supply name to load or query to search, not both.") }
        switch catalog.find(name, selection: selection) {
            case .found(let skill):
                return load(skill, unknownWords: selection.unknown)
            case .onlyWhenAsked(let skill):
                return .error("The skill \"\(skill.name)\" is only loaded when the user asks for it.")
            case .missing(let suggestions):
                let hint =
                    suggestions.isEmpty
                    ? "No skills are available." : "Available: \(suggestions.joined(separator: ", "))."
                let words =
                    selection.unknown.isEmpty
                    ? "" : " Not a harness or a scope, so ignored: \(selection.unknown.joined(separator: ", "))."
                return .error("No skill is called \"\(name)\". \(hint)\(words)")
        }
    }

    private func load(_ skill: Skill, unknownWords: [String]) -> ToolOutput {
        let note = unknownWords.isEmpty ? nil : "Ignored in from: \(unknownWords.joined(separator: ", "))"
        do {
            return ToolOutput(try SkillContents.load(skill, note: note))
        } catch {
            return .error(error.reason)
        }
    }
}
