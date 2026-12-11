#if os(macOS)
    import Foundation

    /// What `agy`'s `finish` tool checks an answer against, and how the answer is completed afterward (decision 718).
    ///
    /// `finish` refuses an answer that does not match its schema and sends the model back for another turn, which
    /// resends the whole context and thinks again. FoundationModels' schema marks every non-optional property required
    /// and closes every object, so a model that leaves out a field it does not use (a relation's `legs`), sets one to
    /// null, or adds one of its own took about five turns a call. `lenient(_:)` gives `finish` a schema that keeps the
    /// shape (objects closed to properties they do not name, arrays, types and the values an enum allows) with no
    /// `required` and null allowed everywhere. Objects stay closed: with them open, Gemini answered an intent in its own
    /// shape (`width: {minimum, maximum}` for `minimumWidth` and `maximumWidth`) and `finish` took it, so every size was
    /// lost. `completed(_:schema:)` then fills what the answer left out or set to null with the empty value of its type,
    /// so FoundationModels can read it; the conversion in `AtelierDesigner` stays the real check, as it already reads an
    /// empty string or a zero as "not used".
    public enum LenientSchema {
        /// `json` with no `required` and null allowed by every typed schema and enum but the
        /// root, which `agy` requires to be an object; or `json` unchanged if it does not parse.
        public static func lenient(_ json: String) -> String {
            guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return json }
            var loosened = loosen(object)
            // `agy` refuses a root whose type is not exactly "object".
            if var root = loosened as? [String: Any], (object as? [String: Any])?["type"] as? String == "object" {
                root["type"] = "object"
                loosened = root
            }
            guard let data = try? JSONSerialization.data(withJSONObject: loosened, options: [.sortedKeys]) else {
                return json
            }
            return String(decoding: data, as: UTF8.self)
        }

        private static func loosen(_ value: Any) -> Any {
            if let array = value as? [Any] { return array.map(loosen) }
            guard var schema = value as? [String: Any] else { return value }
            schema["required"] = nil
            for (key, child) in schema {
                switch key {
                case "properties", "$defs", "definitions":
                    if let map = child as? [String: Any] { schema[key] = map.mapValues(loosen) }
                case "enum", "const", "default", "examples", "x-order":
                    continue
                default:
                    schema[key] = loosen(child)
                }
            }
            if let type = schema["type"] as? String, type != "null" {
                schema["type"] = [type, "null"]
            }
            if let values = schema["enum"] as? [Any], !values.contains(where: { $0 is NSNull }) {
                schema["enum"] = values + [NSNull()]
            }
            return schema
        }

        /// `answer`, a JSON object, completed against `schema`: every property the schema requires that the answer
        /// leaves out or sets to null takes the empty value of its type (`""`, `0`, `false`, `[]`, or an object
        /// completed the same way); an optional property set to null is removed; a property the schema does not name is
        /// removed. `answer` unchanged when either does not parse.
        public static func completed(_ answer: String, schema: String) -> String {
            guard let value = try? JSONSerialization.jsonObject(with: Data(answer.utf8)),
                let root = try? JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any]
            else { return answer }
            let definitions = root["$defs"] as? [String: Any] ?? root["definitions"] as? [String: Any] ?? [:]
            let filled = complete(value, schema: root, definitions: definitions)
            guard let data = try? JSONSerialization.data(withJSONObject: filled, options: [.sortedKeys]) else {
                return answer
            }
            return String(decoding: data, as: UTF8.self)
        }

        /// The schema `schema` stands for, following a `$ref` to `#/$defs/<name>`.
        private static func resolved(_ schema: [String: Any], _ definitions: [String: Any]) -> [String: Any] {
            guard let reference = schema["$ref"] as? String, let name = reference.split(separator: "/").last,
                let target = definitions[String(name)] as? [String: Any]
            else { return schema }
            return resolved(target, definitions)
        }

        private static func complete(_ value: Any, schema raw: [String: Any], definitions: [String: Any]) -> Any {
            let schema = resolved(raw, definitions)
            if let properties = schema["properties"] as? [String: Any] {
                guard let object = value as? [String: Any] else { return value }
                let required = Set(schema["required"] as? [String] ?? [])
                var result: [String: Any] = [:]
                for (name, child) in properties {
                    guard let childSchema = child as? [String: Any] else { continue }
                    if let present = object[name], !(present is NSNull) {
                        result[name] = complete(present, schema: childSchema, definitions: definitions)
                    } else if required.contains(name) {
                        result[name] = empty(childSchema, definitions)
                    }
                }
                return result
            }
            if let items = schema["items"] as? [String: Any], let array = value as? [Any] {
                return array.filter { !($0 is NSNull) }.map { complete($0, schema: items, definitions: definitions) }
            }
            return value
        }

        /// The empty value of `schema`'s type.
        private static func empty(_ raw: [String: Any], _ definitions: [String: Any]) -> Any {
            let schema = resolved(raw, definitions)
            if schema["properties"] != nil {
                return complete([String: Any](), schema: schema, definitions: definitions)
            }
            let type = schema["type"] as? String ?? "string"
            switch type {
            case "number", "integer": return 0
            case "boolean": return false
            case "array": return [Any]()
            case "object": return [String: Any]()
            default: return ""
            }
        }
    }
#endif
