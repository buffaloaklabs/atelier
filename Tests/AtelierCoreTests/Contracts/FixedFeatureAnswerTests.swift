import Foundation
import Testing

@testable import AtelierCore

/// `RoomAnswer.setFixedFeatures` and `removeFixedFeatures`: a room's cabinets added, changed and taken out by hand
/// (decision 1725).
struct FixedFeatureAnswerTests {
    private static let white = CabinetryContractTests.white
    private static let stone = CabinetryContractTests.stone

    /// `Samples.room` with a finished base cabinet from a plan.
    private static func kitchen(_ change: (inout FixedFeature) -> Void = { _ in }) throws -> Room {
        var cabinet = CabinetryContractTests.feature(.baseCabinet)
        cabinet.origin = .inferred
        cabinet.bodyFinish = white
        cabinet.counterFinish = stone
        cabinet.sourceUID = "a17e0301.00000001"
        change(&cabinet)
        var room = CabinetryContractTests.room(with: cabinet)
        room.schemaVersion = room.lowestSchemaVersion
        return try room.validated()
    }

    private static func cabinet(in room: Room) throws -> FixedFeature {
        try #require(room.fixedFeature("baseCabinet-1"))
    }

    // MARK: Changing one

    @Test func aMoveKeepsTheFinishesAndTheSourceID() throws {
        let room = try Self.kitchen()
        #expect(room.annotationGaps.contains(.inferredFixedFeature(featureID: "baseCabinet-1")))
        // What the answer holds of the finishes and the uid is not read.
        var moved = CabinetryContractTests.feature(.baseCabinet)
        moved.footprint.center.x = 2
        moved.height = 0.9
        moved.sourceUID = "a17e0301.00000009"
        moved.bodyFinish = Self.stone
        let answered = try room.answering(.setFixedFeatures([moved]))
        var expected = room
        let index = try #require(room.fixedFeatures.firstIndex { $0.id == "baseCabinet-1" })
        expected.fixedFeatures[index].footprint.center.x = 2
        expected.fixedFeatures[index].height = 0.9
        expected.fixedFeatures[index].origin = .annotated
        #expect(answered == expected)
        #expect(!answered.annotationGaps.contains(.inferredFixedFeature(featureID: "baseCabinet-1")))
    }

    @Test func aKindWithNoCounterLosesTheCountersFinish() throws {
        let room = try Self.kitchen()
        var hung = try Self.cabinet(in: room)
        hung.kind = .wallCabinet
        hung.blocksFloor = false
        hung.elevation = 1.372
        let answered = try Self.cabinet(in: try room.answering(.setFixedFeatures([hung])))
        #expect(answered.kind == .wallCabinet && answered.elevation == 1.372 && !answered.blocksFloor)
        #expect(answered.bodyFinish == Self.white && answered.counterFinish == nil)
    }

    @Test func aNewFeatureKeepsTheIDItIsGivenAndHasNoSourceID() throws {
        let room = try Self.kitchen()
        var island = CabinetryContractTests.feature(.island)
        island.id = "island-7"
        island.footprint.center = Vec2(x: 2, z: 2.5)
        island.sourceUID = "a17e0301.00000009"
        let answered = try room.answering(.setFixedFeatures([island]))
        let added = try #require(answered.fixedFeatures.last)
        #expect(added.id == "island-7" && added.sourceUID == nil && added.origin == .annotated)
        #expect(Array(answered.fixedFeatures.dropLast()) == room.fixedFeatures)
    }

    @Test func aRoomWithNoCabinetryLeftGoesBackToItsVersion() throws {
        let plain = try Samples.room.validated()
        let room = try Self.kitchen()
        #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
        let removed = try room.answering(.removeFixedFeatures(featureIDs: ["baseCabinet-1"], sourceUIDs: [:]))
        #expect(try ContractCoding.encoder.encode(removed) == ContractCoding.encoder.encode(plain))
        let added = try plain.answering(.setFixedFeatures([CabinetryContractTests.feature(.baseCabinet)]))
        #expect(added.schemaVersion == Room.cabinetrySchemaVersion)
        // A fireplace moved by hand needs no later version.
        var fireplace = try #require(plain.fixedFeatures.first)
        fireplace.footprint.center.x += 0.1
        #expect(try plain.answering(.setFixedFeatures([fireplace])).schemaVersion == plain.schemaVersion)
    }

    // MARK: Refusals

