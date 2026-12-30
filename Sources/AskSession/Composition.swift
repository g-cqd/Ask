/// The wiring shared by the interactive screen and `ask -p`. Binding only: behaviour lives in the libraries.

internal import AemiJSON
internal import AskAI
internal import AskAgentCore
internal import AskApple
internal import AskBasalt
internal import AskTools
internal import Foundation

/// Auth for each request: the environment's credential when it names one (`ANTHROPIC_AUTH_TOKEN`, then `ANTHROPIC_OAUTH_TOKEN`,
/// then `ANTHROPIC_API_KEY`), else the stored subscription, refreshed as needed. A named connection ignores the environment.
func requestAuth(transport: any HTTPTransport, connection: ConnectionRecord? = nil)
    -> @Sendable () async throws -> AnthropicClient.Auth
{
    requestAuth(
        AnthropicAuthorization(
            file: NamedConnections.file(for: connection),
            connection: connection,
            transport: transport
        )
    )
}

/// ``requestAuth(transport:connection:)`` over an authorization the caller keeps, to ask it more than for auth.
func requestAuth(_ authorization: AnthropicAuthorization) -> @Sendable () async throws -> AnthropicClient.Auth {
    {
        try await authorization.auth(
            environment: LaunchEnvironment.values,
            now: Date().timeIntervalSince1970
        )
    }
}

/// ask's configuration directory, from the environment ask was launched with.
package func askConfigDirectory(environment: [String: String] = LaunchEnvironment.values) -> String {
    ConfigDirectory.path(environment: environment, home: NSHomeDirectory())
}

/// The project's instruction files for `workingDirectory` (AGENTS.md / CLAUDE.md), outermost first.
func instructionFiles(workingDirectory: String) -> [ProjectInstructions.File] {
    ProjectInstructions.discover(
        from: workingDirectory,
        home: NSHomeDirectory(),
        configDirectory: askConfigDirectory()
    )
}

/// Fails fast, before any work, when there is no way to authenticate: exit 77 with what to do. A configured provider has no
/// sign-in to check.
func requireSignIn(for model: ResolvedModel, transport: any HTTPTransport) async {
    do {
        switch model.provider {
            case .anthropic: _ = try await requestAuth(transport: transport, connection: model.connection)()
            case .codex:
                let access = CodexAccess(
                    file: NamedConnections.file(for: model.connection),
                    client: CodexAuthClient(transport: transport),
                    connection: model.connection
                )
                _ = try await access.credentials(now: Date().timeIntervalSince1970)
            case .agy:
                _ = try await makeAgyAccess(transport: transport, connection: model.connection)
                    .session(now: Date().timeIntervalSince1970)
            case .copilot:
                _ = try await CopilotAccess(
                    file: NamedConnections.file(for: model.connection),
                    transport: transport,
                    connection: model.connection
                )
                .credentials(now: Date().timeIntervalSince1970)
            case .mistralVibe:
                _ = try await MistralVibeAccess(
                    file: NamedConnections.file(for: model.connection),
                    transport: transport,
                    connection: model.connection
                )
                .credentials(now: Date().timeIntervalSince1970)
            case .apple, .basalt, .openAICompatible, .openAIResponses, .anthropicCustom, .googleGenerativeAI,
                .azureOpenAI, .bedrockConverse, .vertexAI:
                return
        }
    } catch {
        if let connection = model.connection, case CodexAccessError.signedOut = error {
            fail("ask: \(ConnectionError.signInRequired(name: connection.name, provider: .codex))", code: 77)
        }
        if let connection = model.connection, case AgyAccessError.signedOut = error {
            fail("ask: \(ConnectionError.signInRequired(name: connection.name, provider: .agy))", code: 77)
        }
        fail("ask: \(error)", code: 77)
    }
}

