internal import Foundation

/// Where agent definitions are found (roadmap 0063 phase 3): bare Markdown files in each root, the first root's definition of a name
/// winning; a README is not one, and a file larger than a skill may be is not read.
public enum AgentDiscovery {
    /// The person's own definitions in `roots`, in order.
    public static func definitions(in roots: [String]) -> [AgentDefinition] {
        var names: Set<String> = []
        return roots.flatMap(read).filter { names.insert($0.name).inserted }
    }

    /// A project's definitions in `root`: those whose file, as its bytes are now, `trust` holds, and the rest. A project is text from a
    /// repository, so what it would have a subagent told counts only once the person has read and trusted it (`ask trust --agents`).
    public static func projectDefinitions(in root: String, trust: ProjectTrust) -> (
        trusted: [AgentDefinition], untrusted: [AgentDefinition]
    ) {
        var names: Set<String> = []
        let all = read(root).filter { names.insert($0.name).inserted }
        let trusted = all.filter { trust.standing(of: $0.realFile, digest: $0.digest) == .trusted }
        return (trusted, all.filter { trust.standing(of: $0.realFile, digest: $0.digest) != .trusted })
    }

    /// Every definition file directly in `root` (`*.md`, `*.toml`) or one folder down as `<name>/agent.md` (Antigravity),
    /// in name order, with its real path and digest.
    private static func read(_ root: String) -> [AgentDefinition] {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: root) else { return [] }
        let files: [String] = entries.sorted()
            .compactMap { entry in
                let path = root + "/" + entry
                if (entry.lowercased().hasSuffix(".md") || entry.lowercased().hasSuffix(".toml"))
                    && entry.lowercased() != "readme.md"
                {
                    return path
                }
                if SkillDiscovery.isDirectory(path) {
                    let nested = path + "/agent.md"
                    if FileManager.default.fileExists(atPath: nested) { return nested }
                }
                return nil
            }
        return files.compactMap { file -> AgentDefinition? in
            guard let data = FileManager.default.contents(atPath: file), data.count <= SkillDiscovery.maximumBytes,
                !data.contains(0),
                var definition = AgentDefinition.read(file: file, text: String(decoding: data, as: UTF8.self))
            else { return nil }
            definition.realFile = URL(fileURLWithPath: file).resolvingSymlinksInPath().path
            definition.digest = ProjectTrust.digest([UInt8](data))
            return definition
        }
    }
}
