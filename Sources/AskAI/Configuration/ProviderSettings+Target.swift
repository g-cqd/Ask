public import Foundation

extension ProviderSettings {
    /// A configured provider or preset before a model is chosen: its entry, its preset and the protocol and address it speaks.
    struct Target {
        let name: String
        let entry: Entry
        let preset: ProviderPreset?
        let api: String
        let baseURL: String
    }

    /// Where a provider's requests go, for a request that names no model: its list.
    public struct Listing: Sendable, Equatable {
        public let name: String
        public let baseURL: URL
        public let apiKey: String?
        public let headers: [String: String]

        /// The address, key and headers of provider `name`.
        public init(name: String, baseURL: URL, apiKey: String?, headers: [String: String]) {
            self.name = name
            self.baseURL = baseURL
            self.apiKey = apiKey
            self.headers = headers
        }
    }

    /// The provider's address, key and headers, for reading its model list.
    /// - Parameters:
    ///   - provider: the name given on the command line, if any; else the file's default.
    ///   - environment: where `$NAME` keys and a preset's key variable are read.
    ///   - storedKeys: the keys sign-ins stored, called only when nothing else gives a preset a key.
    /// - Returns: nil for a built-in provider (Anthropic, Codex and Antigravity have their own sign-in and catalogs).
    /// - Throws: a ``ProviderSettingsError`` naming what cannot be honoured. A preset with no key is an error, as it is for a
    ///   run: the list is never asked for without the key the provider's requests would carry.
    public func listing(
        provider: String?,
        environment: [String: String],
        storedKeys: () throws(CredentialFileError) -> [String: String] = { [:] }
    ) throws(ProviderSettingsError) -> Listing? {
        let name = selectedProvider(provider)
        if [Self.anthropic, Self.codex, Self.agy, Self.apple, CopilotProtocol.name, MistralVibeProtocol.name]
            .contains(name)
        {
            return nil
        }
        let target = try target(name, environment: environment, storedKeys: storedKeys)
        let (url, key) = try endpoint(of: target, environment: environment, storedKeys: storedKeys)
        let headers = Self.mergeHeaders(preset: target.preset?.headers, configured: target.entry.headers)
        return Listing(name: name, baseURL: url, apiKey: key, headers: headers)
    }

    /// Merges preset and user-configured headers case-insensitively so user headers always win regardless of casing.
    static func mergeHeaders(preset: [String: String]?, configured: [String: String]?) -> [String: String] {
        var result: [String: String] = [:]
        var canonicalKeyByLower: [String: String] = [:]
        for (key, value) in (preset ?? [:]).sorted(by: { $0.key < $1.key }) {
            let lower = key.lowercased()
            result[key] = value
            canonicalKeyByLower[lower] = key
        }
        for (key, value) in (configured ?? [:]).sorted(by: { $0.key < $1.key }) {
            let lower = key.lowercased()
            if let existing = canonicalKeyByLower[lower], existing != key {
                result.removeValue(forKey: existing)
            }
            result[key] = value
            canonicalKeyByLower[lower] = key
        }
        return result
    }

    /// The configured provider or preset called `name`.
    /// - Throws: ``ProviderSettingsError/unknownProvider(_:known:)``, ``ProviderSettingsError/incomplete(provider:field:)``
    ///   or ``ProviderSettingsError/unsupportedAPI(provider:api:)``.
    /// Supported custom-endpoint protocols in `providers.json`.
    static let supportedCustomAPIs: Set<String> = [
        openAICompletions, openAIResponses, anthropicMessages, googleGenerativeAI,
        azureOpenAICompletions, azureOpenAIResponses, bedrockConverse, vertexGemini, vertexAnthropic
    ]

    func target(
        _ name: String,
        environment: [String: String],
        storedKeys: () throws(CredentialFileError) -> [String: String]
    ) throws(ProviderSettingsError) -> Target {
        let preset = ProviderPreset.named(name)
        guard let entry = entries[name] ?? (preset != nil ? Entry() : nil) else {
            throw .unknownProvider(name, known: known(environment: environment, stored: (try? storedKeys()) ?? [:]))
        }
        let api = entry.api ?? (preset != nil ? Self.openAICompletions : nil)
        guard let api else { throw .incomplete(provider: name, field: "api") }
        guard Self.supportedCustomAPIs.contains(api) else {
            throw .unsupportedAPI(provider: name, api: api)
        }
        let derivedBaseURL: String? =
            entry.baseUrl
            ?? preset?.address(environment: environment)
            ?? Self.defaultBaseURL(forAPI: api, region: entry.region, project: entry.project)
        guard let baseURL = derivedBaseURL else {
            throw .incomplete(provider: name, field: "baseUrl")
        }
        return Target(name: name, entry: entry, preset: preset, api: api, baseURL: baseURL)
    }

    private static func defaultBaseURL(forAPI api: String, region: String?, project: String?) -> String? {
        switch api {
            case googleGenerativeAI:
                return "https://generativelanguage.googleapis.com/v1beta"
            case bedrockConverse:
                let r = region ?? "us-east-1"
                guard isValidCloudRegion(r) else { return nil }
                return "https://bedrock-runtime.\(r).amazonaws.com"
            case vertexGemini, vertexAnthropic:
                let r = region ?? (api == vertexAnthropic ? "us-east5" : "global")
                guard isValidCloudRegion(r) else { return nil }
                if r == "global" { return "https://aiplatform.googleapis.com/v1" }
                return "https://\(r)-aiplatform.googleapis.com/v1"
            default:
                return nil
        }
    }

    /// Strict cloud region allowlist (`us-east-1`, `europe-west4`, `global`) preventing hostname injection.
    public static func isValidCloudRegion(_ value: String) -> Bool {
        if value == "global" { return true }
        guard value.utf8.count >= 4, value.utf8.count <= 32 else { return false }
        return value.utf8.allSatisfy { b in (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 45 }
            && value.contains("-") && !value.hasPrefix("-") && !value.hasSuffix("-")
    }

    /// The address and the key to send, after the endpoint policy has agreed the key and the headers may go there.
    /// - Throws: a key problem from ``credential(of:entry:preset:environment:stored:)`` or
    ///   ``ProviderSettingsError/refusedEndpoint(provider:reason:)``.
    func endpoint(
        of target: Target,
        environment: [String: String],
        storedKeys: () throws(CredentialFileError) -> [String: String]
    ) throws(ProviderSettingsError) -> (url: URL, key: String?) {
        let key = try credential(
            of: target.name,
            entry: target.entry,
            preset: target.preset,
            environment: environment,
            stored: storedKeys
        )
        let trimmed = target.baseURL.hasSuffix("/") ? String(target.baseURL.dropLast()) : target.baseURL
        guard let url = URL(string: trimmed) else {
            throw .refusedEndpoint(provider: target.name, reason: "it is not a URL")
        }
        // A header is often a gateway's credential, so headers count as one, as an MCP server's do.
        let carriesCredential = key != nil || !(target.entry.headers ?? [:]).isEmpty
        if let reason = EndpointPolicy.refusal(for: url, carriesCredential: carriesCredential) {
            throw .refusedEndpoint(provider: target.name, reason: reason)
        }
        return (url, key)
    }
}
