internal import AemiJSON
public import Foundation

/// Opt-in loopback-only (`127.0.0.1` literal only) local inference server discovery for Ollama,
/// LM Studio, llama.cpp, vLLM, and MLX-LM.
///
/// Security invariants:
/// - Strictly targets `http://127.0.0.1:<port>` (never DNS names, never remote hosts, never redirects).
/// - Sends zero credentials (`Authorization` is never attached).
/// - Bounded response size (256 KiB) and fast per-probe timeout so offline machines return immediately.
public struct LocalInferenceDiscovery: Sendable {
    public struct DiscoveredServer: Sendable, Equatable {
        public let kind: String
        public let baseURL: URL
        public let models: [String]
    }

    public struct Target: Sendable, Equatable {
        public let kind: String
        public let port: UInt16
        public let path: String
        public let apiBasePath: String

        public init(kind: String, port: UInt16, path: String, apiBasePath: String = "/v1") {
            self.kind = kind
            self.port = port
            self.path = path
            self.apiBasePath = apiBasePath
        }
    }

    public static let defaultTargets: [Target] = [
        Target(kind: "ollama", port: 11434, path: "/api/tags"),
        Target(kind: "lmstudio", port: 1234, path: "/v1/models"),
        Target(kind: "llamacpp", port: 8080, path: "/v1/models"),
        Target(kind: "vllm", port: 8000, path: "/v1/models"),
        Target(kind: "mlx", port: 8081, path: "/v1/models")
    ]

    private let transport: any HTTPTransport
    private static let bodyLimit = 256 << 10

    public init(transport: any HTTPTransport) { self.transport = transport }

    public func probe(targets: [Target] = defaultTargets) async -> [DiscoveredServer] {
        var found: [DiscoveredServer] = []
        for target in targets {
            if let server = await probeOne(target) { found.append(server) }
        }
        return found
    }

    private func probeOne(_ target: Target) async -> DiscoveredServer? {
        guard let probeURL = URL(string: "http://127.0.0.1:\(target.port)\(target.path)"),
            let baseURL = URL(string: "http://127.0.0.1:\(target.port)\(target.apiBasePath)")
        else { return nil }
        let request = HTTPRequest(
            url: probeURL,
            method: "GET",
            headers: [("accept", "application/json")],
            body: [],
            allowsRedirects: false
        )
        // try?: local server probe is best-effort discovery; unreachable ports simply mean no server is running
        guard let response = try? await transport.collecting(request, limit: Self.bodyLimit),
            (200 ..< 300).contains(response.status),
            let doc = try? AemiJSON.parse(response.body)
        else { return nil }
        let models = Self.extractModelIDs(from: doc.root)
        return DiscoveredServer(kind: target.kind, baseURL: baseURL, models: models)
    }

    static func extractModelIDs(from root: JSON) -> [String] {
        // Ollama `/api/tags` returns `{ "models": [{ "name": "..." }] }`; OpenAI `/v1/models` returns `{ "data": [{ "id": "..." }] }`.
        let list = root["models"].array ?? root["data"].array ?? []
        var ids: [String] = []
        for item in list {
            if let id = (item["id"].string ?? item["name"].string), CatalogModel.validID(id), !ids.contains(id) {
                ids.append(id)
            }
        }
        return ids
    }
}
