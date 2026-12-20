internal import AemiJSON
public import Foundation

/// Amazon Bedrock `ConverseStream` client (`POST /model/{modelId}/converse-stream`).
///
/// Authenticates via AWS SigV4 (`AWS_ACCESS_KEY_ID` + `AWS_SECRET_ACCESS_KEY` + optional `AWS_SESSION_TOKEN`)
/// or Bedrock API key (`AWS_BEARER_TOKEN_BEDROCK` / configured `apiKey`), validates the region strictly, and
/// streams EventStream binary frames into standard ``ModelEvent``s.
public struct BedrockConverseClient: Sendable {
    private let transport: any HTTPTransport
    private let region: String
    private let baseURL: URL
    private let bearerToken: String?
    private let credentials: AWSSigV4.Credentials?
    private let headers: [String: String]

    public init(
        transport: any HTTPTransport,
        region: String,
        baseURL: URL? = nil,
        bearerToken: String? = nil,
        credentials: AWSSigV4.Credentials? = nil,
        headers: [String: String] = [:]
    ) {
        self.transport = transport
        self.region = region
        self.baseURL = baseURL ?? URL.constant("https://bedrock-runtime.\(region).amazonaws.com")
        self.bearerToken = bearerToken
        self.credentials = credentials
        self.headers = headers
    }

    public func stream(_ request: ModelRequest) -> AsyncThrowingStream<ModelEvent, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard ProviderSettings.isValidCloudRegion(region) else {
                        throw HTTPTransportError.failed("invalid AWS region: \(region)")
                    }
                    let http = try buildHTTPRequest(for: request)
                    let response = try await transport.send(http)
                    guard (200 ... 299).contains(response.status) else {
                        let body = try await response.collect(limit: 64 << 10)
                        let msg = String(decoding: body, as: UTF8.self)
                        throw HTTPTransportError.failed("Bedrock returned HTTP \(response.status): \(msg.prefix(240))")
                    }
                    var framer = AWSEventStreamDecoder()
                    var state = StreamState(model: request.model)
                    for try await chunk in response.body {
                        for message in try framer.feed(chunk) {
                            try state.apply(message, yield: { continuation.yield($0) })
                        }
                    }
                    state.finish(yield: { continuation.yield($0) })
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func buildHTTPRequest(for request: ModelRequest, date: Date = Date()) throws -> HTTPRequest {
        let encodedModel = request.model.addingPercentEncoding(withAllowedCharacters: .urlHostAllowed) ?? request.model
        let root = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: "\(root)/model/\(encodedModel)/converse-stream") else {
            throw HTTPTransportError.failed("invalid Bedrock model URL")
        }
        let body = Self.encodeBody(request)
        var reqHeaders: [(name: String, value: String)] = [
            ("content-type", "application/json"),
            ("accept", "application/vnd.amazon.eventstream")
        ]
        for (name, value) in headers.sorted(by: { $0.key < $1.key })
        where AemiHTTPTransport.isSafeHeader(name: name, value: value) {
            reqHeaders.append((name.lowercased(), value))
        }
        if let token = bearerToken, !token.isEmpty {
            reqHeaders.append(("authorization", "Bearer \(token)"))
        } else if let creds = credentials {
            reqHeaders = AWSSigV4.sign(
                AWSSigV4.Request(method: "POST", url: url, headers: reqHeaders, body: body),
                region: region,
                service: "bedrock",
                credentials: creds,
                date: date
            )
        } else {
            throw HTTPTransportError.failed(
                "Bedrock requires AWS_ACCESS_KEY_ID/AWS_SECRET_ACCESS_KEY or AWS_BEARER_TOKEN_BEDROCK"
            )
        }
        return HTTPRequest(url: url, method: "POST", headers: reqHeaders, body: body, allowsRedirects: false)
    }

    static func encodeBody(_ request: ModelRequest) -> [UInt8] {
        var writer = JSONStreamWriter()
        writer.object { writer in
            if !request.systemPrompt.isEmpty {
                writer.key("system")
                writer.array { arr in
                    arr.object { $0.field("text", request.systemPrompt.joined(separator: "\n\n")) }
                }
            }
            writer.key("inferenceConfig")
            writer.object { $0.field("maxTokens", request.maxTokens) }
            writer.key("messages")
            writer.array { arr in
                for msg in request.messages {
                    arr.object { obj in
                        obj.field("role", msg.role == .user ? "user" : "assistant")
                        obj.key("content")
                        obj.array { content in
                            for block in msg.blocks { encode(block, into: &content) }
                        }
                    }
                }
            }
            if !request.tools.isEmpty {
                writer.key("toolConfig")
                writer.object { cfg in
                    cfg.key("tools")
                    cfg.array { arr in
                        for tool in request.tools {
                            arr.object { item in
                                item.key("toolSpec")
                                item.object { spec in
                                    spec.field("name", tool.name)
                                    spec.field("description", tool.description)
                                    spec.key("inputSchema")
                                    spec.object { schema in
                                        schema.key("json")
                                        schema.raw(tool.inputSchema.bytes)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        return writer.finish()
    }

    private static func encode(_ block: RequestBlock, into array: inout JSONStreamWriter) {
        switch block {
            case .text(let text):
                array.object { $0.field("text", text) }
            case .toolCall(let id, let name, let input):
                array.object { obj in
                    obj.key("toolUse")
                    obj.object { u in
                        u.field("toolUseId", id)
                        u.field("name", name)
                        u.key("input")
                        u.raw(input.bytes)
                    }
                }
            case .toolResult(let id, let content, let isError, _):
                array.object { obj in
                    obj.key("toolResult")
                    obj.object { r in
                        r.field("toolUseId", id)
                        r.field("status", isError ? "error" : "success")
                        r.key("content")
                        r.array { arr in arr.object { $0.field("text", content) } }
                    }
                }
            case .thinking, .redactedThinking, .image:
                break
        }
    }
}
