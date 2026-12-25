import Foundation
import Testing

@testable import AtelierCore

/// `RoomAnswer.featureFinishes`: a set of fixed features finished in one answer (decision 1364).
struct FeatureFinishAnswerTests {
    private static let white = CabinetryContractTests.white
    private static let stone = CabinetryContractTests.stone

    /// `Samples.room` with a base cabinet, a tall cabinet and a wall cabinet.
    private static func kitchen(_ change: (inout [FixedFeature]) -> Void = { _ in }) throws -> Room {
        var room = Samples.room
        room.fixedFeatures = [.baseCabinet, .tallCabinet, .wallCabinet].map { CabinetryContractTests.feature($0) }
        change(&room.fixedFeatures)
        return try room.validated()
    }

    private static func finish(
        _ ids: [String], body: FinishChange = .keep, counter: FinishChange = .keep
    ) -> RoomAnswer {
        .featureFinishes(featureIDs: ids, body: body, counter: counter)
    }

    @Test func oneAnswerFinishesEveryNamedFeature() throws {
        let room = try Self.kitchen()
        let answered = try room.answering(
            Self.finish(["baseCabinet-1", "tallCabinet-1"], body: .set(Self.white), counter: .set(Self.stone)))
        var expected = room
        for index in 0...1 {
            expected.fixedFeatures[index].bodyFinish = Self.white
            expected.fixedFeatures[index].counterFinish = Self.stone
        }
        #expect(answered == expected)
    }

    @Test func keepLeavesAFinishAsItWas() throws {
        let room = try Self.kitchen {
            $0[0].bodyFinish = Self.white
            $0[1].counterFinish = Self.stone
        }
        let countered = try room.answering(
            Self.finish(["baseCabinet-1", "tallCabinet-1"], counter: .set(Self.stone)))
        #expect(countered.fixedFeatures.map(\.bodyFinish) == [Self.white, nil, nil])
        #expect(countered.fixedFeatures.map(\.counterFinish) == [Self.stone, Self.stone, nil])
        let bodied = try room.answering(Self.finish(["tallCabinet-1"], body: .set(Self.white)))
        #expect(bodied.fixedFeatures[1].counterFinish == Self.stone)
    }

    @Test func clearRemovesAFinish() throws {
        let plain = try Self.kitchen()
        let ids = plain.fixedFeatures.map(\.id)
        let finished = try Self.kitchen {
            for index in $0.indices { $0[index].bodyFinish = Self.white }
            $0[0].counterFinish = Self.stone
        }
        // Clearing the counter of a set that holds a wall cabinet, which has none, is not refused.
        #expect(try finished.answering(Self.finish(ids, body: .clear, counter: .clear)) == plain)
        #expect(
            try finished.answering(Self.finish(ids, body: .clear)).fixedFeatures.map(\.counterFinish)
                == [Self.stone, nil, nil])

