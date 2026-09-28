#if os(macOS)
    import Foundation

    /// Converts an encoded `GenerationSchema` into what both vendors' strict structured outputs accept: every object
    /// (even one without properties) lists all of its properties as required and sets `additionalProperties: false`,
    /// and FoundationModels' own
    /// `x-order` and `title` keywords are dropped (Claude's strict validator rejects them).
    public enum StrictSchema {
        /// The strict form of `json`, or `json` unchanged if it does not parse.
        public static func from(_ json: String) -> String {
            guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) else { return json }
            let fixed = strict(schema: object)
            guard let data = try? JSONSerialization.data(withJSONObject: fixed, options: [.sortedKeys]) else {
                return json
            }
            return String(decoding: data, as: UTF8.self)
        }

        /// One schema: its keywords are cleaned, and every subschema inside it is visited.
        private static func strict(schema value: Any) -> Any {
            if let array = value as? [Any] { return array.map(strict(schema:)) }
            guard var schema = value as? [String: Any] else { return value }
            schema["x-order"] = nil
            schema["title"] = nil
            for (key, child) in schema {
                switch key {
                case "properties", "$defs", "definitions":
                    // A map from names to schemas: the names are data, so a property called `title` stays.
                    if let map = child as? [String: Any] { schema[key] = map.mapValues(strict(schema:)) }
                case "enum", "const", "required", "default", "examples":
                    continue
                default:
                    schema[key] = strict(schema: child)
                }
            }
            if let properties = schema["properties"] as? [String: Any] {
                schema["required"] = properties.keys.sorted()
                schema["additionalProperties"] = false
            } else if schema["type"] as? String == "object" {
                // An object with no declared properties is closed too: strict validators want both keys everywhere.
                schema["required"] = [String]()
                schema["additionalProperties"] = false
            }
            return schema
        }
    }
#endif
