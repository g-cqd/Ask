internal import AskAgentCore
internal import Foundation
internal import System

/// Which session a run writes to: a new one, the one written last (`--continue`), or a named one (`--resume`).
enum SessionChoice {
    case new
    case latest
    case named(String)

    /// The chosen session, opened and locked, or nil for a new one, which is created when first needed.
    /// `--continue` with no session here starts a new one, and says so through `note`.
    /// - Parameters:
    ///   - directory: the project's sessions.
    ///   - note: told when `--continue` found nothing to continue, and when the session had to be repaired.
    /// - Returns: the open session, or nil.
    func open(in directory: SessionDirectory, note: (String) -> Void) async -> SessionRecorder? {
        let path: String
        switch self {
            case .new: return nil
            case .latest:
                // The conversation written last, not a thread's session (roadmap 0195), which is reached from its main's.
                let listed = directory.sessions()
                var cache = SessionSummaryCache(directoryPath: directory.path)
                let latest = listed.first {
                    cache.summary(for: $0.path, keyring: SessionKeyAccess.keyring)?.isThread != true
                }
                cache.save(retaining: Set(listed.map(\.name)))
                guard let latest else {
                    note("No earlier session here; starting a new one.")
                    return nil
                }
                path = latest.path
            case .named(let query):
                do { path = try directory.resolve(query) } catch { fail("ask: \(error)", code: 66) }
        }
        do {
            let recorder: SessionRecorder
            do {
                recorder = SessionRecorder(try SessionFile.open(at: FilePath(path), keyring: SessionKeyAccess.keyring))
            } catch .locked {
                // Encrypted (ADR-0138): unlocked here, before the screen, on the terminal when the key is not remembered.
                let remember = SessionKeyAccess.vault.choice()?.remember ?? true
                guard
                    let keyring = await SessionKeyAccess.unlock(
                        remember: remember,
                        asker: SessionKeyAccess.canAsk ? TerminalSetupInteraction() : nil
                    )
                else {
                    fail("ask: \(path) is encrypted, and its keys could not be opened", code: 77)
                }
                recorder = SessionRecorder(try SessionFile.open(at: FilePath(path), keyring: keyring))
            }
            if let notice = recorder.repairNotice { note(notice) }
            return recorder
        } catch .inUse {
            fail("ask: this session is open in another ask: \(path)", code: 75)
        } catch {
            fail("ask: cannot open \(path): \(error)", code: 66)
        }
    }
}
