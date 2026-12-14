import Foundation

/// Checks JSON against a `JSONSchema`, for exactly the keywords `JSONSchema` can express.
public enum JSONSchemaValidator {
    /// Every place `json` breaks `schema`, with JSON Pointer paths. Malformed JSON is one issue at the root path `""`.
    public static func validate(
        _ json: Data,
        against schema: JSONSchema,
        definitions: [String: JSONSchema]
    ) -> [ValidationIssue] {
        let value: JSONValue
        do {
            value = try JSONDecoder().decode(JSONValue.self, from: json)
        } catch {
            return [ValidationIssue(path: "", problem: "is not valid JSON")]
        }
        var issues: [ValidationIssue] = []
        check(value, against: schema, at: "", definitions: definitions, into: &issues)
        return issues
    }

    private static func check(
        _ value: JSONValue,
        against schema: JSONSchema,
        at path: String,
        definitions: [String: JSONSchema],
        into issues: inout [ValidationIssue]
    ) {
        func add(_ problem: String) {
            issues.append(ValidationIssue(path: path, problem: problem))
        }

        switch schema {
        case .object(let properties, let required, let additionalProperties, _):
            guard case .object(let object) = value else { return add("must be an object, not \(value.kindName)") }
            for name in required.sorted() where object[name] == nil {
                issues.append(ValidationIssue(path: "\(path)/\(escape(name))", problem: "is required but missing"))
            }
            for name in object.keys.sorted() {
                guard let member = object[name] else { continue }
                if let propertySchema = properties[name] {
                    check(
                        member, against: propertySchema, at: "\(path)/\(escape(name))", definitions: definitions,
                        into: &issues)
                } else if !additionalProperties {
                    issues.append(ValidationIssue(path: "\(path)/\(escape(name))", problem: "is not an allowed field"))
                }
            }

        case .array(let items, let minItems, let maxItems):
            guard case .array(let elements) = value else { return add("must be an array, not \(value.kindName)") }
            if let minItems, elements.count < minItems {
                add("must have at least \(minItems) items, not \(elements.count)")
            }
            if let maxItems, elements.count > maxItems {
                add("must have at most \(maxItems) items, not \(elements.count)")
            }
            for (index, element) in elements.enumerated() {
                check(element, against: items, at: "\(path)/\(index)", definitions: definitions, into: &issues)
            }

        case .string(let allowed, let pattern, _):
            guard case .string(let text) = value else { return add("must be a string, not \(value.kindName)") }
            if let allowed, !allowed.contains(text) {
                add("is '\(text)', which is not one of: \(allowed.joined(separator: ", "))")
            }
            if let pattern, !matches(text, pattern: pattern) {
                add("is '\(text)', which does not match \(pattern)")
            }

        case .number(let minimum, let maximum, let exclusiveMinimum, let exclusiveMaximum, _):
            guard case .number(let number) = value else { return add("must be a number, not \(value.kindName)") }
            if let minimum, number < minimum { add("is \(number), less than the minimum \(minimum)") }
            if let maximum, number > maximum { add("is \(number), more than the maximum \(maximum)") }
            if let exclusiveMinimum, number <= exclusiveMinimum {
                add("is \(number); it must be greater than \(exclusiveMinimum)")
            }
            if let exclusiveMaximum, number >= exclusiveMaximum {
                add("is \(number); it must be less than \(exclusiveMaximum)")
            }

        case .integer:
            guard case .number(let number) = value, number.rounded() == number else {
                return add("must be an integer, not \(value.kindName)")
            }

        case .boolean:
            guard case .bool = value else { return add("must be true or false, not \(value.kindName)") }

        case .const(let expected):
            guard case .string(let text) = value, text == expected else {
                return add("must be '\(expected)'")
            }

        case .ref(let name):
            guard let definition = definitions[name] else {
                return add("cannot be checked: the schema refers to an unknown definition '\(name)'")
            }
            check(value, against: definition, at: path, definitions: definitions, into: &issues)

        case .oneOf(let alternatives):
            let results = alternatives.map { alternative in
                var found: [ValidationIssue] = []
                check(value, against: alternative, at: path, definitions: definitions, into: &found)
                return found
            }
            let matching = results.filter(\.isEmpty).count
            if matching > 1 {
                add("matches \(matching) alternatives; it must match exactly one")
            } else if matching == 0 {
                // For a tagged union, report against the alternative whose `type` matches; for another union
                // discriminated by a constant, such as a hinged door's `style`, against the alternative whose constant
                // matches, or, when the value is none any alternative allows, name every allowed value; otherwise
                // against the alternative that came closest.
                if case .object(let object) = value, case .string(let tag) = object["type"],
                    let tagged = alternatives.firstIndex(where: { $0.typeTag(definitions: definitions) == tag })
                {
                    issues.append(contentsOf: results[tagged])
                } else if case .object(let object) = value, object["type"] != nil,
                    alternatives.contains(where: { $0.typeTag(definitions: definitions) != nil })
                {
                    let tags = alternatives.compactMap { $0.typeTag(definitions: definitions) }
                    issues.append(
                        ValidationIssue(
                            path: "\(path)/type", problem: "must be one of: \(tags.joined(separator: ", "))"))
                } else if case .object(let object) = value,
                    let discriminated = JSONSchema.bestConstantMatch(
                        of: alternatives, in: object, definitions: definitions)
                {
                    issues.append(contentsOf: results[discriminated])
                } else if case .object(let object) = value,
                    let (name, allowed, text) = JSONSchema.discriminator(
                        of: alternatives, refusing: object, definitions: definitions)
                {
                    issues.append(
                        ValidationIssue(
                            path: "\(path)/\(escape(name))",
                            problem: "is '\(text)', which is not one of: \(allowed.joined(separator: ", "))"))
                } else if let closest = results.min(by: { $0.count < $1.count }) {
                    issues.append(contentsOf: closest)
                }
            }
        }
    }

