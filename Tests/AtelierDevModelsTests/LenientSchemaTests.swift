#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierDevModels

    /// The schema `agy`'s `finish` checks an intent against, and the answer completed afterward (decision 718).
    struct LenientSchemaTests {
        private var intentSchema: String {
            get throws { String(decoding: try JSONEncoder().encode(IntentProposal.generationSchema), as: UTF8.self) }
        }

        /// An intent that writes only what it uses: no zone's focal fields, a relation with only its kind and item, a
        /// null where a field does not apply.
        private let minimalIntent = #"""
            {"zones":[{"id":"conversation","purpose":"conversation"}],
             "items":[{"id":"sofa-1","kind":"sofa","zoneID":"conversation","minimumWidth":1.9,"maximumWidth":2.1,
                       "minimumDepth":0.85,"maximumDepth":0.95,"minimumHeight":0.78,"maximumHeight":0.88,
                       "required":true,"isAnchor":true,"mount":"floor"}],
             "relations":[{"kind":"againstWall","item":"sofa-1","target":null,"minimum":null}],
             "styleName":"warm minimal","rationale":"A sofa against the wall."}
            """#

        @Test func finishAcceptsAMinimalIntentThatFoundationModelsSchemaRefuses() throws {
            let schema = try intentSchema
            let answer = try JSONSerialization.jsonObject(with: Data(minimalIntent.utf8))
            let strict = try #require(try JSONSerialization.jsonObject(with: Data(schema.utf8)) as? [String: Any])
            let lenient = try #require(
                try JSONSerialization.jsonObject(with: Data(LenientSchema.lenient(schema).utf8)) as? [String: Any])
            #expect(!SchemaCheck(root: strict).problems(answer).isEmpty)
            #expect(SchemaCheck(root: lenient).problems(answer) == [])
            // The lenient schema still checks types and enums.
            let wrongKind = try JSONSerialization.jsonObject(
                with: Data(minimalIntent.replacingOccurrences(of: #""kind":"sofa""#, with: #""kind":"throne""#).utf8))
            #expect(!SchemaCheck(root: lenient).problems(wrongKind).isEmpty)
        }

        /// Gemini's first answer under an open schema: sizes as ranges of its own naming, which `finish` must refuse
        /// so the model answers in the schema's names.
        @Test func finishRefusesAnItemInAShapeOfItsOwn() throws {
            let lenient = try #require(
                try JSONSerialization.jsonObject(with: Data(LenientSchema.lenient(try intentSchema).utf8))
                    as? [String: Any])
            let invented = minimalIntent.replacingOccurrences(
                of: #""minimumWidth":1.9,"maximumWidth":2.1,"#, with: #""width":{"minimum":1.9,"maximum":2.1},"#)
            #expect(invented != minimalIntent)
            let answer = try JSONSerialization.jsonObject(with: Data(invented.utf8))
            #expect(!SchemaCheck(root: lenient).problems(answer).isEmpty)
        }

        @Test func theCompletedAnswerReachesTheConversionIntact() async throws {
            let schema = try intentSchema
            let completed = LenientSchema.completed(minimalIntent, schema: schema)
            let object = try #require(try JSONSerialization.jsonObject(with: Data(completed.utf8)) as? [String: Any])
            // Every field FoundationModels requires is filled; an unused enum reads "", which the conversion takes as unset.
            let zone = try #require((object["zones"] as? [[String: Any]])?.first)
            #expect(zone["focalKind"] as? String == "")
            #expect(zone["focalOffset"] as? Double == 0)
            let relation = try #require((object["relations"] as? [[String: Any]])?.first)
            #expect(relation["items"] as? [String] == [])
            #expect(relation["minimum"] == nil)

            // Through a session and the conversion, as the intent path reads it.
            let event: [String: Any] = [
                "event": "result",
                "result": [
                    "status": "SUCCESS", "response": "",
                    "structured_output": try JSONSerialization.jsonObject(with: Data(minimalIntent.utf8)),
                    "usage": ["input_tokens": 100, "output_tokens": 50],
                ],
            ]
            var output = try JSONSerialization.data(withJSONObject: event)
            output.append(0x0A)
            let model = AntigravityLanguageModel(
                model: "gemini-4-neon-high", runner: FakeSubprocess(stdout: output), environment: [:])
            let proposal = try await LanguageModelSession(model: model).respond(
                to: "Design the room.", generating: IntentProposal.self
            ).content
            let room = try FixtureCatalog().room("living-rect")
            let brief = DesignBrief(
                text: "A sofa.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: [])
            let converted = proposal.converted(for: room, brief: brief)
            #expect(converted.droppedItemIDs.isEmpty)
            #expect(converted.droppedRelations.isEmpty)
            #expect(converted.intent.items.map(\.id) == ["sofa-1"])
        }

        @Test func lenientKeepsTheShapeAndDropsRequired() throws {
            let lenient = LenientSchema.lenient(
                #"{"type":"object","additionalProperties":false,"required":["a"],"properties":{"a":{"type":"string","enum":["x","y"]}}}"#
            )
            let object = try #require(try JSONSerialization.jsonObject(with: Data(lenient.utf8)) as? [String: Any])
            #expect(object["required"] == nil)
            #expect(object["additionalProperties"] as? Bool == false)
            #expect(object["type"] as? String == "object")
            let a = try #require((object["properties"] as? [String: Any])?["a"] as? [String: Any])
            #expect(a["type"] as? [String] == ["string", "null"])
            #expect((a["enum"] as? [Any])?.count == 3)
        }
    }

    /// A small JSON Schema check, enough for FoundationModels' schemas: `type` (one or a list), `enum`, `properties`,
    /// `required`, `additionalProperties: false`, `items` and `$ref` into `$defs`.
    struct SchemaCheck {
        var root: [String: Any]

        func problems(_ value: Any) -> [String] { check(value, root, "") }

        private func check(_ value: Any, _ raw: [String: Any], _ path: String) -> [String] {
            var schema = raw
            if let reference = schema["$ref"] as? String, let name = reference.split(separator: "/").last {
                schema = (root["$defs"] as? [String: Any])?[String(name)] as? [String: Any] ?? [:]
            }
            var found: [String] = []
            let types = (schema["type"] as? [String]) ?? (schema["type"] as? String).map { [$0] }
            if let types, !types.contains(where: { matches(value, $0) }) {
                return ["\(path): not \(types)"]
            }
            if let values = schema["enum"] as? [Any],
                !values.contains(where: { ($0 as? NSObject)?.isEqual(value) == true })
            {
                found.append("\(path): not in enum")
            }
            if let object = value as? [String: Any] {
                let properties = schema["properties"] as? [String: Any] ?? [:]
                for name in schema["required"] as? [String] ?? [] where object[name] == nil {
                    found.append("\(path)/\(name): missing")
                }
                for (name, child) in object {
                    if let childSchema = properties[name] as? [String: Any] {
                        found += check(child, childSchema, "\(path)/\(name)")
                    } else if schema["additionalProperties"] as? Bool == false {
                        found.append("\(path)/\(name): not allowed")
                    }
                }
            }
            if let array = value as? [Any], let items = schema["items"] as? [String: Any] {
                for (index, element) in array.enumerated() { found += check(element, items, "\(path)/\(index)") }
            }
            return found
        }

        private func matches(_ value: Any, _ type: String) -> Bool {
            switch type {
            case "null": value is NSNull
            case "string": value is String
            case "boolean": (value as? NSNumber).map { CFGetTypeID($0) == CFBooleanGetTypeID() } ?? false
            case "number", "integer":
                (value as? NSNumber).map { CFGetTypeID($0) != CFBooleanGetTypeID() } ?? false
            case "array": value is [Any]
            case "object": value is [String: Any]
            default: true
            }
        }
    }
#endif