    @Test func whatIsRefused() throws {
        let room = try Self.kitchen()
        let cabinet = try Self.cabinet(in: room)
        let refusals: [(RoomAnswer, RoomAnswerError)] = [
            (.setFixedFeatures([]), .emptyFeatureSet),
            (.removeFixedFeatures(featureIDs: [], sourceUIDs: [:]), .emptyFeatureSet),
            (.setFixedFeatures([cabinet, cabinet]), .featureNamedTwice("baseCabinet-1")),
            (
                .removeFixedFeatures(featureIDs: ["baseCabinet-1", "baseCabinet-1"], sourceUIDs: [:]),
                .featureNamedTwice("baseCabinet-1")
            ),
            // The same place and size is no change, though the origin would be.
            (.setFixedFeatures([cabinet]), .noChange),
            (
                .removeFixedFeatures(featureIDs: ["baseCabinet-1", "island-9"], sourceUIDs: [:]),
                .unknownElement("island-9")
            ),
        ]
        for (answer, error) in refusals {
            #expect(throws: error) { try room.answering(answer) }
        }
    }

    @Test func whatValidationRefuses() throws {
        let room = try Self.kitchen()
        let index = try #require(room.fixedFeatures.firstIndex { $0.id == "baseCabinet-1" })
        let changes: [((inout FixedFeature) -> Void, String)] = [
            ({ $0.footprint.center.x = -1 }, "/fixedFeatures/\(index)/footprint"),
            ({ $0.height = 0 }, "/fixedFeatures/\(index)/height"),
            ({ $0.elevation = 2.5 }, "/fixedFeatures/\(index)/elevation"),
        ]
        for (change, path) in changes {
            var cabinet = try Self.cabinet(in: room)
            change(&cabinet)
            do {
                _ = try room.answering(.setFixedFeatures([cabinet]))
                Issue.record("Nothing was refused at \(path)")
            } catch {
                guard case .invalid(let issues) = error else {
                    Issue.record("\(error)")
                    continue
                }
                #expect(issues.map(\.path) == [path])
            }
        }
    }

    // MARK: The answers as JSON

    @Test func theAnswersRoundTripAndMatchTheirSchema() throws {
        let answers: [RoomAnswer] = [
            .setFixedFeatures([CabinetryContractTests.feature(.baseCabinet), CabinetryContractTests.feature(.island)]),
            .removeFixedFeatures(
                featureIDs: ["baseCabinet-1", "island-1"], sourceUIDs: ["baseCabinet-1": "a17e0301.00000001"]),
            .removeFixedFeatures(featureIDs: ["island-1"], sourceUIDs: [:]),
        ]
        for answer in answers {
            let line = HistoryEntry(
                timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", roomAnswer: answer,
                actor: .user)
            #expect(line.schemaVersion == 20)
            #expect(HistoryEntry.schemaVersion(for: answer) == HistoryEntry.fixedFeatureEditsSchemaVersion)
            let data = try ContractCoding.encoder.encode(line)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
            let issues = JSONSchemaValidator.validate(
                data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues.isEmpty, "\(issues)")
        }
    }

    /// No other line's version moved, so a build at 19 still reads every one it read before.
    @Test func onlyTheseAnswersAreAtTheirVersion() {
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.closetFeaturesSchemaVersion)
        #expect(
            HistoryEntry.schemaVersion(for: .confirmFixedFeature(featureID: "island-1"))
                == HistoryEntry.roomAnswerSchemaVersion)
        #expect(
            HistoryEntry.schemaVersion(for: .featureFinishes(featureIDs: ["island-1"], body: .clear, counter: .keep))
                == HistoryEntry.featureFinishesSchemaVersion)
        #expect(Room.currentSchemaVersion == Room.closetFeaturesSchemaVersion)
    }

    // MARK: New IDs

    @Test func aNewIDIsAboveEveryNumberUsed() throws {
        let room = try Self.kitchen()
        var numbers = FeatureNumbers(room: room, usedIDs: ["baseCabinet-4", "island-x", "door-9"])
        #expect(numbers.named(CabinetryContractTests.feature(.baseCabinet)).id == "baseCabinet-5")
        #expect(numbers.named(CabinetryContractTests.feature(.baseCabinet)).id == "baseCabinet-6")
        #expect(numbers.named(CabinetryContractTests.feature(.island)).id == "island-1")
        // The room's closet door is `closet-1`.
        #expect(numbers.named(CabinetryContractTests.feature(.closet)).id == "closet-2")
    }
}
