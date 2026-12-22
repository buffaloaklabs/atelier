import Foundation
import Testing

@testable import AtelierCore

/// `GenerationInput`: how a generation's photo was prepared, on the catalog entry (decision 1331).
struct GenerationInputTests {
    static let source = String(repeating: "a", count: 64)
    static let prepared = String(repeating: "b", count: 64)

    static func cutOut() -> GenerationInput {
        GenerationInput(
            instruction: "Keep only the chair.", method: .cutOut, sourceSHA256: source,
            sourceURL: "https://images.example.com/chair-1.jpg", preparedSHA256: prepared,
            preparedFile: GenerationInput.preparedFileName, instructionModel: "claude-code:claude-sonnet-5-5")
    }

    static func edit() -> GenerationInput {
        GenerationInput(
            instruction: "Remove the books on the table.", method: .edit, sourceSHA256: source, ownPhoto: true,
            preparedSHA256: prepared,
            edit: GenerationInput.Edit(
                service: "tripo", model: "seedream_v5", requestID: "made-up-edit-task",
                cost: Money(amount: Decimal(string: "0.05")!, currency: "USD")))
    }

    @Test func anEntryWithoutAnInputEncodesAsBefore() throws {
        let entry = CatalogEntryTests.sample()
        #expect(entry.generationInput == nil)
        let data = try ContractCoding.encoder.encode(entry)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["generationInput"] == nil)
        #expect(object["schemaVersion"] as? Int == 1)
    }

    @Test func anInputRoundTrips() throws {
        for input in [GenerationInputTests.cutOut(), GenerationInputTests.edit()] {
            var entry = CatalogEntryTests.sample()
            entry.generationInput = input
            let data = try ContractCoding.encoder.encode(entry)
            let decoded = try ContractCoding.decoder.decode(CatalogEntry.self, from: data)
            #expect(decoded == entry)
            #expect(try decoded.validated() == entry)
            #expect(decoded.schemaVersion == 1)
            let issues = JSONSchemaValidator.validate(
                data, against: CatalogEntry.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues == [], "\(issues)")
        }
    }

    @Test func theOwnersPhotoIsWrittenOnlyAsTrue() throws {
        let page = try ContractCoding.encoder.encode(GenerationInputTests.cutOut())
        #expect(!String(decoding: page, as: UTF8.self).contains("ownPhoto"))
        let own = try ContractCoding.encoder.encode(GenerationInputTests.edit())
        #expect(String(decoding: own, as: UTF8.self).contains("\"ownPhoto\" : true"))
    }

    @Test func validationReportsABadDigestAnOverlongInstructionAndAStrayEdit() {
        var stray = GenerationInputTests.cutOut()
        stray.sourceSHA256 = String(repeating: "a", count: 63)
        stray.instruction = String(repeating: "x", count: GenerationInput.maximumInstructionLength + 1)
        stray.edit = GenerationInputTests.edit().edit
        var missing = GenerationInputTests.edit()
        missing.edit = nil
        let issues = stray.issues(at: "/generationInput") + missing.issues(at: "/generationInput")
        #expect(issues.count == 4, "\(issues)")
        #expect(
            Set(issues.map(\.path)) == [
                "/generationInput/sourceSHA256", "/generationInput/instruction", "/generationInput/edit",
            ])
        #expect(issues.filter { $0.path == "/generationInput/edit" }.count == 2)

        var entry = CatalogEntryTests.sample()
        entry.generationInput = stray
        #expect(throws: ValidationError.self) { try entry.validated() }
        do {
            _ = try entry.validated()
        } catch {
            #expect(error.issues.contains { $0.path == "/generationInput/sourceSHA256" })
        }
    }

    @Test func aGoodInputHasNoIssues() {
        #expect(GenerationInputTests.cutOut().issues(at: "/input") == [])
        #expect(GenerationInputTests.edit().issues(at: "/input") == [])
        // A service may charge nothing for an edit (decision 1337).
        var free = GenerationInputTests.edit()
        free.edit?.cost = Money(amount: 0, currency: "USD")
        #expect(free.issues(at: "/input") == [])
        var hand = GenerationInputTests.cutOut()
        hand.instruction = nil
        hand.instructionModel = nil
        #expect(hand.issues(at: "/input") == [])
    }

    @Test func validationReportsTheRest() {
        var input = GenerationInputTests.cutOut()
        input.preparedSHA256 = String(repeating: "B", count: 64)
        input.preparedFile = "photos/../entry.json"
        input.sourceURL = "file:///tmp/chair.jpg"
        input.ownPhoto = false
        input.instructionModel = " "
        let paths = Set(input.issues(at: "").map(\.path))
        #expect(paths == ["/preparedSHA256", "/preparedFile", "/sourceURL", "/ownPhoto", "/instructionModel"])

        var edit = GenerationInputTests.edit()
        edit.sourceURL = "https://images.example.com/chair-1.jpg"
        edit.edit?.cost = Money(amount: -1, currency: "usd")
        edit.edit?.requestID = ""
        let editPaths = Set(edit.issues(at: "").map(\.path))
        #expect(editPaths == ["/sourceURL", "/edit/cost/amount", "/edit/cost/currency", "/edit/requestID"])
    }
}
