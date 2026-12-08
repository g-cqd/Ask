internal import AemiJSON

/// Converts a neutral JSON Schema (``JSONObject``) into Cloud Code's Gemini OpenAPI `Schema` (`parameters`).
///
/// Uppercases `type` tokens (`OBJECT`, `STRING`, `INTEGER`, `NUMBER`, `BOOLEAN`, `ARRAY`), translates nullable union types
/// (`["string", "null"]`) into `type` + `nullable: true`, maps string `const` into a one-element `enum`, strips unsupported
/// JSON Schema keywords (`$schema`, `additionalProperties`, `$defs`, etc.), and bounds recursion depth against hostile schemas.
enum AgyToolSchema {
    static let maxDepth = 32

    /// Writes `schema` as a Gemini `Schema` object into `writer`.
    static func write(_ schema: JSONObject, into writer: inout JSONStreamWriter) {
        guard let root = try? AemiJSON.parse(schema.bytes).root, root.isObject else {
            writer.object { $0.field("type", "OBJECT") }
            return
        }
        writeNode(root, isRoot: true, depth: 0, into: &writer)
    }

    private static func writeNode(_ node: JSON, isRoot: Bool, depth: Int, into writer: inout JSONStreamWriter) {
        guard depth < maxDepth, node.isObject else {
            writer.object { $0.field("type", "OBJECT") }
            return
        }
        let (resolvedType, unionNullable) = extractType(node)
        let effectiveType = resolvedType ?? (isRoot ? "OBJECT" : inferredType(node))
        let nullable = node["nullable"].bool ?? unionNullable

        writer.object { writer in
            if let effectiveType { writer.field("type", effectiveType) }
            if let description = node["description"].string { writer.field("description", description) }
            if nullable == true {
                writer.key("nullable")
                writer.bool(true)
            }
            if let format = node["format"].string { writer.field("format", format) }

            writeEnums(node, into: &writer)
            writeNumericBounds(node, into: &writer)
            writeProperties(node, depth: depth, into: &writer)
            writeChildren(node, depth: depth, into: &writer)
        }
    }

    private static func writeProperties(_ node: JSON, depth: Int, into writer: inout JSONStreamWriter) {
        if node["properties"].isObject {
            var pairs: [(String, JSON)] = []
            node["properties"].forEachMember { name, value in pairs.append((String(name), value)) }
            pairs.sort { $0.0 < $1.0 }
            writer.key("properties")
            writer.object { props in
                for (name, value) in pairs {
                    props.key(name)
                    writeNode(value, isRoot: false, depth: depth + 1, into: &props)
                }
            }
        }
        if let required = node["required"].array {
            let names = required.compactMap(\.string)
            if !names.isEmpty {
                writer.key("required")
                writer.array { arr in for name in names { arr.string(name) } }
            }
        }
    }

    private static func writeChildren(_ node: JSON, depth: Int, into writer: inout JSONStreamWriter) {
        if node["items"].isObject {
            writer.key("items")
            writeNode(node["items"], isRoot: false, depth: depth + 1, into: &writer)
        }
        if let anyOf = node["anyOf"].array {
            let branches = anyOf.filter(\.isObject)
            if !branches.isEmpty {
                writer.key("anyOf")
                writer.array { arr in
                    for branch in branches { writeNode(branch, isRoot: false, depth: depth + 1, into: &arr) }
                }
            }
        }
    }

    private static func writeEnums(_ node: JSON, into writer: inout JSONStreamWriter) {
        if let list = node["enum"].array {
            let values = list.compactMap(\.string)
            if !values.isEmpty {
                writer.key("enum")
                writer.array { arr in for value in values { arr.string(value) } }
            }
        } else if let constant = node["const"].string {
            writer.key("enum")
            writer.array { $0.string(constant) }
        }
    }

    private static func writeNumericBounds(_ node: JSON, into writer: inout JSONStreamWriter) {
        if let minimum = node["minimum"].double, minimum.isFinite {
            writer.key("minimum")
            writer.number(minimum)
        }
        if let maximum = node["maximum"].double, maximum.isFinite {
            writer.key("maximum")
            writer.number(maximum)
        }
        if let minItems = node["minItems"].int { writer.field("minItems", minItems) }
        if let maxItems = node["maxItems"].int { writer.field("maxItems", maxItems) }
    }

    private static func extractType(_ node: JSON) -> (type: String?, nullable: Bool?) {
        if let single = node["type"].string { return (geminiType(single), nil) }
        if let list = node["type"].array {
            let strings = list.compactMap(\.string)
            let isNull = strings.contains { $0.lowercased() == "null" }
            let primary = strings.first { $0.lowercased() != "null" }.flatMap(geminiType)
            return (primary, isNull ? true : nil)
        }
        return (nil, nil)
    }

    private static func inferredType(_ node: JSON) -> String? {
        if node["properties"].isObject { return "OBJECT" }
        if node["items"].isObject { return "ARRAY" }
        if node["const"].string != nil || node["enum"].array != nil { return "STRING" }
        return nil
    }

    private static func geminiType(_ raw: String) -> String? {
        switch raw.lowercased() {
            case "object": "OBJECT"
            case "string": "STRING"
            case "integer": "INTEGER"
            case "number": "NUMBER"
            case "boolean": "BOOLEAN"
            case "array": "ARRAY"
            default: nil
        }
    }
}
