internal import Foundation

/// What a session listing says about one session: how it began, and how many prompts it holds.
public struct SessionSummary: Sendable, Equatable {
    /// The user's first prompt, if any.
    public let firstPrompt: String?
    /// The conversation's name (note n60), if it was named.
    public let name: String?
    /// The user's prompts; ask's own continuation requests are not counted.
    public let prompts: Int

    /// How a session list describes it in at most `limit` characters, on one line: its name, then its first prompt when distinct.
    public func described(limit: Int) -> String {
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPrompt = firstPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts: [String]
        if let cleanName, !cleanName.isEmpty, let cleanPrompt, !cleanPrompt.isEmpty {
            let singleLinePrompt = cleanPrompt.replacing("\n", with: " ")
            parts =
                cleanName.caseInsensitiveCompare(singleLinePrompt) == .orderedSame
                ? [cleanName]
                : [cleanName, cleanPrompt]
        } else {
            parts = [cleanName, cleanPrompt].compactMap { $0 }.filter { !$0.isEmpty }
        }
        return SessionOutline.oneLine(parts.joined(separator: " · "), limit: limit)
    }

    /// Whether the session is encrypted and could not be read: no keys were given, or not its keys.
    public let isLocked: Bool
    /// Whether it is a thread's session (roadmap 0195), which `/resume` does not list: its conversation is reached from main's.
    public let isThread: Bool

    /// The summary of `tree`'s active branch.
    public init(_ tree: SessionTree) {
        let prompts = tree.activeBranch()
            .compactMap { entry -> String? in
                guard case .user(let text, _) = entry.payload, let person = PersonPrompt.extract(from: text) else {
                    return nil
                }
                return SkillInvocation.shown(person)
            }
        firstPrompt = prompts.first
        name = tree.conversationName
        self.prompts = prompts.count
        isLocked = false
        isThread = tree.threads.contains { $0.event == .identity }
    }

    init(firstPrompt: String?, name: String?, prompts: Int, isLocked: Bool, isThread: Bool) {
        self.firstPrompt = firstPrompt
        self.name = name
        self.prompts = prompts
        self.isLocked = isLocked
        self.isThread = isThread
    }

    init(locked: Void) {
        firstPrompt = nil
        name = nil
        prompts = 0
        isLocked = true
        isThread = false
    }

    /// The summary of the session at `path`, read without opening it, so a session in use can still be listed; nil when the file cannot be
    /// read or is not a session. An encrypted session is read with `keyring`, and is ``isLocked`` without it.
    public init?(readingFrom path: String, keyring: SessionKeyring? = nil) {
        switch Self.fastScan(path: path, keyring: keyring) {
            case .resolved(let summary, _):
                guard let summary else { return nil }
                self = summary
                return
            case .fallback:
                break
        }
        guard let data = FileManager.default.contents(atPath: path) else { return nil }
        let bytes = [UInt8](data)
        guard bytes.starts(with: FrameFormat.magic) else {
            guard let recovered = try? SessionLog.recover(bytes) else { return nil }
            self.init(recovered.tree)
            return
        }
        guard let header = try? FramedHeader.parse(bytes) else { return nil }
        var key: FileKey?
        if header.encrypted {
            guard let keyring, let opened = try? keyring.fileKey(envelope: header.envelope) else {
                self.init(locked: ())
                return
            }
            key = opened
        }
        guard let read = try? FramedReader.read(bytes, key: key?.key),
            let recovered = try? SessionLog.recover(read.records.flatMap { $0 + [0x0A] })
        else { return nil }
        self.init(recovered.tree)
    }
}
