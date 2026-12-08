import AemiJSON
import Testing

@testable import AskAI

/// JSON Schema → Gemini OpenAPI `Schema` (`parameters`) conversion, including nullable unions, `const`, keyword stripping, and depth bounds.
@Suite("AgyToolSchema translates JSON Schema into bounded Gemini parameters schemas")
struct AgyToolSchemaTests {
    private func convert(_ json: String) throws -> JSON {
        let schema = try JSONObject(validating: Array(json.utf8))
        var writer = JSONStreamWriter(capacity: 256)
        AgyToolSchema.write(schema, into: &writer)
        return try AemiJSON.parse(writer.finish()).root
    }

    @Test func `uppercases types, handles nullable unions and const, and strips unsupported keywords`() throws {
        let out = try convert(
            #"""
            {
              "$schema": "https://json-schema.org/draft/2020-12/schema",
              "additionalProperties": false,
              "type": "object",
              "properties": {
                "path": { "type": "string", "description": "File path" },
                "limit": { "type": ["integer", "null"], "minimum": 1 },
                "mode": { "const": "fast" },
                "tags": { "type": "array", "items": { "type": "string" }, "minItems": 1 }
              },
              "required": ["path"]
            }
            """#
        )
        #expect(out["type"].string == "OBJECT")
        #expect(!out["$schema"].exists && !out["additionalProperties"].exists)
        #expect(out["properties"]["path"]["type"].string == "STRING")
        #expect(out["properties"]["path"]["description"].string == "File path")
        #expect(out["properties"]["limit"]["type"].string == "INTEGER")
        #expect(out["properties"]["limit"]["nullable"].bool == true)
        #expect(out["properties"]["limit"]["minimum"].double == 1)
        #expect(out["properties"]["mode"]["type"].string == "STRING")
        #expect(out["properties"]["mode"]["enum"].array?.compactMap(\.string) == ["fast"])
        #expect(out["properties"]["tags"]["type"].string == "ARRAY")
        #expect(out["properties"]["tags"]["items"]["type"].string == "STRING")
        #expect(out["properties"]["tags"]["minItems"].int == 1)
        #expect(out["required"].array?.compactMap(\.string) == ["path"])
    }

    @Test func `empty schema defaults to OBJECT and adversarial nesting is depth-bounded`() throws {
        #expect(try convert("{}")["type"].string == "OBJECT")
        var nested = #"{"type":"string"}"#
        for _ in 0 ..< 48 {
            nested = #"{"type":"object","properties":{"n":\#(nested)}}"#
        }
        let bounded = try convert(nested)
        #expect(bounded["type"].string == "OBJECT")
    }
}