        // A feature of an earlier kind that loses its finish takes the room back to the version it had.
        let earlier = try Samples.room.validated()
        let id = try #require(earlier.fixedFeatures.first).id
        let dressed = try earlier.answering(Self.finish([id], body: .set(Self.white)))
        #expect(dressed.schemaVersion == Room.cabinetrySchemaVersion)
        let cleared = try dressed.answering(Self.finish([id], body: .clear))
        #expect(try ContractCoding.encoder.encode(cleared) == ContractCoding.encoder.encode(earlier))
    }

    @Test func anUnknownFeatureRefusesTheWholeAnswer() throws {
        let room = try Self.kitchen()
        #expect(throws: RoomAnswerError.unknownElement("island-9")) {
            try room.answering(
                Self.finish(
                    ["baseCabinet-1", "island-9", "tallCabinet-1", "island-10"], body: .set(Self.white)))
        }
        #expect(try room == Self.kitchen())
    }

    @Test func anIDNamedTwiceCountsOnce() throws {
        let room = try Self.kitchen()
        let once = try room.answering(Self.finish(["baseCabinet-1", "tallCabinet-1"], body: .set(Self.white)))
        let twice = try room.answering(
            Self.finish(["baseCabinet-1", "tallCabinet-1", "baseCabinet-1"], body: .set(Self.white)))
        #expect(twice == once)
    }

    @Test func anEmptySetIsRefused() throws {
        let room = try Self.kitchen()
        #expect(throws: RoomAnswerError.emptyFeatureSet) {
            try room.answering(Self.finish([], body: .set(Self.white)))
        }
    }

    @Test func anAnswerThatKeepsBothFinishesIsRefused() throws {
        let room = try Self.kitchen()
        #expect(throws: RoomAnswerError.noChange) { try room.answering(Self.finish(["baseCabinet-1"])) }
    }

    @Test func aCounterOnAWallCabinetIsRefused() throws {
        let room = try Self.kitchen()
        #expect(throws: RoomAnswerError.wrongKind(id: "wallCabinet-1", kind: "wallCabinet")) {
            try room.answering(
                Self.finish(
                    ["baseCabinet-1", "wallCabinet-1"], body: .set(Self.white), counter: .set(Self.stone)))
        }
        let bodied = try room.answering(
            Self.finish(["baseCabinet-1", "wallCabinet-1"], body: .set(Self.white)))
        #expect(bodied.fixedFeatures.map(\.bodyFinish) == [Self.white, nil, Self.white])
    }

    @Test func anInvalidFinishIsRefusedAtTheFeaturesPath() throws {
        let room = try Self.kitchen()
        let bad = SurfaceFinish(kind: .paint, lrv: 120, source: .lab)
        do {
            _ = try room.answering(Self.finish(["baseCabinet-1", "tallCabinet-1"], body: .set(bad)))
            Issue.record("An invalid finish was accepted")
        } catch {
            guard case .invalid(let issues) = error else {
                Issue.record("\(error)")
                return
            }
            #expect(issues.map(\.path) == ["/fixedFeatures/0/bodyFinish/lrv", "/fixedFeatures/1/bodyFinish/lrv"])
        }
    }

    /// A room records what is there, so no built-in takes a designer's suggestion (decisions 1263 and 1364).
    @Test func aDesignersFinishIsRefused() throws {
        let room = try Self.kitchen()
        let suggested = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .designer)
        let problem = "is designer; the room records what is there"
        for (answer, path) in [
            (Self.finish(["baseCabinet-1"], body: .set(suggested)), "/fixedFeatures/0/bodyFinish/source"),
            (Self.finish(["tallCabinet-1"], counter: .set(suggested)), "/fixedFeatures/1/counterFinish/source"),
        ] {
            #expect(throws: RoomAnswerError.invalid([ValidationIssue(path: path, problem: problem)])) {
                try room.answering(answer)
            }
        }
    }

    @Test func theAnswerRoundTrips() throws {
        let changes: [FinishChange] = [.keep, .set(Self.white), .clear]
        for body in changes {
            for counter in changes {
                let answer = Self.finish(["baseCabinet-1", "island-1"], body: body, counter: counter)
                let data = try ContractCoding.encoder.encode(answer)
                #expect(try ContractCoding.decoder.decode(RoomAnswer.self, from: data) == answer)
                #expect(Self.schemaIssues(data).isEmpty)
            }
        }
        let data = try ContractCoding.encoder.encode(
            Self.finish(["island-1"], body: .set(Self.white), counter: .clear))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["type", "featureIDs", "body", "counter"])
        #expect(object["type"] as? String == "featureFinishes")
        #expect(Set((object["body"] as? [String: Any] ?? [:]).keys) == ["type", "finish"])
        #expect(object["counter"] as? [String: String] == ["type": "clear"])
        // An empty set, a change left out and a `set` with no finish match no schema.
        for json in [
            #"{"type":"featureFinishes","featureIDs":[],"body":{"type":"clear"},"counter":{"type":"keep"}}"#,
            #"{"type":"featureFinishes","featureIDs":["island-1"],"body":{"type":"clear"}}"#,
            #"{"type":"featureFinishes","featureIDs":["island-1"],"body":{"type":"set"},"counter":{"type":"keep"}}"#,
        ] {
            #expect(!Self.schemaIssues(Data(json.utf8)).isEmpty, "\(json)")
        }
    }

    @Test func itsHistoryLineIsWrittenAtTheFeatureFinishesVersion() throws {
        #expect(HistoryEntry.featureFinishesSchemaVersion == 18)
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
        #expect(HistoryEntry.featureFinishesSchemaVersion < HistoryEntry.currentSchemaVersion)
        for answer in [
            Self.finish(["island-1"], body: .clear), Self.finish(["island-1"], counter: .set(Self.stone)),
        ] {
            let line = Self.line(answer)
            #expect(line.schemaVersion == HistoryEntry.featureFinishesSchemaVersion)
            let data = try ContractCoding.encoder.encode(line)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
            #expect(
                JSONSchemaValidator.validate(
                    data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions
                ).isEmpty)
        }
    }

    @Test func anEarlierAnswersLineKeepsItsVersion() {
        let answers: [(RoomAnswer, Int)] = [
            (.confirmFixedFeature(featureID: "island-1"), HistoryEntry.roomAnswerSchemaVersion),
            (.surfaces(RoomSurfaces(walls: Self.white)), HistoryEntry.roomSurfacesSchemaVersion),
            (.coverings(nil), HistoryEntry.coveringsSchemaVersion),
            (.removeCloset(closetID: "closet-1"), HistoryEntry.closetSchemaVersion),
        ]
        for (answer, version) in answers {
            #expect(Self.line(answer).schemaVersion == version)
            #expect(version < HistoryEntry.featureFinishesSchemaVersion)
        }
    }

    @Test func aFinishLeavesTheFeaturesOriginAlone() throws {
        let origins: [ElementOrigin?] = [.inferred, .detected, nil]
        let room = try Self.kitchen {
            for index in $0.indices { $0[index].origin = origins[index] }
        }
        let answered = try room.answering(Self.finish(room.fixedFeatures.map(\.id), body: .set(Self.white)))
        #expect(answered.fixedFeatures.map(\.origin) == origins)
        #expect(answered.annotationGaps == room.annotationGaps)
    }

    private static func line(_ answer: RoomAnswer) -> HistoryEntry {
        HistoryEntry(
            timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", roomAnswer: answer, actor: .user)
    }

    private static func schemaIssues(_ data: Data) -> [String] {
        JSONSchemaValidator.validate(
            data, against: RoomAnswer.jsonSchema, definitions: ContractSchemas.definitions
        ).map { "\($0)" }
    }
}
