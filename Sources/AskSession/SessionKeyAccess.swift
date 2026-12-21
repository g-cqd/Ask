internal import AemiKernel
internal import AskAI
package import AskAgentCore
internal import Darwin

/// The keys of encrypted sessions for this process (ADR-0138, roadmap 0182): decided once before the screen opens, then used by every
/// session the run makes, resumes or forks. Unlocked from the keychain when remembered, else with the password asked on the terminal,
/// the recovery code standing in for a forgotten one.
package enum SessionKeyAccess {
    private static let held = Lock<SessionKeyring?>(nil)
    private static let decided = Lock(SessionProtection.plain)

    package static var vault: SessionVault {
        SessionVault(stateRoot: SessionDirectory.stateRoot(environment: LaunchEnvironment.values))
    }
    /// How new sessions are kept this run.
    static var protection: SessionProtection { decided.withLock { $0 } }
    /// The keyring, once unlocked.
    package static var keyring: SessionKeyring? { held.withLock { $0 } }

    static func decide(_ protection: SessionProtection) {
        decided.withLock { $0 = protection }
        if let keyring = protection.keyring { held.withLock { $0 = keyring } }
    }

    static var canAsk: Bool { isatty(STDIN_FILENO) == 1 && isatty(STDOUT_FILENO) == 1 }

    private static func keychain() -> (any SecretStore)? { try? KeychainSecretStore() }

    /// The keyring: held already, remembered in the keychain, or opened with the password `asker` gets (three tries), then with the
    /// recovery code. Nil when there are no keys, nothing could open them, or there is no one to ask.
    package static func unlock(remember: Bool, asker: (any SetupInteraction)?) async -> SessionKeyring? {
        if let keyring { return keyring }
        let vault = vault
        guard vault.hasKeys else { return nil }
        if let store = keychain(), let remembered = vault.remembered(in: store) {
            held.withLock { $0 = remembered }
            return remembered
        }
        guard let terminal = asker else { return nil }
        for attempt in 1 ... 3 {
            guard let password = await terminal.ask("Password for your encrypted ask sessions:", secret: true),
                !password.isEmpty
            else { break }
            if let opened = try? vault.unlock(password: password) {
                return keep(opened, remember: remember, telling: terminal)
            }
            terminal.say(attempt < 3 ? "That is not the password." : "That is not the password either.")
        }
        guard
            let code = await terminal.ask("Your recovery code (empty to go on without these sessions):", secret: true),
            !code.isEmpty,
            let opened = try? vault.unlock(recoveryCode: code)
        else { return nil }
        terminal.say("Opened with the recovery code. Set a new password with `ask keys password`.")
        return keep(opened, remember: remember, telling: terminal)
    }

    /// New keys: a password typed twice, and the recovery code shown once.
    static func setUp(remember: Bool, asker: (any SetupInteraction)?) async -> SessionKeyring? {
        guard let terminal = asker else { return nil }
        terminal.say(
            "Choose a password for your ask sessions. Without it, or the recovery code ask shows next, they cannot be read."
        )
        var password: String?
        for _ in 1 ... 3 where password == nil {
            guard let first = await terminal.ask("Password:", secret: true), first.count >= 8 else {
                terminal.say("At least 8 characters.")
                continue
            }
            guard await terminal.ask("Again:", secret: true) == first else {
                terminal.say("The two did not match.")
                continue
            }
            password = first
        }
        guard let password else { return nil }
        let made: (keyring: SessionKeyring, recoveryCode: String)
        do { made = try vault.create(password: password) } catch {
            terminal.say("The keys could not be created: \(error)")
            return nil
        }
        await terminal.showOnce(
            """

            Your recovery code, shown this once. Keep it somewhere safe: it opens your sessions if you forget the password.

                \(made.recoveryCode)

            Press Return when it is kept.
            """
        )
        return keep(made.keyring, remember: remember, telling: terminal)
    }

    /// Holds `keyring` for this run and, when asked, keeps its key in the keychain; says so when the keychain refuses.
    private static func keep(_ keyring: SessionKeyring, remember: Bool, telling asker: any SetupInteraction)
        -> SessionKeyring
    {
        held.withLock { $0 = keyring }
        if remember, let store = keychain() {
            do { try vault.remember(keyring, in: store) } catch {
                asker.say(
                    "The key could not be kept in the keychain (\(error)); the password is asked again next time."
                )
            }
        }
        return keyring
    }
}
