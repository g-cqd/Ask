// @dl:disable near-clone -- ArgumentParser subcommands share uniform shape across Sources/ask/
internal import ArgumentParser
internal import AskAgentCore
internal import AskSession
internal import Foundation

/// `ask extensions`: list, approve, revoke, and configure out-of-process Ask extensions in `~/.config/ask/extensions`.
struct ExtensionsCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "extensions",
        abstract: "Manage native out-of-process Ask extensions, scopes, and settings.",
        subcommands: [List.self, Approve.self, Enable.self, Disable.self, Revoke.self, SetSetting.self],
        defaultSubcommand: List.self
    )

    static func openStoreAndFind(_ id: String) throws -> (AskExtensionStore, DiscoveredAskExtension) {
        let store = AskExtensionStore(configDirectory: askConfigDirectory())
        guard let ext = store.discover().first(where: { $0.id == id }) else {
            throw ValidationError("Extension '\(id)' not found in \(store.directoryURL.path)")
        }
        return (store, ext)
    }

    struct List: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "List discovered extensions, pins, scopes, and settings."
        )

        func run() {
            let store = AskExtensionStore(configDirectory: askConfigDirectory())
            let discovered = store.discover()
            let grants = store.loadGrants()
            if discovered.isEmpty {
                print("No extensions found in \(store.directoryURL.path)")
                return
            }
            for ext in discovered {
                let grant = grants[ext.id]
                let status = Self.statusLabel(ext: ext, grant: grant)
                print("\(ext.id)  v\(ext.manifest.version)  [\(status)]  \(ext.manifest.displayName)")
                if !ext.manifest.summary.isEmpty { print("  \(ext.manifest.summary)") }
                let requested = ext.manifest.requestedScopes.map(\.rawValue).sorted().joined(separator: ", ")
                print("  requested: \(requested)")
                if let grant {
                    let granted = grant.grantedScopes.map(\.rawValue).sorted().joined(separator: ", ")
                    print("  granted:   \(granted)")
                }
                let settings = store.effectiveSettings(for: ext, grant: grant)
                if !settings.isEmpty {
                    let rendered = settings.keys.sorted().map { "\($0)=\(settings[$0] ?? "")" }.joined(separator: ", ")
                    print("  settings:  \(rendered)")
                }
            }
        }

        private static func statusLabel(ext: DiscoveredAskExtension, grant: AskExtensionGrant?) -> String {
            guard let grant else { return "unapproved" }
            if !grant.enabled { return "disabled" }
            return grant.pinnedExecutableSHA256 == ext.executableSHA256
                ? "enabled" : "tampered (SHA-256 mismatch — re-approve)"
        }
    }

    struct Approve: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Approve an extension, pinning its SHA-256 and scopes."
        )

        @Argument(help: "The extension id to approve.")
        var id: String

        @Option(
            name: .customLong("scopes"),
            help: "Comma-separated scopes to grant (default: all non-elevated requested scopes)."
        )
        var scopes: String?

        @Flag(
            name: .customLong("all-scopes"),
            help: "Grant every scope requested in extension.json, including sensitive ones."
        )
        var allScopes = false

        func run() throws {
            let (store, ext) = try ExtensionsCommand.openStoreAndFind(id)
            let chosen: Set<AskExtensionScope>
            if let scopes {
                let parsed = try scopes.split(separator: ",")
                    .map { raw -> AskExtensionScope in
                        let trimmed = raw.trimmingCharacters(in: .whitespaces)
                        guard let scope = AskExtensionScope(rawValue: trimmed) else {
                            throw ValidationError("Unknown scope '\(trimmed)'")
                        }
                        return scope
                    }
                chosen = Set(parsed)
            } else if allScopes {
                chosen = Set(ext.manifest.requestedScopes)
            } else {
                chosen = Set(ext.manifest.requestedScopes.filter { $0.tier != .elevated })
            }
            let grant = try store.approve(ext, scopes: chosen, enabled: true)
            print("Approved \(ext.id) (sha256: \(grant.pinnedExecutableSHA256.prefix(12))…)")
            print("Granted scopes: \(grant.grantedScopes.map(\.rawValue).sorted().joined(separator: ", "))")
        }
    }

    struct Enable: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Re-enable a paused extension.")

        @Argument(help: "The extension id to enable.")
        var id: String

        func run() throws {
            try AskExtensionStore(configDirectory: askConfigDirectory()).setEnabled(true, for: id)
            print("Enabled \(id)")
        }
    }

    struct Disable: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Pause an approved extension without losing its scopes or settings."
        )

        @Argument(help: "The extension id to disable.")
        var id: String

        func run() throws {
            try AskExtensionStore(configDirectory: askConfigDirectory()).setEnabled(false, for: id)
            print("Disabled \(id)")
        }
    }

    struct Revoke: ParsableCommand {
        static let configuration = CommandConfiguration(abstract: "Revoke trust and disable an extension.")

        @Argument(help: "The extension id to revoke.")
        var id: String

        func run() throws {
            let store = AskExtensionStore(configDirectory: askConfigDirectory())
            try store.revoke(id: id)
            print("Revoked \(id)")
        }
    }

    struct SetSetting: ParsableCommand {
        static let configuration = CommandConfiguration(
            commandName: "set",
            abstract: "Set a typed setting value for an approved extension."
        )

        @Argument(help: "Extension id, setting key, and value (e.g. `ask extensions set my-ext strict false`).")
        var values: [String] = []

        func run() throws {
            guard values.count == 3 else {
                throw ValidationError("Usage: ask extensions set <id> <key> <value>")
            }
            let (id, key, value) = (values[0], values[1], values[2])
            let (store, ext) = try ExtensionsCommand.openStoreAndFind(id)
            try store.setSetting(key, value: value, for: ext)
            print("Set \(id).\(key) = \(value)")
        }
    }
}
