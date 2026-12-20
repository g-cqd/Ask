internal import AskAI
internal import AskAgentCore
internal import AskBasalt
internal import Foundation

extension ModelDiscovery {
    /// Resolves a `basalt` local model from `config.json`'s `basalt` section (configured + discovered models).
    static func resolveBasalt(
        _ providers: ProviderSettings,
        model: String?,
        environment: [String: String],
        notices: [String]
    ) throws -> (model: ResolvedModel, notices: [String]) {
        let section = basaltSection(environment: environment)
        let catalog = BasaltCatalog.models(for: section)
        let resolved = try providers.resolve(
            provider: ProviderSettings.basalt,
            model: model ?? section.defaultModel,
            environment: environment,
            catalog: catalog
        )
        return (resolved, notices)
    }

    /// Reads the user's `basalt` section from `~/.config/ask/config.json` (project files cannot set `basalt`).
    static func basaltSection(environment: [String: String]) -> BasaltSection {
        let path = askConfigDirectory(environment: environment) + "/config.json"
        let file = try? ConfigurationFile.load(path)
        return file?.basalt ?? BasaltSection()
    }
}
