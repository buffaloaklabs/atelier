import Foundation
import Testing

@testable import AtelierCore

struct LearnedTargetsTests {
    private static let date = Date(timeIntervalSince1970: 1_790_000_000)

    private func learned(_ tendencies: [Tendency]) -> LearnedTargets {
        var learned = LearnedTargets()
        learned.targets = tendencies.map {
            LearnedTargets.Target(
                tendency: $0, acceptedAt: Self.date, liked: 6, disliked: 4, roomTypes: [.livingRoom, .bedroom])
        }
        return learned
    }

    private func issues(_ learned: LearnedTargets) -> [ValidationIssue] {
        do throws(ValidationError) {
            _ = try learned.validated()
            return []
        } catch {
            return error.issues
        }
    }

    @Test func anEmptyFileRoundTrips() throws {
        let data = try ContractCoding.encoder.encode(LearnedTargets())
        let decoded = try ContractCoding.decoder.decode(LearnedTargets.self, from: data)
        #expect(decoded == LearnedTargets())
        #expect(decoded.schemaVersion == 1)
        #expect(try decoded.validated() == decoded)
    }

    /// The date is in the file only once the owner has deleted their history.
    @Test func theDeletionDateIsAbsentUntilThereIsOne() throws {
        let empty = String(decoding: try ContractCoding.encoder.encode(LearnedTargets()), as: UTF8.self)
        #expect(!empty.contains("historyDeletedAt"))
        var deleted = LearnedTargets()
        deleted.historyDeletedAt = Self.date
        let data = try ContractCoding.encoder.encode(deleted)
        #expect(try LearnedTargets.parse(data) == deleted)
        let issues = JSONSchemaValidator.validate(
            data, against: LearnedTargets.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty)
    }

    @Test func aTargetIsFoundByItsMeasure() {
        let lowness = Tendency(measure: .lowness, minimum: 0.6, maximum: nil)
        #expect(learned([lowness]).target(.lowness)?.tendency == lowness)
        #expect(learned([lowness]).target(.floated) == nil)
    }

    @Test func aRepeatedMeasureIsRefused() {
        let found = issues(
            learned([
                Tendency(measure: .lowness, minimum: 0.6, maximum: nil),
                Tendency(measure: .lowness, minimum: nil, maximum: 0.9),
            ]))
        #expect(found.map(\.path) == ["/targets/1/tendency/measure"])
    }

    @Test func aMinimumAboveItsMaximumIsRefused() {
        let found = issues(learned([Tendency(measure: .lowness, minimum: 0.9, maximum: 0.6)]))
        #expect(found.map(\.path) == ["/targets/0/tendency"])
    }

    @Test func aRatioOutsideZeroToOneIsRefused() {
        let found = issues(learned([Tendency(measure: .lowness, minimum: 0.6, maximum: 1.5)]))
        #expect(found.map(\.path) == ["/targets/0/tendency/maximum"])
    }

    @Test func aNewerVersionIsRefused() {
        var newer = LearnedTargets()
        newer.schemaVersion = 2
        var expected = IssueList()
        expected.checkSchemaVersion(2, current: LearnedTargets.currentSchemaVersion)
        #expect(issues(newer) == expected.items)
        #expect(expected.items.count == 1)
    }

    /// A file from a later version may hold parts this one cannot decode, and still reads as newer.
    @Test func aNewerFileOfAnotherShapeReadsAsNewer() {
        let error = #expect(throws: ValidationError.self) {
            try LearnedTargets.parse(Data(#"{"schemaVersion": 2, "targets": {"lowness": 1}}"#.utf8))
        }
        #expect(error?.issues.map(\.path) == ["/schemaVersion"])
        #expect(error?.description.contains("newer") == true)
    }

    /// A file that does not decode is refused with the path of what is wrong.
    @Test func aFileThatDoesNotDecodeNamesWhatIsWrong() {
        let text = #"{"schemaVersion": 1, "targets": [], "declined": [], "history": 3}"#
        let error = #expect(throws: ValidationError.self) { try LearnedTargets.parse(Data(text.utf8)) }
        #expect(error?.issues.map(\.path) == ["/history"])
    }

    @Test func learnedFileMatchesItsSchema() throws {
        var sample = learned([Tendency(measure: .lowness, minimum: 0.6, maximum: nil)])
        let declined = Tendency(measure: .plants, minimum: nil, maximum: 2)
        sample.declined = [LearnedTargets.Declined(proposed: declined, sampleCount: 9, declinedAt: Self.date)]
        sample.history = [
            LearnedTargets.Change(action: .declined, tendency: declined, date: Self.date),
            LearnedTargets.Change(action: .accepted, tendency: sample.targets[0].tendency, date: Self.date),
        ]
        let data = try ContractCoding.encoder.encode(sample)
        #expect(
            JSONSchemaValidator.validate(
                data, against: LearnedTargets.jsonSchema, definitions: ContractSchemas.definitions) == [])
        #expect(try LearnedTargets.parse(data) == sample)
        #expect(ContractSchemas.all.contains { $0.name == "LearnedTargets" })
    }

    @Test func aProfileOfLearnedTargetsAloneIsValid() throws {
        let profile = DesignProfile.learnedOnly([Tendency(measure: .lowness, minimum: 0.6, maximum: nil)])
        #expect(try profile.validated() == profile)
        #expect(profile.id == "learned-taste")
        #expect(profile.kind == .personal)
        #expect(profile.version == 1)
        #expect(profile.summary == "Targets learned from the layouts you rated and kept.")
        #expect(profile.warnings.isEmpty)
    }
}
