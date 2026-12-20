internal import AskAI
internal import AskAgentCore
internal import Foundation

/// Instantiates configured gateway & cloud adapters (`anthropic-messages`, `google-generative-ai`,
/// `azure-openai-*`, `bedrock-converse`, `vertex-*`) for ``Composition``.
func makeGatewayProvider(
    for resolved: ResolvedModel.Provider,
    transport: any HTTPTransport
) -> any ModelProvider {
    switch resolved {
        case .anthropicCustom(_, let url, let key, let auth, let headers):
            let client = CustomAnthropicClient(
                transport: transport,
                baseURL: url,
                apiKey: key,
                auth: auth,
                headers: headers
            )
            return ClosureModelProvider { client.stream($0) }
        case .googleGenerativeAI(_, let url, let key, let auth, let headers):
            let client = GoogleGenerativeAIClient(
                transport: transport,
                baseURL: url,
                apiKey: key,
                auth: auth,
                headers: headers
            )
            return ClosureModelProvider { client.stream($0) }
        case .azureOpenAI(_, let url, let key, let auth, let version, let responses, let headers, let compat):
            let client = AzureOpenAIClient(
                transport: transport,
                baseURL: url,
                apiKey: key,
                auth: auth,
                apiVersion: version,
                responses: responses,
                headers: headers,
                compat: compat
            )
            return ClosureModelProvider { client.stream($0) }
        case .bedrockConverse(_, let region, let url, let key, let headers):
            return makeBedrockProvider(
                region: region,
                baseURL: url,
                apiKey: key,
                headers: headers,
                transport: transport
            )
        case .vertexAI(_, let region, let project, let url, let key, let dialect, let headers):
            let client = VertexAIClient(
                transport: transport,
                region: region,
                project: project,
                baseURL: url,
                bearerToken: key,
                dialect: dialect,
                headers: headers
            )
            return ClosureModelProvider { client.stream($0) }
        default:
            preconditionFailure("makeGatewayProvider called with non-gateway provider")
    }
}

private func makeBedrockProvider(
    region: String,
    baseURL: URL,
    apiKey: String?,
    headers: [String: String],
    transport: any HTTPTransport
) -> any ModelProvider {
    ClosureModelProvider { request in
        let env = LaunchEnvironment.values
        let bearer = apiKey ?? env["AWS_BEARER_TOKEN_BEDROCK"].flatMap { $0.isEmpty ? nil : $0 }
        let sigv4 = AWSSigV4.Credentials.fromEnvironment(env)
        return BedrockConverseClient(
            transport: transport,
            region: region,
            baseURL: baseURL,
            bearerToken: bearer,
            credentials: sigv4,
            headers: headers
        )
        .stream(request)
    }
}
