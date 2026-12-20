internal import ArgumentParser
internal import AskAI
internal import AskAgentCore
internal import AskApple
internal import AskBasalt
internal import AskSession
internal import Foundation

/// `ask models NAME`: read a connection's or provider's model list afresh, and keep it for the runs that follow.
struct ModelsCommand: AsyncParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "models",
        abstract: "List the models a connection or provider offers, with the limits it states."
    )

    @Argument(help: "codex, agy, apple, anthropic (or claude), a named connection, or an OpenAI-compatible provider.")
    var connection = ProviderSettings.codex

    @Flag(name: .long, help: "Also list the models the ui.onlyUsefulModels setting hides, with the reason.")
    var all = false

    func run() async throws {
        let environment = LaunchEnvironment.values
        let named = connection == "claude" ? ProviderSettings.anthropic : connection
        // A command of the terminal, about the folder it was typed in.
        let project = FileManager.default.currentDirectoryPath
        if let scope = ModelScopeGate.current(project: project, environment: environment), !scope.allows(named) {
            fail("ask: \(scope.refusal(of: named))", code: 78)
        }
        do {
            let now = Date().timeIntervalSince1970
            if let record = try registered(connection, environment: environment) {
                switch record.provider {
                    case .codex: try await show(codex: record, now: now)
                    case .anthropic: try await show(anthropic: record, environment: environment, now: now)
                    case .agy: try await showAgy(record: record, now: now)
                    case .copilot:
                        let models = try await ModelDiscovery.copilot(environment: environment, connection: record)
                            .models(now: now, refresh: true)
                        ModelTable.print(CatalogSnapshot(models: models), defaultFirst: true, showAll: all)
                        try printAliases(of: record)
                    case .mistralVibe:
                        let models = try await ModelDiscovery.mistralVibe(environment: environment, connection: record)
                            .models(now: now, refresh: true)
                        ModelTable.print(CatalogSnapshot(models: models), defaultFirst: false, showAll: all)
                        try printAliases(of: record)
                }
            } else if connection == ProviderSettings.codex {
                try await show(codex: nil, now: now)
            } else if connection == ProviderSettings.agy {
                try await showAgy(record: nil, now: now)
            } else if connection == CopilotProtocol.name {
                let models = try await ModelDiscovery.copilot(environment: environment).models(now: now, refresh: true)
                ModelTable.print(CatalogSnapshot(models: models), defaultFirst: true, showAll: all)
            } else if connection == MistralVibeProtocol.name {
                let models = try await ModelDiscovery.mistralVibe(environment: environment)
                    .models(now: now, refresh: true)
                ModelTable.print(CatalogSnapshot(models: models), defaultFirst: false, showAll: all)
            } else if connection == ProviderSettings.apple {
                showApple()
            } else if connection == ProviderSettings.basalt {
                showBasalt(environment: environment)
            } else if [ProviderSettings.anthropic, "claude"].contains(connection) {
                try await show(anthropic: nil, environment: environment, now: now)
            } else {
                try await show(provider: connection, environment: environment, now: now)
            }
        } catch { fail("ask: \(error)", code: ModelDiscovery.exitCode(for: error)) }
    }

    /// The registered connection called `name`, nil when none is: the name is then a provider's.
    private func registered(_ name: String, environment: [String: String]) throws -> ConnectionRecord? {
        guard !ProviderSettings.reservedNames.contains(name),
            let canonical = ConnectionRecord.canonical(name)
        else { return nil }
        let listing = try NamedConnections.registry(environment: environment).list()
        NamedConnections.report(listing.notices)
        return listing.records.first { $0.name == canonical }
    }

    /// Apple's one on-device model, with the window the system reports and why it cannot answer when it cannot.
    private func showApple() {
        ModelTable.print(CatalogSnapshot(models: [AppleModel.catalogEntry]), defaultFirst: true, showAll: all)
        if let variant = AppleModel.variantName { print("Variant on this Mac: \(variant).") }
        if case .unavailable(let reason) = AppleModel.availability() { print("Unavailable now: \(reason).") }
    }

    /// Local Basalt models configured in `config.json` (`basalt.models`) or discovered in `basalt.modelsDir`.
    private func showBasalt(environment: [String: String]) {
        let path = askConfigDirectory(environment: environment) + "/config.json"
        let section = (try? ConfigurationFile.load(path))?.basalt ?? BasaltSection()
        let models = BasaltCatalog.models(for: section)
        if models.isEmpty {
            print(
                "No local Basalt models found. Add entries to `basalt.models` in \(path) or place .gguf / MLX models in \(section.resolvedModelsDirectory.path)."
            )
            return
        }
        ModelTable.print(CatalogSnapshot(models: models), defaultFirst: true, showAll: all)
    }

    private func show(codex record: ConnectionRecord?, now: Double) async throws {
        let snapshot =
            try await ModelDiscovery.codex(environment: LaunchEnvironment.values, connection: record)
            .models(now: now, refresh: true)
        ModelTable.print(snapshot, defaultFirst: true, showAll: all)
        if let record { try printAliases(of: record) }
        print("* default model when none is configured.")
    }

    private func show(anthropic record: ConnectionRecord?, environment: [String: String], now: Double) async throws {
        if record == nil, let problem = AnthropicClient.endpointProblem(environment: environment) {
            NamedConnections.report([problem])
        }
        let snapshot = try await AnthropicModelDiscovery.catalog(environment: environment, connection: record)
            .models(now: now, refresh: true)
        ModelTable.print(snapshot, defaultFirst: false, showAll: all)
        if let record { try printAliases(of: record) }
        print(
            "Catalog order chooses no default; ask's built-in fallback is \(ProviderSettings.anthropicDefaultModel)."
        )
    }

    private func show(provider name: String, environment: [String: String], now: Double) async throws {
        let settings = try ProviderSettings.load(from: askConfigDirectory(environment: environment) + "/providers.json")
        let listing = try settings.listing(
            provider: name,
            environment: environment,
            storedKeys: { () throws(CredentialFileError) in
                try CredentialFile.standard(environment: environment).loadKeys().mapValues(\.key)
            }
        )
        guard let listing else {
            throw ValidationError("\(name) has its own sign-in; this list covers providers reached with a key.")
        }
        let snapshot = try await ProviderModelDiscovery.catalog(for: listing, environment: environment)
            .models(now: now, refresh: true)
        ModelTable.print(snapshot, defaultFirst: false, showAll: all)
        print("No default chosen from list order. Name a model with --model or configuration.")
    }

    /// The connection's own names, below the server's list, so what `--model` accepts is in one place.
    func printAliases(of record: ConnectionRecord) throws {
        let aliases: ModelAliases
        do { aliases = try NamedConnections.aliases(for: record).load() } catch {
            FileHandle.standardError.write(Data("ask: aliases not shown: \(error)\n".utf8))
            return
        }
        guard !aliases.aliases.isEmpty || aliases.defaultModel != nil else { return }
        print("\nALIASES (yours, on \(record.name))")
        for (name, alias) in aliases.aliases.sorted(by: { $0.key < $1.key }) {
            let limits = [
                alias.contextWindow.map { "context \($0)" }, alias.maxOutputTokens.map { "max output \($0)" },
                alias.thinking.map { "thinking \($0)" }
            ]
            .compactMap { $0 }.joined(separator: ", ")
            print("  \(name) is \(alias.model)" + (limits.isEmpty ? "" : " (\(limits), as you stated)"))
        }
        if let model = aliases.defaultModel { print("  default: \(model)") }
    }
}
