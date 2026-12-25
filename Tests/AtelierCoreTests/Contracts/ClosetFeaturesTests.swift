import Foundation
import Testing

@testable import AtelierCore

/// What is built into a closet: stored on the closet, checked against it, changed by the answers that change the room's
/// own built-ins, and read by the rules only for the closet's items (decisions 1810 to 1812).
struct ClosetFeaturesTests {
    private static let white = CabinetryContractTests.white

    /// Shelves 2 m long against the far wall of `ClosetSamples.hallCloset()`, facing its doors.
    private static func shelves(_ change: (inout FixedFeature) -> Void = { _ in }) -> FixedFeature {
        var shelves = FixedFeature(
            id: "shelving-1", kind: .shelving,
            footprint: OrientedBox(center: Vec2(x: 7.945, z: 1.5), width: 2, depth: 0.35, yawDegrees: 270),
            height: 2, blocksFloor: true, origin: .annotated)
        change(&shelves)
        return shelves
    }

    /// A cabinet hung over the shelves' end.
    private static let hung = shelves {
        $0.id = "wallCabinet-1"
        $0.kind = .wallCabinet
        $0.footprint = OrientedBox(center: Vec2(x: 7.2, z: 0.15), width: 0.6, depth: 0.3, yawDegrees: 0)
        $0.height = 0.6
        $0.elevation = 1.4
        $0.blocksFloor = false
    }

    private static let plain = ClosetSamples.hallWithCloset()

    private static func hall(_ features: [FixedFeature]? = [shelves()]) -> Room {
        var room = plain
        room.closets?[0].fixedFeatures = features
        return room
    }

    private static func encoded(_ value: some Encodable) throws -> String {
        String(decoding: try ContractCoding.encoder.encode(value), as: UTF8.self)
    }

    private static func issues(_ answer: RoomAnswer, in room: Room) -> [ValidationIssue]? {
        do {
            _ = try room.answering(answer)
            return nil
        } catch {
            if case .invalid(let issues) = error { return issues }
            return []
        }
    }

    // MARK: The version and the bytes

    @Test func onlyAClosetWithBuiltInsRaisesTheVersion() throws {
        #expect(Room.closetFeaturesSchemaVersion == 12 && Self.plain.schemaVersion == 10)
        let room = try Self.hall().validated()
        #expect(room.schemaVersion == 12)
        // A plain feature in a closet needs it as much as cabinetry does.
        #expect(try Self.hall([Self.shelves { $0.kind = .builtIn }]).validated().schemaVersion == 12)
        #expect(!(try Self.encoded(Self.plain)).contains("\"fixedFeatures\" : [\n        "))
        // An empty list is none, and a room without any keeps its bytes.
        let emptied = try Self.hall([]).validated()
        #expect(try Self.encoded(emptied) == Self.encoded(Self.plain))
        let removed = try room.answering(.removeFixedFeatures(featureIDs: ["shelving-1"], sourceUIDs: [:]))
        #expect(try Self.encoded(removed) == Self.encoded(Self.plain))
    }

