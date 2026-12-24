import AtelierCore
import Testing

@testable import AtelierStudio

/// The Built-ins group's rows and the finish sheet's scopes (decision 1377), over `dining-cabinets`: four base cabinets
/// in Made-up Navy and one tall one along `wall-1`, three wall cabinets over them, and an oak island.
struct BuiltInFinishesTests {
    private let room: Room
    private let sage = SurfaceFinish(
        kind: .paint, color: LabColor(l: 70, a: -8, b: 10), name: "Made-up Sage", source: .lab)

    init() throws {
        room = try fixtureCatalog.room("dining-cabinets")
    }

    private func scope(_ reach: FeatureFinishScope.Reach, of id: String, in room: Room) throws -> FeatureFinishScope {
        try #require(BuiltInFinishes.scopes(for: id, in: room).first { $0.reach == reach })
    }

    private func withFireplace(_ finish: SurfaceFinish?) -> Room {
        var room = room
        room.fixedFeatures.append(
            FixedFeature(
                id: "fireplace-1", kind: .fireplace,
                footprint: OrientedBox(center: Vec2(x: 3, z: 0.2), width: 1, depth: 0.4, yawDegrees: 0), height: 1.2,
                blocksFloor: true, bodyFinish: finish))
        return room
    }

    @Test func theRowsArePerRunAndKindThenTheIsland() throws {
        let rows = BuiltInFinishes.rows(in: room)
        #expect(
            rows.map(\.title) == [
                "Base cabinets · wall-1 · 4", "Wall cabinets · wall-1 · 3", "Tall cabinet · tallCabinet-1",
                "Island · island-1",
            ])
        #expect(
            rows.map(\.id) == [
                "run:baseCabinet-1/baseCabinet", "run:baseCabinet-1/wallCabinet", "run:baseCabinet-1/tallCabinet",
                "run:island-1/island",
            ])
        #expect(rows[0].featureIDs == (1...4).map { "baseCabinet-\($0)" })
        let navy = try #require(room.fixedFeature("baseCabinet-1")?.bodyFinish)
        let oak = try #require(room.fixedFeature("island-1")?.bodyFinish)
        #expect(rows.map(\.body) == [.one(navy), .notSet, .notSet, .one(oak)])
        #expect(
            rows.map { FinishText.builtIns($0.body) } == [
                "Paint · Made-up Navy", "Not set", "Not set", "Wood · Made-up Oak",
            ])
    }

    /// Another finish, and none at all, are both unlike the rest.
    @Test func aRowWithTwoFinishesIsMixed() throws {
        for finish in [sage, nil] {
            var room = room
            let index = try #require(room.fixedFeatures.firstIndex { $0.id == "baseCabinet-3" })
            room.fixedFeatures[index].bodyFinish = finish
            let row = BuiltInFinishes.rows(in: room)[0]
            #expect(row.body == .mixed && FinishText.builtIns(row.body) == "Mixed")
            #expect(
                BuiltInFinishes.finish(of: try scope(.allCabinetry, of: "baseCabinet-1", in: room), in: room) == .mixed)
        }
    }

    /// Two runs of as many cabinets along one wall are told apart.
    @Test func twoRunsAlikeAreToldApart() throws {
        var room = room
        room.fixedFeatures.removeAll { $0.id != "baseCabinet-1" && $0.id != "baseCabinet-2" }
        for (index, z) in [2.4, 3.0].enumerated() {
            var cabinet = room.fixedFeatures[0]
            cabinet.id = "baseCabinet-\(index + 5)"
            cabinet.footprint.center.z = z
            room.fixedFeatures.append(cabinet)
        }
        #expect(
            BuiltInFinishes.rows(in: room).map(\.title) == [
                "Base cabinets · wall-1 · 2 from baseCabinet-1", "Base cabinets · wall-1 · 2 from baseCabinet-5",
            ])
    }

    @Test func aFinishedFireplaceGetsARow() throws {
        let row = try #require(BuiltInFinishes.rows(in: withFireplace(sage)).last)
        #expect(
            row
                == BuiltInRow(
                    id: "fireplace-1", title: "Fireplace · fireplace-1", featureIDs: ["fireplace-1"], body: .one(sage)))
    }

    /// So a finish that was cleared can be set again (decision 1472).
    @Test func anUnfinishedFireplaceKeepsItsRow() throws {
        let row = try #require(BuiltInFinishes.rows(in: withFireplace(nil)).last)
        #expect(row.title == "Fireplace · fireplace-1" && row.featureIDs == ["fireplace-1"])
        #expect(row.body == .notSet && FinishText.builtIns(row.body) == "Not set")
    }

    /// Nobody finishes a vent or an outlet, so one has a row only when it holds a finish already.
    @Test(arguments: [FixedFeature.Kind.vent, .outlet])
    func aVentOrOutletHasARowOnlyWithAFinish(kind: FixedFeature.Kind) {
        var room = withFireplace(nil)
        room.fixedFeatures[room.fixedFeatures.count - 1].kind = kind
        #expect(BuiltInFinishes.rows(in: room) == BuiltInFinishes.rows(in: self.room))
        room.fixedFeatures[room.fixedFeatures.count - 1].bodyFinish = sage
        #expect(BuiltInFinishes.rows(in: room).last?.featureIDs == ["fireplace-1"])
    }

    @Test func theScopesRunNarrowToWideAndSkipEqualSets() throws {
        #expect(
            BuiltInFinishes.scopes(for: "baseCabinet-2", in: room).map(\.label) == [
                "This cabinet", "The base cabinets of this run (4)", "This run (8)", "All cabinetry in the room (9)",
            ])
        #expect(
            BuiltInFinishes.scopes(for: "tallCabinet-1", in: room).map(\.label) == [
                "This cabinet", "This run (8)", "All cabinetry in the room (9)",
            ])
        #expect(
            BuiltInFinishes.scopes(for: "island-1", in: room).map(\.label) == [
                "This island", "All cabinetry in the room (9)",
            ])
        var apart = room
        apart.fixedFeatures.append(
            FixedFeature(
                id: "baseCabinet-9", kind: .baseCabinet,
                footprint: OrientedBox(center: Vec2(x: 3, z: 4), width: 0.6, depth: 0.6, yawDegrees: 180), height: 0.9,
                blocksFloor: true))
        let scopes = BuiltInFinishes.scopes(for: "baseCabinet-9", in: apart)
        #expect(
            scopes.map(\.label) == [
                "This cabinet", "Every base cabinet in the room (5)", "All cabinetry in the room (10)",
            ])
        #expect(scopes.allSatisfy { $0.reach == .feature || $0.label.hasSuffix("(\($0.featureIDs.count))") })
        #expect(BuiltInFinishes.scopes(for: "made-up-9", in: room).isEmpty)
    }

    @Test func aFireplacesOnlyScopeIsItself() {
        #expect(
            BuiltInFinishes.scopes(for: "fireplace-1", in: withFireplace(nil)) == [
                FeatureFinishScope(reach: .feature, featureIDs: ["fireplace-1"], label: "This fireplace")
            ])
    }

    /// Shelving has no plural, and a built-in from before cabinets had kinds is called a built-in.
    @Test func shelvingAndAnOlderBuiltInAreInWords() throws {
        var room = room
        for (index, x) in [1.0, 4.0].enumerated() {
            room.fixedFeatures.append(
                FixedFeature(
                    id: "shelving-\(index + 1)", kind: .shelving,
                    footprint: OrientedBox(center: Vec2(x: x, z: 2.2), width: 0.6, depth: 0.3, yawDegrees: 0),
                    height: 2, blocksFloor: true))
        }
        room.fixedFeatures.append(
            FixedFeature(
                id: "builtIn-1", kind: .builtIn,
                footprint: OrientedBox(center: Vec2(x: 2.5, z: 3.2), width: 0.6, depth: 0.3, yawDegrees: 0), height: 2,
                blocksFloor: true, bodyFinish: sage))
        #expect(
            BuiltInFinishes.scopes(for: "shelving-1", in: room).map(\.label) == [
                "This built-in shelving", "All built-in shelving in the room (2)", "All cabinetry in the room (11)",
            ])
        #expect(BuiltInFinishes.scopes(for: "builtIn-1", in: room).map(\.label) == ["This built-in"])
        #expect(BuiltInFinishes.rows(in: room).last?.title == "Built-in · builtIn-1")
    }

    @Test func savingTheSameFinishIsNoAnswer() throws {
        let navy = try #require(room.fixedFeature("baseCabinet-1")?.bodyFinish)
        let base = try scope(.kindInRun, of: "baseCabinet-1", in: room)
        #expect(BuiltInFinishes.answer(navy, for: base, in: room) == nil)
        #expect(
            BuiltInFinishes.answer(sage, for: base, in: room)
                == .featureFinishes(featureIDs: base.featureIDs, body: .set(sage), counter: .keep))
        #expect(BuiltInFinishes.answer(navy, for: try scope(.run, of: "baseCabinet-1", in: room), in: room) != nil)
    }

    @Test func clearingWritesAClear() throws {
        let base = try scope(.kindInRun, of: "baseCabinet-1", in: room)
        #expect(
            BuiltInFinishes.answer(nil, for: base, in: room)
                == .featureFinishes(featureIDs: base.featureIDs, body: .clear, counter: .keep))
        #expect(BuiltInFinishes.answer(nil, for: try scope(.feature, of: "tallCabinet-1", in: room), in: room) == nil)
        // A feature that is gone makes an answer, which the room refuses, rather than nothing to do.
        let gone = FeatureFinishScope(reach: .feature, featureIDs: ["made-up-9"], label: "This cabinet")
        #expect(
            BuiltInFinishes.answer(nil, for: gone, in: room)
                == .featureFinishes(featureIDs: ["made-up-9"], body: .clear, counter: .keep))
    }

    @Test func aGoneFeatureIsNamed() throws {
        let island = try #require(room.fixedFeature("island-1"))
        let base = room.fixedFeatures.filter { $0.kind == .baseCabinet }
        #expect(
            BuiltInFinishes.gone([island])
                == "The island island-1 is no longer in this room, so the finish was not saved.")
        #expect(
            BuiltInFinishes.gone(Array(base.prefix(2)))
                == "The base cabinets baseCabinet-1 and baseCabinet-2 are no longer in this room, so the finish was not "
                + "saved.")
    }
}
