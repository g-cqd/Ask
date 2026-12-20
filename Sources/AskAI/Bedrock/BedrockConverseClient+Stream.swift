internal import AemiJSON
internal import Foundation

extension BedrockConverseClient {
    struct StreamState {
        let model: String
        var started = false
        var usage = TokenUsage()
        var stopReason: StopReason = .endTurn

        mutating func apply(_ message: AWSEventStreamDecoder.Message, yield: (ModelEvent) -> Void) throws {
            let eventType = message.headers[":event-type"] ?? ""
            if message.headers[":message-type"] == "exception" {
                let err = String(decoding: message.payload, as: UTF8.self)
                throw HTTPTransportError.failed("Bedrock exception (\(eventType)): \(err.prefix(200))")
            }
            guard !message.payload.isEmpty else { return }
            let root = try AemiJSON.parse(message.payload).root
            switch eventType {
                case "messageStart":
                    if !started {
                        started = true
                        yield(.messageStarted(id: "", model: model, usage: TokenUsage()))
                    }
                case "contentBlockStart":
                    let index = root["contentBlockIndex"].int ?? 0
                    let tool = root["start"]["toolUse"]
                    if let id = tool["toolUseId"].string, let name = tool["name"].string {
                        yield(.blockStarted(index: index, .toolUse(id: id, name: name)))
                    } else {
                        yield(.blockStarted(index: index, .text))
                    }
                case "contentBlockDelta":
                    let index = root["contentBlockIndex"].int ?? 0
                    let delta = root["delta"]
                    if let text = delta["text"].string {
                        yield(.textDelta(index: index, text))
                    } else if let input = delta["toolUse"]["input"].string {
                        yield(.toolInputDelta(index: index, input))
                    } else if let thought = delta["reasoningContent"]["text"].string {
                        yield(.thinkingDelta(index: index, thought))
                    }
                case "contentBlockStop":
                    yield(.blockStopped(index: root["contentBlockIndex"].int ?? 0))
                case "messageStop":
                    switch root["stopReason"].string {
                        case "tool_use": stopReason = .toolUse
                        case "max_tokens": stopReason = .maxTokens
                        case "guardrail_intervened", "content_filtered": stopReason = .refusal
                        default: stopReason = .endTurn
                    }
                case "metadata":
                    let u = root["usage"]
                    usage = TokenUsage(
                        input: u["inputTokens"].int ?? 0,
                        output: u["outputTokens"].int ?? 0,
                        cacheRead: u["cacheReadInputTokens"].int ?? 0,
                        cacheCreation: u["cacheWriteInputTokens"].int ?? 0
                    )
                default:
                    break
            }
        }

        func finish(yield: (ModelEvent) -> Void) {
            if started {
                yield(.messageDelta(stopReason: stopReason, usage: usage))
                yield(.messageStopped)
            }
        }
    }
}