    @Test func aRoomWithThemRoundTripsAndMatchesItsSchema() throws {
        let room = try Self.hall([Self.shelves { $0.bodyFinish = Self.white }, Self.hung]).validated()
        let data = try ContractCoding.encoder.encode(room)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data).validated() == room)
        let issues = JSONSchemaValidator.validate(
            data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
    }

    // MARK: Validation

    @Test func whatAClosetRefuses() {
        let cases: [((inout FixedFeature) -> Void, String, String)] = [
            ({ $0.footprint.center.x = 8.1 }, "footprint", "puts 'shelving-1' outside the closet's outline"),
            // In the room, not the closet.
            ({ $0.footprint.center.x = 3 }, "footprint", "outside the closet's outline"),
            ({ $0.height = 2.5 }, "height", "puts the top of 'shelving-1' above the closet's ceiling"),
            ({ $0.elevation = 0.6 }, "height", "above the closet's ceiling"),
            ({ $0.elevation = -0.1 }, "elevation", "is negative"),
            ({ $0.height = 0 }, "height", ""),
            ({ $0.kind = .fireplace }, "kind", "is a fireplace"),
            ({ $0.id = "door-6" }, "id", "already the ID of something else"),
            ({ $0.id = "closet-1" }, "id", "already the ID of something else"),
            ({ $0.sourceUID = " " }, "sourceUID", "is empty"),
            ({ $0.footprint.yawDegrees = 400 }, "footprint/yawDegrees", ""),
        ]
        for (change, field, words) in cases {
            let issues = Self.hall([Self.shelves(change)]).normalized().issues
            #expect(issues.map(\.path) == ["/closets/0/fixedFeatures/0/\(field)"], "\(issues)")
            #expect(words.isEmpty || issues.first?.problem.contains(words) == true, "\(issues)")
        }
    }

    @Test func anIDAndASourceIDAreUsedOnce() {
        var room = Self.hall([Self.shelves { $0.sourceUID = "a" }, Self.shelves { $0.sourceUID = "a" }])
        #expect(
            room.normalized().issues.map(\.path)
                == ["/closets/0/fixedFeatures/1/id", "/closets/0/fixedFeatures/1/sourceUID"])
        room = Self.hall([Self.shelves { $0.sourceUID = "a" }])
        room.fixedFeatures = [
            Self.shelves {
                $0.footprint.center = Vec2(x: 3, z: 1.5)
                $0.sourceUID = "a"
            }
        ]
        #expect(
            room.normalized().issues.map(\.path)
                == ["/closets/0/fixedFeatures/0/id", "/closets/0/fixedFeatures/0/sourceUID"])
    }

    // MARK: Changing them by hand

    @Test func aNewOneGoesIntoTheClosetNamed() throws {
        let answered = try Self.plain.answering(.setFixedFeatures([Self.shelves()], closetID: "closet-1"))
        #expect(answered == (try Self.hall().validated()))
        #expect(answered.fixedFeatures.isEmpty && answered.allFixedFeatures.map(\.id) == ["shelving-1"])
        #expect(answered.closet(holding: "shelving-1")?.id == "closet-1")
        #expect(throws: RoomAnswerError.unknownElement("closet-9")) {
            try Self.plain.answering(.setFixedFeatures([Self.shelves()], closetID: "closet-9"))
        }
        // With no closet named it is the room's, which does not reach that far.
        #expect(
            Self.issues(.setFixedFeatures([Self.shelves()]), in: Self.plain)?.map(\.path) == [
                "/fixedFeatures/0/footprint"
            ])
    }

    @Test func oneThatIsThereIsChangedWhereItIs() throws {
        let room = try Self.hall([
            Self.shelves {
                $0.bodyFinish = Self.white
                $0.sourceUID = "a17e0301.00000001"
                $0.origin = .inferred
            }, Self.hung,
        ]).validated()
        #expect(room.annotationGaps.contains(.inferredFixedFeature(featureID: "shelving-1")))
        let moved = try room.answering(.setFixedFeatures([Self.shelves { $0.footprint.center.z = 1.4 }]))
        var expected = room
        expected.closets?[0].fixedFeatures?[0].footprint.center.z = 1.4
        expected.closets?[0].fixedFeatures?[0].origin = .annotated
        #expect(moved == expected)
        #expect(throws: RoomAnswerError.noChange) {
            try room.answering(.setFixedFeatures([Self.shelves()], closetID: "closet-1"))
        }
        let confirmed = try room.answering(.confirmFixedFeature(featureID: "shelving-1"))
        #expect(confirmed.placedFeature("shelving-1")?.origin == .annotated)
        let finished = try room.answering(
            .featureFinishes(featureIDs: ["shelving-1", "wallCabinet-1"], body: .set(Self.white), counter: .keep))
        #expect(finished.closets?[0].fixedFeatures?.map(\.bodyFinish) == [Self.white, Self.white])
        let cleared = try finished.answering(
            .featureFinishes(featureIDs: ["shelving-1"], body: .clear, counter: .keep))
        #expect(cleared.closets?[0].fixedFeatures?.map(\.bodyFinish) == [nil, Self.white])
        let removed = try room.answering(.removeFixedFeatures(featureIDs: ["shelving-1"], sourceUIDs: [:]))
        #expect(removed.closets?[0].fixedFeatures == [Self.hung])
        #expect(removed.schemaVersion == 12)
    }

    @Test func aChangedClosetKeepsThemAndRefusesALengthTheyDoNotFit() throws {
        let room = try Self.hall().validated()
        var closet = try #require(room.closets?.first)
        closet.name = "Walk-in"
        // What the answer carries of them is not read, and a closet's sheet sends none.
        closet.fixedFeatures = [Self.hung]
        #expect(try room.answering(.setCloset(closet)).closets?[0].fixedFeatures == [Self.shelves()])
        #expect(
            try room.answering(.setCloset(closet.withoutFixedFeatures))
                == room.answering(.setCloset(closet)))
        var shallow = closet
        shallow.outline = closet.outline.map { Vec2(x: min($0.x, 7.8), z: $0.z) }
        let narrow = try #require(Self.issues(.setCloset(shallow), in: room))
        #expect(narrow.map(\.problem) == ["puts 'shelving-1' outside the closet's outline"])
        // The hung one's top is at 2.0 m, and the door's at 2.03 m.
        var low = closet
        low.ceilingHeight = 2.1
        let tall = try Self.hall([Self.shelves { $0.height = 2.3 }]).validated()
        #expect(
            Self.issues(.setCloset(low), in: tall)?.map(\.problem)
                == ["puts the top of 'shelving-1' above the closet's ceiling"])
        #expect(try Self.encoded(room.answering(.removeCloset(closetID: "closet-1"))).contains("shelving") == false)
    }

    // MARK: The history

    @Test func aLineIsAt21OnlyWhenItBuildsIntoACloset() throws {
        let inCloset = RoomAnswer.setFixedFeatures([Self.shelves()], closetID: "closet-1")
        var built = ClosetSamples.hallCloset()
        built.fixedFeatures = [Self.shelves()]
        let expected: [(RoomAnswer, Int)] = [
            (inCloset, 21), (.addCloset(built, door: nil), 21),
            (.setFixedFeatures([Self.shelves()]), 20),
            (.removeFixedFeatures(featureIDs: ["shelving-1"], sourceUIDs: [:]), 20),
            (.addCloset(ClosetSamples.hallCloset(), door: nil), 16), (.setCloset(ClosetSamples.hallCloset()), 16),
            (.removeCloset(closetID: "closet-1"), 16),
        ]
        for (answer, version) in expected {
            let line = HistoryEntry(
                timestamp: Date(timeIntervalSince1970: 1_790_000_000), variant: "main", roomAnswer: answer,
                actor: .user)
            #expect(line.schemaVersion == version)
            let data = try ContractCoding.encoder.encode(line)
            #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
            let issues = JSONSchemaValidator.validate(
                data, against: HistoryEntry.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues.isEmpty, "\(issues)")
        }
        #expect(!(try Self.encoded(RoomAnswer.setFixedFeatures([Self.shelves()]))).contains("closetID"))
    }

    // MARK: New IDs

    @Test func aNewIDSkipsAClosetsBuiltIns() throws {
        let room = try Self.hall([
            Self.shelves(),
            Self.shelves {
                $0.id = "closet-2"
                $0.kind = .closet
                $0.footprint = Self.hung.footprint
            },
        ]).validated()
        var numbers = FeatureNumbers(room: room)
        #expect(numbers.named(Self.shelves()).id == "shelving-2")
        #expect(room.nextClosetID == "closet-3")
    }

    // MARK: The rules

    @Test func onlyTheClosetsItemsAnswerToThem() throws {
        let plain = Self.plain
        let built = try Self.hall().validated()
        var roomDresser = ClosetSamples.dresser(at: Vec2(x: 3, z: 2.775))
        roomDresser.yawDegrees = 180
        let roomAlone = makeLayout(items: [roomDresser], roomID: "hall")
        #expect(
            try Self.encoded(RuleCatalog.standard.evaluate(room: plain, layout: roomAlone))
                == Self.encoded(RuleCatalog.standard.evaluate(room: built, layout: roomAlone)))

        let inTheWay = makeLayout(items: [ClosetSamples.dresser(at: Vec2(x: 7.895, z: 1.5))], roomID: "hall")
        #expect(RuleCatalog.standard.evaluate(room: plain, layout: inTheWay).isValid)
        let report = RuleCatalog.standard.evaluate(room: built, layout: inTheWay)
        let failures = report.findings.filter { $0.status == .fail && $0.severity == .hard }
        #expect(failures.map(\.ruleID) == ["fixedFeatureClear"])
        let failure = try #require(failures.first)
        #expect(failure.closetID == "closet-1" && failure.featureIDs == ["shelving-1"])
        #expect(failure.message.hasPrefix("In closet-1: "))

        // The owner may ignore it, and a finding that names no built-in of that closet may not be.
        let room = try PreparedRoom(built)
        let index = try #require(report.findings.firstIndex { $0.ruleID == "fixedFeatureClear" && $0.status == .fail })
        let identity = try #require(report.findingIdentities[index])
        let ignore = try #require(
            IgnoredFinding(
                report.findings[index], identity: identity,
                problems: FindingProblems.problems(
                    of: report.findings[index], identity: identity, in: room, layout: inTheWay),
                note: nil, at: Date(timeIntervalSince1970: 1_790_000_000)))
        let kept = EditApplier.apply([.ignoreFinding(ignore)], to: inTheWay, in: room)
        #expect(kept.refused.isEmpty, "\(kept.refused)")
        let refused = EditApplier.apply([.ignoreFinding(ignore)], to: inTheWay, in: try PreparedRoom(plain))
        #expect(refused.refused.map(\.reason) == [.unknownSubject])
    }

    /// A dresser on the closet's end wall whose corner stands in the shelves is moved along that wall.
    @Test func repairMovesAClosetsItemOffThem() throws {
        let shelves = Self.shelves { $0.footprint.center.z = 1.7 }
        let room = try PreparedRoom(try Self.hall([shelves]).validated())
        var dresser = ClosetSamples.dresser(at: Vec2(x: 7.55, z: 2.775))
        dresser.size.width = 0.6
        dresser.yawDegrees = 180
        let layout = makeLayout(items: [dresser], roomID: "hall")
        #expect(!RuleCatalog.standard.evaluate(room: room.room, layout: layout).isValid)
        let result = LayoutRepairer.repair(layout, in: room)
        let moved = try #require(result.layout?.item("dresser-9"), "\(result.log)")
        #expect(ClosetRegions.closetID(of: moved, in: room.room) == "closet-1")
        #expect(moved.position != dresser.position)
        #expect(!moved.footprint.shape.overlaps(shelves.footprint.shape, tolerance: 0.001))
    }

    /// Nothing else reads them: not the solver, a layout's focal points or the notes on what a room looks like.
    @Test func theRoomItselfIsAsItWas() throws {
        let built = try Self.hall([Self.shelves { $0.bodyFinish = Self.white }]).validated()
        #expect(built.fixedFeature("shelving-1") == nil)
        let (before, after) = (try PreparedRoom(Self.plain), try PreparedRoom(built))
        #expect(before.blockingFeatures.isEmpty && after.blockingFeatures.isEmpty)
        #expect(
            AppearanceNotes.make(room: built, layout: nil, images: [:]).text
                == AppearanceNotes.make(room: Self.plain, layout: nil, images: [:]).text)
        var facing = makeLayout(items: [ClosetSamples.dresser(at: Vec2(x: 3, z: 1.5))], roomID: "hall")
        facing.zones = [Zone(id: "zone-1", purpose: .storage, focalPoint: .feature(id: "shelving-1"))]
        #expect(throws: ValidationError.self) { try facing.validated(in: built) }
    }
}