/// The loop's provider for `resolved`, sending through `transport`.
func makeProvider(
    _ resolved: ResolvedModel,
    transport: any HTTPTransport,
    basalt: BasaltSection = BasaltSection()
) -> any ModelProvider {
    switch resolved.provider {
        case .anthropic:
            claudeProvider(resolved, transport: transport)
        case .codex:
            codexProvider(resolved, transport: transport)
        case .agy: agyProvider(resolved, transport: transport)
        case .apple: AppleProvider()
        case .basalt:
            BasaltProvider(
                section: basalt,
                allowDiskPrefixCache: !SessionKeyAccess.protection.format.encrypted
            )
        case .copilot:
            CopilotProvider(
                client: CopilotClient(
                    file: NamedConnections.file(for: resolved.connection),
                    transport: transport,
                    connection: resolved.connection
                )
            )
        case .mistralVibe:
            MistralVibeProvider(
                client: MistralVibeClient(
                    file: NamedConnections.file(for: resolved.connection),
                    transport: transport,
                    connection: resolved.connection
                )
            )
        case .openAICompatible(let name, let baseURL, let apiKey, let auth, let headers, let compat):
            OpenAICompatibleProvider(
                transport: transport,
                baseURL: baseURL,
                apiKey: apiKey,
                auth: auth,
                headers: headers,
                compat: compat,
                vibeVersions: name == "mistral"
                    ? VibeVersions.beside(NamedConnections.file(for: resolved.connection), transport: transport) : nil
            )
        case .openAIResponses(_, let baseURL, let apiKey, let auth, let headers):
            ResponsesProvider(
                client: ResponsesClient(
                    transport: transport,
                    baseURL: baseURL,
                    apiKey: apiKey,
                    auth: auth,
                    headers: headers
                )
            )
        case .anthropicCustom, .googleGenerativeAI, .azureOpenAI, .bedrockConverse, .vertexAI:
            makeGatewayProvider(for: resolved.provider, transport: transport)
    }
}

/// The provider, with a control still to be looked up wrapped to look it up before the first request, not at startup.
func deferringThinking(
    _ provider: any ModelProvider,
    run: RunSettings,
    limit: Int,
    onContextWindow: (@Sendable (Int) -> Void)? = nil
) -> any ModelProvider {
    guard run.thinkingPending else { return provider }
    let level = run.configuration.thinking.value
    let model = run.model
    let environment = LaunchEnvironment.values
    return DeferredThinkingProvider(inner: provider) {
        let resolved = try await ThinkingDiscovery.lookupWithDescriptor(
            level,
            model: model,
            environment: environment,
            maximumTokens: limit
        )
        if let window = resolved.descriptor?.contextWindow, window > 0 {
            onContextWindow?(window)
        }
        return resolved.control
    }
}

/// The run's settings, with the reply limit, compaction threshold and kept tail sized to the model's window. ask's own instructions come first and `blocks`
/// (the skills, then the project's instruction files) follow.
func settings(
    for resolved: ResolvedModel,
    workingDirectory: String,
    followedBy blocks: [String],
    limits: RunLimits,
    sandbox: SandboxPolicy,
    thinking: ThinkingControl?
) -> AgentSettings {
    let budget = ContextBudget(
        contextWindow: resolved.contextWindow,
        maxOutputTokens: resolved.maxOutputTokens,
        requestedCompactAt: limits.compactAt.tokens(window: resolved.contextWindow)
    )
    var settings = AgentSettings(
        model: resolved.model,
        maximumTokens: budget.maximumTokens,
        systemPrompt: SystemInstructions.blocks(workingDirectory: workingDirectory, followedBy: blocks),
        maximumTurns: limits.maximumTurns,
        compactAtTokens: budget.compactAtTokens,
        keepRecentBytes: budget.keepRecentBytes,
        toolOutputBytes: budget.toolOutputBytes,
        thinking: thinking,
        acceptsImages: resolved.acceptsImages,
        imageLimits: resolved.imageLimits
    )
    settings.compactAtShare = limits.compactAt.percent
    settings.contextWindow = resolved.contextWindow
    settings.maximumHookContinues = limits.hookContinues
    return settings
}

/// `ask --self-check`: starts everything a run starts, without a network, so a reload can tell a build that works
/// from one that does not (ADR-0033). The settings are already loaded: this build has read this configuration
/// with its own parser, which is the part a new build most often gets wrong.
func checkSelf(_ settings: RunSettings) {
    do {
        _ = try makeLoop(
            settings,
            instructions: [],
            jobs: JobTable(environment: LaunchEnvironment.values),
            transport: AemiHTTPTransport.shared,
            lists: SessionTasks()
        )
    } catch {
        fail("ask: \(error)", code: 70)
    }
    print("ask self-check ok")
}
