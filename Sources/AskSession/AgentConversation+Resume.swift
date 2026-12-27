internal import AemiKernel
internal import AskAgentCore
internal import AskTUI
internal import Foundation
internal import System

extension AgentConversation {
    /// Opens the replacement before releasing the old writer, so lookup/open/lock failure changes nothing.
    func resumeSession(arguments: String, update: @escaping @Sendable (ConversationUpdate) -> Void) async {
        guard !arguments.isEmpty else {
            for item in sessionPickerOpening() { update(item) }
            return
        }
        do {
            let path = try directory.resolve(arguments)
            let canonical = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
            let active = session.withLock { $0?.path }
            if let active,
                URL(fileURLWithPath: active).standardizedFileURL.resolvingSymlinksInPath().path == canonical
            {
                update(.notice("Already using session \((active as NSString).lastPathComponent).", isError: false))
                return
            }
            guard await maySwitchSession("resume", update: update) else { return }
            let replacement = SessionRecorder(
                try SessionFile.open(at: FilePath(path), keyring: SessionKeyAccess.keyring)
            )
            let preferCompressed = current.withLock { $0.settings.configuration.sessionCompression.value }
            SessionArchival.decompressForFollowUpIfNeeded(replacement, preferCompressed: preferCompressed)
            guard !Task.isCancelled else {
                report(AgentError.cancelled, to: update)
                return
            }
            await switchSession(to: replacement, update: update)
            if let notice = replacement.repairNotice { update(.notice(notice, isError: false)) }
            update(.notice("Resumed session \((replacement.path as NSString).lastPathComponent)", isError: false))
        } catch SessionFileError.inUse {
            update(.notice("Cannot resume \(arguments): this session is open in another ask.", isError: true))
        } catch SessionFileError.locked {
            update(
                .notice(
                    "Cannot resume \(arguments) here: it is encrypted. Quit, then `ask --resume \(arguments)` asks for its password.",
                    isError: true
                )
            )
        } catch {
            update(.notice("Cannot resume \(arguments): \(error)", isError: true))
        }
    }

    /// Preload startup choices: opening updates run before asynchronous effects are handled.
    func sessionPickerOpening() -> [ConversationUpdate] {
        let rows = sessionRows()
        guard !rows.isEmpty else { return [.notice("No sessions in this project yet.", isError: false)] }
        return [.choices(command: "resume", rows: rows), .fillDraft("/resume ")]
    }

    /// Searchable choices, newest first. Listing never opens a writer or selects a session.
    func sessionRows() -> [ChoiceRow] {
        let currentPath = session.withLock { $0?.path }
        let listed = directory.sessions()
        var cache = SessionSummaryCache(directoryPath: directory.path)
        let rows: [ChoiceRow] = listed.compactMap { item in
            let summary = cache.summary(for: item.path, keyring: SessionKeyAccess.keyring)
            // A thread's session is reached from main's (roadmap 0195).
            if summary?.isThread == true { return nil }
            let first =
                summary?.isLocked == true
                ? "locked" : summary?.described(limit: 80) ?? ""
            return ChoiceRow(
                label: item.name,
                detail: first,
                arguments: item.path,
                isCurrent: item.path == currentPath
            )
        }
        cache.save(retaining: Set(listed.map(\.name)))
        return rows
    }
}
