internal import AemiJSON

/// Converts a neutral JSON Schema (``JSONObject``) into Cloud Code's Gemini OpenAPI `Schema` (`parameters`).
///
/// Uppercases `type` tokens (`OBJECT`, `STRING`, `INTEGER`, `NUMBER`, `BOOLEAN`, `ARRAY`), resolves local `#/$defs/` and
/// `#/definitions/` `$ref` targets, translates `oneOf` and multi-type unions into `anyOf`, maps nullable unions to
/// `nullable: true`, maps string `const` into a one-element `enum`, strips unsupported JSON Schema keywords, and bounds
/// recursion depth against hostile schemas.
enum AgyToolSchema {
    static let maxDepth = 32

    /// Writes `schema` as a Gemini `Schema` object into `writer`.
    static func write(_ schema: JSONObject, into writer: inout JSONStreamWriter) {
        guard let root = try? AemiJSON.parse(schema.bytes).root, root.isObject else {
            writer.object { $0.field("type", "OBJECT") }
            return
        }
        writeNode(root, root: root, isRoot: true, depth: 0, into: &writer)
    }

    private static func writeNode(
        _ node: JSON,
        root: JSON,
        isRoot: Bool,
        depth: Int,
        into writer: inout JSONStreamWriter
    ) {
        guard depth < maxDepth, node.isObject else {
            writer.object { $0.field("type", "OBJECT") }
            return
        }
        if let ref = node["$ref"].string, let resolved = resolveRef(ref, in: root) {
            writeNode(resolved, root: root, isRoot: isRoot, depth: depth + 1, into: &writer)
            return
        }
        let (types, unionNullable) = extractTypes(node)
        let nullable = node["nullable"].bool ?? unionNullable
        if types.count > 1 {
            writeUnionTypes(types, node: node, nullable: nullable, into: &writer)
            return
        }
        let effectiveType = types.first ?? (isRoot ? "OBJECT" : inferredType(node))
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
            writeProperties(node, root: root, depth: depth, into: &writer)
            writeChildren(node, root: root, depth: depth, into: &writer)
        }
    }

    private static func writeUnionTypes(
        _ types: [String],
        node: JSON,
        nullable: Bool?,
        into writer: inout JSONStreamWriter
    ) {
        writer.object { writer in
            if let description = node["description"].string { writer.field("description", description) }
            if nullable == true {
                writer.key("nullable")
                writer.bool(true)
            }
            writer.key("anyOf")
            writer.array { arr in
                for kind in types { arr.object { $0.field("type", kind) } }
            }
        }
    }

    private static func writeProperties(_ node: JSON, root: JSON, depth: Int, into writer: inout JSONStreamWriter) {
        if node["properties"].isObject {
            var pairs: [(String, JSON)] = []
            node["properties"].forEachMember { name, value in pairs.append((String(name), value)) }
            pairs.sort { $0.0 < $1.0 }
            writer.key("properties")
            writer.object { props in
                for (name, value) in pairs {
                    props.key(name)
                    writeNode(value, root: root, isRoot: false, depth: depth + 1, into: &props)
                }
            }
        }
        if let required = node["required"].array {
            writeStringArray("required", required.compactMap(\.string), into: &writer)
        }
    }

    private static func writeChildren(_ node: JSON, root: JSON, depth: Int, into writer: inout JSONStreamWriter) {
        if node["items"].isObject {
            writer.key("items")
            writeNode(node["items"], root: root, isRoot: false, depth: depth + 1, into: &writer)
        }
        let branches = ((node["anyOf"].array ?? []) + (node["oneOf"].array ?? [])).filter(\.isObject)
        if !branches.isEmpty {
            writer.key("anyOf")
            writer.array { arr in
                for branch in branches {
                    writeNode(branch, root: root, isRoot: false, depth: depth + 1, into: &arr)
                }
            }
        }
    }

    private static func writeEnums(_ node: JSON, into writer: inout JSONStreamWriter) {
        if let list = node["enum"].array {
            writeStringArray("enum", list.compactMap(\.string), into: &writer)
        } else if let constant = node["const"].string {
            writeStringArray("enum", [constant], into: &writer)
        }
    }

    private static func writeStringArray(_ key: String, _ values: [String], into writer: inout JSONStreamWriter) {
        guard !values.isEmpty else { return }
        writer.key(key)
        writer.array { arr in for value in values { arr.string(value) } }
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

    private static func resolveRef(_ ref: String, in root: JSON) -> JSON? {
        for prefix in ["#/$defs/", "#/definitions/"] where ref.hasPrefix(prefix) {
            let key = String(ref.dropFirst(prefix.count))
            let container = prefix == "#/$defs/" ? root["$defs"] : root["definitions"]
            let target = container[key]
            if target.isObject { return target }
        }
        return nil
    }

    private static func extractTypes(_ node: JSON) -> (types: [String], nullable: Bool?) {
        if let single = node["type"].string {
            return (geminiType(single).map { [$0] } ?? [], nil)
        }
        if let list = node["type"].array {
            let strings = list.compactMap(\.string)
            let isNull = strings.contains { $0.lowercased() == "null" }
            var types: [String] = []
            for raw in strings where raw.lowercased() != "null" {
                if let mapped = geminiType(raw), !types.contains(mapped) { types.append(mapped) }
            }
            return (types, isNull ? true : nil)
        }
        return ([], nil)
    }

    private static func inferredType(_ node: JSON) -> String? {
        if node["properties"].isObject { return "OBJECT" }
        if node["items"].isObject { return "ARRAY" }
        if node["const"].string != nil { return "STRING" }
        if let list = node["enum"].array, !list.compactMap(\.string).isEmpty { return "STRING" }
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