    /// Whether `text` matches `pattern` as the validator reads a schema's `pattern`, so a contract's own validation can
    /// apply the same rule.
    static func matches(_ text: String, pattern: String) -> Bool {
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return expression.firstMatch(in: text, range: range) != nil
    }

    /// Escapes a property name for a JSON Pointer (RFC 6901).
    private static func escape(_ name: String) -> String {
        name.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
    }
}

extension JSONSchema {
    /// The `const` value of an object schema's `type` property, which tags one alternative of a tagged union.
    fileprivate func typeTag(definitions: [String: JSONSchema]) -> String? {
        switch self {
        case .object(let properties, _, _, _):
            if case .const(let tag) = properties["type"] { return tag }
            return nil
        case .ref(let name):
            guard case .object = definitions[name] else { return nil }
            return definitions[name]?.typeTag(definitions: definitions)
        default:
            return nil
        }
    }
}

extension JSONSchema {
    /// The property that tells a union's object alternatives apart, and every value any alternative allows for it, in
    /// order: a property that is a `const` in at least one alternative and a `const` or a string `enum` in all of them.
    /// `nil` when there is none, or an alternative is not an object.
    /// The first property, in name order, that discriminates the alternatives (a constant in at least one, and a
    /// constant or a list of strings in every one) and whose string in `object` none of them allows, with every value
    /// they allow and that string; `nil` when there is none. A discriminator the value leaves out, such as a door's
    /// optional `leaves` (decision 860), is passed over for one it holds, such as its `style`.
    fileprivate static func discriminator(
        of alternatives: [JSONSchema],
        refusing object: [String: JSONValue],
        definitions: [String: JSONSchema]
    ) -> (name: String, allowed: [String], text: String)? {
        let objects = alternatives.map { $0.resolvedProperties(definitions: definitions) }
        guard let first = objects.first, let firstProperties = first, objects.allSatisfy({ $0 != nil }) else {
            return nil
        }
        for name in firstProperties.keys.sorted() {
            guard case .string(let text) = object[name] else { continue }
            var allowed: [String] = []
            var hasConstant = false
            var constrainedEverywhere = true
            for properties in objects.compactMap({ $0 }) {
                switch properties[name] {
                case .const(let value):
                    hasConstant = true
                    if !allowed.contains(value) { allowed.append(value) }
                case .string(let values?, _, _):
                    allowed += values.filter { !allowed.contains($0) }
                default:
                    constrainedEverywhere = false
                }
            }
            if hasConstant && constrainedEverywhere && !allowed.contains(text) { return (name, allowed, text) }
        }
        return nil
    }

    /// The properties of an object schema, through a `ref`; `nil` for any other schema.
    fileprivate func resolvedProperties(definitions: [String: JSONSchema]) -> [String: JSONSchema]? {
        switch self {
        case .object(let properties, _, _, _): properties
        case .ref(let name): definitions[name]?.resolvedProperties(definitions: definitions)
        default: nil
        }
    }

    /// How many of this alternative's constants `object` holds: a hinged pair of doors matches its alternative's
    /// `style` and `leaves`, and a hinged single door its own alternative's `style` alone.
    fileprivate func matchingConstants(in object: [String: JSONValue], definitions: [String: JSONSchema]) -> Int {
        switch self {
        case .object(let properties, _, _, _):
            return properties.filter { name, schema in
                guard case .const(let expected) = schema, case .string(let actual) = object[name] else { return false }
                return actual == expected
            }.count
        case .ref(let name):
            return definitions[name]?.matchingConstants(in: object, definitions: definitions) ?? 0
        default:
            return 0
        }
    }

    /// The alternative whose constants `object` matches most, the first of those tied, or `nil` when it matches none.
    fileprivate static func bestConstantMatch(
        of alternatives: [JSONSchema], in object: [String: JSONValue], definitions: [String: JSONSchema]
    ) -> Int? {
        var best: (index: Int, count: Int)?
        for (index, alternative) in alternatives.enumerated() {
            let count = alternative.matchingConstants(in: object, definitions: definitions)
            if count > 0, count > (best?.count ?? 0) { best = (index, count) }
        }
        return best?.index
    }
}

extension JSONValue {
    fileprivate var kindName: String {
        switch self {
        case .null: "null"
        case .bool: "a boolean"
        case .number: "a number"
        case .string: "a string"
        case .array: "an array"
        case .object: "an object"
        }
    }
}
