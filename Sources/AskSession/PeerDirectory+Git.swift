internal import AskAgentCore
internal import Foundation

extension PeerDirectory {
    /// Resolves git's shared common dir (so two worktrees of the same repository share one trust zone), or nil outside git.
    static func gitCommonDirectory(for workspace: String) -> String? {
        let canonical = CanonicalPath.of(workspace, relativeTo: "/") ?? workspace
        let dotGit = canonical + "/.git"
        var isDir = ObjCBool(false)
        guard FileManager.default.fileExists(atPath: dotGit, isDirectory: &isDir) else { return nil }
        if isDir.boolValue {
            return CanonicalPath.of(dotGit, relativeTo: "/") ?? dotGit
        }
        guard let content = try? String(contentsOfFile: dotGit, encoding: .utf8),
            let first = content.split(whereSeparator: \.isNewline).first,
            first.hasPrefix("gitdir:")
        else { return nil }
        let rawGitDir = first.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        let resolvedGitDir = CanonicalPath.of(rawGitDir, relativeTo: canonical) ?? rawGitDir
        let commondirFile = resolvedGitDir + "/commondir"
        if let rel = try? String(contentsOfFile: commondirFile, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        {
            return CanonicalPath.of(rel, relativeTo: resolvedGitDir) ?? resolvedGitDir
        }
        return resolvedGitDir
    }
}
