@_exported public import AemiMCP

/// Validated UTF-8 bytes of one JSON object, backed by `AemiJSONEngine.RawJSONObject` (re-exported via `AemiMCP`).
public typealias JSONObject = RawJSONObject

extension RawJSONObject {
    init(unchecked bytes: [UInt8]) {
        self.init(uncheckedValidObjectBytes: bytes)
    }
}
