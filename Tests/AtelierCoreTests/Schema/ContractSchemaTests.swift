import Foundation
import Testing

@testable import AtelierCore

struct ContractSchemaTests {
    private let definitions = ContractSchemas.definitions

    private func issues(_ value: some Encodable, against schema: JSONSchema) throws -> [ValidationIssue] {
        JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(value), against: schema, definitions: definitions)
    }

    /// The sample layout as a mutable JSON object.
    private func layoutObject() throws -> [String: Any] {
        let data = try ContractCoding.encoder.encode(Samples.layout)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func issues(layoutObject object: [String: Any]) throws -> [ValidationIssue] {
        let data = try JSONSerialization.data(withJSONObject: object)
        return JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: definitions)
    }

    @Test func everyFixtureValidatesAgainstItsSchema() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        #expect(!catalog.rooms().isEmpty)
        for name in catalog.rooms() {
            let data = try Data(contentsOf: catalog.roomURL(name))
            #expect(
                JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: definitions) == [], "\(name)")
            for variant in catalog.layouts(forRoom: name) {
                let layout = try Data(contentsOf: catalog.layoutURL(room: name, variant: variant))
                let found = JSONSchemaValidator.validate(layout, against: Layout.jsonSchema, definitions: definitions)
                #expect(found == [], "\(name)/\(variant)")
            }
        }
    }

    @Test func encodedContractValidatesAgainstItsSchema() throws {
        #expect(try issues(Samples.room, against: Room.jsonSchema) == [])
        #expect(try issues(Samples.layout, against: Layout.jsonSchema) == [])
        #expect(try issues(Samples.intent, against: DesignIntent.jsonSchema) == [])
        #expect(try issues(Samples.manifest, against: ProjectManifest.jsonSchema) == [])
        for operation in Samples.editOperations {
            #expect(try issues(operation, against: EditOperation.jsonSchema) == [], "\(operation)")
        }
    }

    @Test func samplesCoverEveryTaggedCase() throws {
        func tags(_ values: [some Encodable]) throws -> Set<String> {
            Set(
                try values.map { value in
                    let data = try ContractCoding.encoder.encode(value)
                    let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                    return object?["type"] as? String ?? ""
                })
        }
        #expect(try tags(Samples.relationships) == Set(Relationship.Tag.allCases.map(\.rawValue)))
        #expect(try tags(Samples.editOperations) == Set(EditOperation.Tag.allCases.map(\.rawValue)))
        #expect(try tags(Samples.layout.zones.compactMap(\.focalPoint)) == Set(FocalPoint.Tag.allCases.map(\.rawValue)))
    }

    @Test func schemaRejectsUnknownFurnitureKind() throws {
        var object = try layoutObject()
        var items = try #require(object["items"] as? [[String: Any]])
        items[0]["kind"] = "hovercraft"
        object["items"] = items
        let found = try issues(layoutObject: object)
        #expect(found.count == 1)
        #expect(found.first?.path == "/items/0/kind")
        #expect(found.first?.problem.contains("hovercraft") == true)
    }

    @Test func schemaRejectsMissingRequiredField() throws {
        var object = try layoutObject()
        object["roomID"] = nil
        let found = try issues(layoutObject: object)
        #expect(found == [ValidationIssue(path: "/roomID", problem: "is required but missing")])
    }

    @Test func schemaRejectsUnknownField() throws {
        var object = try layoutObject()
        object["color"] = "red"
        let found = try issues(layoutObject: object)
        #expect(found.map(\.path) == ["/color"])
    }

    @Test func validatorReportsPathOfTheOffendingValue() throws {
        var object = try layoutObject()
        var items = try #require(object["items"] as? [[String: Any]])
        var size = try #require(items[2]["size"] as? [String: Any])
        size["width"] = "wide"
        items[2]["size"] = size
        object["items"] = items
        let found = try issues(layoutObject: object)
        #expect(found.map(\.path) == ["/items/2/size/width"])
    }

    @Test func validatorChecksMinimumAndPattern() throws {
        var object = try layoutObject()
        var items = try #require(object["items"] as? [[String: Any]])
        var size = try #require(items[1]["size"] as? [String: Any])
        size["height"] = -0.5
        items[1]["size"] = size
        object["items"] = items
        var provenance = try #require(object["provenance"] as? [String: Any])
        provenance["createdAt"] = "yesterday"
        object["provenance"] = provenance
        let found = try issues(layoutObject: object)
        #expect(Set(found.map(\.path)) == ["/items/1/size/height", "/provenance/createdAt"])
    }

    /// The sample layout with item 0's `size.width` and `yawDegrees` replaced, checked against the schema.
    private func issues(width: Double, yawDegrees: Double) throws -> [ValidationIssue] {
        var object = try layoutObject()
        var items = try #require(object["items"] as? [[String: Any]])
        var size = try #require(items[0]["size"] as? [String: Any])
        size["width"] = width
        items[0]["size"] = size
        items[0]["yawDegrees"] = yawDegrees
        object["items"] = items
        return try issues(layoutObject: object)
    }

    @Test func sizesMustBeStrictlyPositive() throws {
        #expect(try issues(width: 0, yawDegrees: 0).map(\.path) == ["/items/0/size/width"])
        #expect(try issues(width: 0.001, yawDegrees: 0) == [])
    }

    @Test func yawMustBeBelow360() throws {
        #expect(try issues(width: 1, yawDegrees: 360).map(\.path) == ["/items/0/yawDegrees"])
        #expect(try issues(width: 1, yawDegrees: -90).map(\.path) == ["/items/0/yawDegrees"])
        #expect(try issues(width: 1, yawDegrees: 359.9) == [])
    }

    @Test func exclusiveBoundsAreWrittenAsExclusiveKeywords() throws {
        let schema = JSONSchema.number(
            minimum: nil, maximum: nil, exclusiveMinimum: 0, exclusiveMaximum: 360, description: nil)
        let object = try #require(
            try JSONSerialization.jsonObject(with: schema.encoded(definitions: [:])) as? [String: Any])
        #expect(object["exclusiveMinimum"] as? Double == 0)
        #expect(object["exclusiveMaximum"] as? Double == 360)
        #expect(object["minimum"] == nil && object["maximum"] == nil)
    }

    @Test func unknownEditOperationTypeIsRejected() {
        let data = Data(#"{"type": "teleport", "itemID": "sofa-1"}"#.utf8)
        let found = JSONSchemaValidator.validate(data, against: EditOperation.jsonSchema, definitions: definitions)
        #expect(!found.isEmpty)
    }

    @Test func validatorDistinguishesBooleansFromNumbers() {
        let schema = JSONSchema.object(
            properties: ["flag": .boolean, "count": .integer], required: ["flag", "count"],
            additionalProperties: false, description: nil)
        let good = Data(#"{"flag": true, "count": 3}"#.utf8)
        let bad = Data(#"{"flag": 1, "count": 2.5}"#.utf8)
        #expect(JSONSchemaValidator.validate(good, against: schema, definitions: [:]) == [])
        #expect(
            Set(JSONSchemaValidator.validate(bad, against: schema, definitions: [:]).map(\.path)) == [
                "/flag", "/count",
            ])
    }

    @Test func malformedJSONIsAnIssueNotACrash() {
        let found = JSONSchemaValidator.validate(Data("{".utf8), against: Room.jsonSchema, definitions: definitions)
        #expect(found.map(\.path) == [""])
    }

    @Test func encodedSchemaIsDraft2020WithDefinitions() throws {
        let data = Room.jsonSchema.encoded(definitions: definitions)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["$schema"] as? String == "https://json-schema.org/draft/2020-12/schema")
        let defs = try #require(object["$defs"] as? [String: Any])
        #expect(defs["Vec2"] != nil)
        #expect(defs["PlacedItem"] == nil)
    }

    @Test func checkedInSchemasAreCurrent() throws {
        let directory = fixturesRoot.deletingLastPathComponent().appendingPathComponent("schemas")
        for file in ContractSchemas.files() {
            let checkedIn = try Data(contentsOf: directory.appendingPathComponent(file.name))
            #expect(checkedIn == file.data, "\(file.name) is stale; run `just schema`")
        }
    }
}
