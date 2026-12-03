import Foundation
import Testing

@testable import AtelierCore

/// `HouseManifest`: `house.json`, the house's name and its rooms in order (decision 252).
struct HouseManifestTests {
    @Test func roundTrips() throws {
        let data = try ContractCoding.encoder.encode(Samples.house)
        #expect(try ContractCoding.decoder.decode(HouseManifest.self, from: data) == Samples.house)
    }

    @Test func theSampleValidates() throws {
        #expect(try Samples.house.validated() == Samples.house)
    }

    @Test func aSlugThatIsNotValidIsReported() {
        let house = HouseManifest(name: "Home", rooms: ["living", "Living Room"])
        #expect(throws: ValidationError.self) { try house.validated() }
        #expect(issues(house).map(\.path) == ["/rooms/1"])
    }

    @Test func aSlugListedTwiceIsReported() {
        #expect(issues(HouseManifest(name: "Home", rooms: ["living", "living"])).map(\.path) == ["/rooms/1"])
    }

    @Test func aNewerSchemaVersionIsReported() {
        #expect(issues(HouseManifest(schemaVersion: 2, name: "Home", rooms: [])).map(\.path) == ["/schemaVersion"])
    }

    @Test func anEmptyNameIsReported() {
        #expect(issues(HouseManifest(name: "", rooms: ["living"])).map(\.path) == ["/name"])
    }

    @Test func slugs() {
        #expect(HouseManifest.isValidSlug("living-room"))
        #expect(HouseManifest.isValidSlug(String(repeating: "a", count: 80)))
        for slug in ["", "../x", "Living", String(repeating: "a", count: 81), "living room", "café"] {
            #expect(!HouseManifest.isValidSlug(slug), "\(slug)")
        }
    }

    @Test func theSampleMatchesItsSchema() throws {
        let issues = JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(Samples.house), against: HouseManifest.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(issues == [])
    }

    @Test func theSchemaRefusesASlugThatIsNotValid() throws {
        let data = Data(#"{"schemaVersion": 1, "name": "Home", "rooms": ["living", "../x"]}"#.utf8)
        let issues = JSONSchemaValidator.validate(
            data, against: HouseManifest.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.map(\.path) == ["/rooms/1"])
    }

    private func issues(_ house: HouseManifest) -> [ValidationIssue] {
        do {
            _ = try house.validated()
            return []
        } catch {
            return error.issues
        }
    }
}
