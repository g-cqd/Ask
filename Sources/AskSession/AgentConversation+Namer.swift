internal import AskAI
internal import AskAgentCore
internal import AskBasalt
internal import Synchronization

/// Which model names threads and the conversation, and so the tab (`threads.names`, roadmap 0195; note n66, the owner 2026-11-11):
/// `basalt.threadNames` when configured and available locally, else Apple's on-device model by default, a provider's with "model",
/// none with "numbered".
extension AgentConversation {
    /// Whether `threads.names` asks a model for names at all.
    var namingEnabled: Bool {
        current.withLock { $0.settings.configuration.threads.value.naming } != .numbered
    }

    /// A name for `text` by the model `threads.names` / `basalt.threadNames` chooses, when it answers in time; nil with "numbered".
    func chosenName(for text: String) async -> String? {
        // A test's namer stands in for the model (ADR-0149).
        if let namer = namer.withLock({ $0 }) { return await namer(text) }
        let (naming, basalt) = current.withLock {
            ($0.settings.configuration.threads.value.naming, $0.settings.configuration.basalt.value)
        }
        if naming != .numbered, let localModel = basalt.threadNames,
            BasaltCatalog.resolve(localModel, in: basalt) != nil,
            let localName = await ThreadNamer.name(
                for: text,
                by: BasaltProvider(section: basalt),
                model: localModel,
                within: .seconds(10)
            )
        {
            return localName
        }
        switch naming {
            case .numbered: return nil
            case .model:
                guard let model = await namingModel() else { return await ThreadNamer.name(for: text) }
                let provider = makeProvider(model, transport: AemiHTTPTransport.shared, basalt: basalt)
                return await ThreadNamer.name(for: text, by: provider, model: model.model, within: .seconds(15))
            case .onDevice: return await ThreadNamer.name(for: text)
        }
    }

    /// The model `threads.names` "model" asks (note n20): `threads.namesModel` read as `/model` reads its word, else the conversation's
    /// own; nil when the one named does not resolve.
    private func namingModel() async -> ResolvedModel? {
        let settings = current.withLock { $0.settings }
        guard let word = settings.configuration.threads.value.namingModel else { return settings.model }
        return try? await self.settings(forModel: word).model
    }
}
