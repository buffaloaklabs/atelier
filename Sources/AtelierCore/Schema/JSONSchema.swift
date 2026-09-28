import Foundation

/// The subset of JSON Schema (draft 2020-12) the contracts need.
public indirect enum JSONSchema: Sendable, Equatable {
    case object(properties: [String: JSONSchema], required: [String], additionalProperties: Bool, description: String?)
    case array(items: JSONSchema, minItems: Int?, maxItems: Int? = nil)
    case string(enum: [String]?, pattern: String?, description: String?)
    /// A number within the given bounds. `minimum` and `maximum` are inclusive; `exclusiveMinimum` and
    /// `exclusiveMaximum` exclude the bound itself.
    case number(
        minimum: Double?, maximum: Double?, exclusiveMinimum: Double? = nil, exclusiveMaximum: Double? = nil,
        description: String?)
    case integer
    case boolean
    /// Exactly one of the alternatives matches.
    case oneOf([JSONSchema])
    /// A reference to a named definition under `$defs`.
    case ref(String)
    /// A string that must equal this value.
    case const(String)

    public static let draft = "https://json-schema.org/draft/2020-12/schema"

    /// This schema as a draft 2020-12 document with sorted keys. `$defs` holds the definitions this schema reaches
    /// through `ref`, directly or indirectly; the rest are left out.
    public func encoded(definitions: [String: JSONSchema]) -> Data {
        var document = jsonObject
        document["$schema"] = .string(JSONSchema.draft)
        let reachable = reachableDefinitions(in: definitions)
        if !reachable.isEmpty {
            document["$defs"] = .object(reachable.reduce(into: [:]) { $0[$1] = definitions[$1]?.jsonValue ?? .null })
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes]
        // Encoding a tree of strings, numbers and containers cannot fail.
        return ((try? encoder.encode(JSONValue.object(document))) ?? Data()) + Data("\n".utf8)
    }

    /// The names of every definition reachable from this schema through `ref`, sorted.
    func reachableDefinitions(in definitions: [String: JSONSchema]) -> [String] {
        var found = Set<String>()
        var pending = references
        while let name = pending.popLast() {
            guard found.insert(name).inserted, let definition = definitions[name] else { continue }
            pending.append(contentsOf: definition.references)
        }
        return found.filter { definitions[$0] != nil }.sorted()
    }

    /// The definition names this schema refers to directly.
    private var references: [String] {
        switch self {
        case .object(let properties, _, _, _): properties.values.flatMap(\.references)
        case .array(let items, _, _): items.references
        case .oneOf(let alternatives): alternatives.flatMap(\.references)
        case .ref(let name): [name]
        case .string, .number, .integer, .boolean, .const: []
        }
    }

    var jsonValue: JSONValue {
        .object(jsonObject)
    }

    /// The schema as a JSON object; every keyword this enum expresses is an object.
    var jsonObject: [String: JSONValue] {
        switch self {
        case .object(let properties, let required, let additionalProperties, let description):
            var object: [String: JSONValue] = [
                "type": .string("object"),
                "properties": .object(properties.mapValues(\.jsonValue)),
                "additionalProperties": .bool(additionalProperties),
            ]
            if !required.isEmpty { object["required"] = .array(required.sorted().map(JSONValue.string)) }
            if let description { object["description"] = .string(description) }
            return object
        case .array(let items, let minItems, let maxItems):
            var object: [String: JSONValue] = ["type": .string("array"), "items": items.jsonValue]
            if let minItems { object["minItems"] = .number(Double(minItems)) }
            if let maxItems { object["maxItems"] = .number(Double(maxItems)) }
            return object
        case .string(let values, let pattern, let description):
            var object: [String: JSONValue] = ["type": .string("string")]
            if let values { object["enum"] = .array(values.map(JSONValue.string)) }
            if let pattern { object["pattern"] = .string(pattern) }
            if let description { object["description"] = .string(description) }
            return object
        case .number(let minimum, let maximum, let exclusiveMinimum, let exclusiveMaximum, let description):
            var object: [String: JSONValue] = ["type": .string("number")]
            if let minimum { object["minimum"] = .number(minimum) }
            if let maximum { object["maximum"] = .number(maximum) }
            if let exclusiveMinimum { object["exclusiveMinimum"] = .number(exclusiveMinimum) }
            if let exclusiveMaximum { object["exclusiveMaximum"] = .number(exclusiveMaximum) }
            if let description { object["description"] = .string(description) }
            return object
        case .integer:
            return ["type": .string("integer")]
        case .boolean:
            return ["type": .string("boolean")]
        case .oneOf(let alternatives):
            return ["oneOf": .array(alternatives.map(\.jsonValue))]
        case .ref(let name):
            return ["$ref": .string("#/$defs/\(name)")]
        case .const(let value):
            return ["const": .string(value)]
        }
    }
}

/// A contract type with a JSON Schema.
public protocol SchemaDescribed {
    /// The definition name, such as `Room`.
    static var schemaName: String { get }
    static var jsonSchema: JSONSchema { get }
}

/// A parsed JSON value that keeps booleans and numbers apart.
enum JSONValue: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: JSONValue].self))
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value):
            if value.rounded() == value && abs(value) < 1e15 {
                try container.encode(Int(value))
            } else {
                try container.encode(value)
            }
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
