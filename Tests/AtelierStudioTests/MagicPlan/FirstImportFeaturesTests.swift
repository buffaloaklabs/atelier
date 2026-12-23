import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A plan's cabinets and other fixed objects proposed, and brought in, as a room is first added to the house (decision
/// 1374). Made-up plans only.
struct FirstImportFeaturesTests {
    private typealias Export = SyntheticMagicPlanExport

    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// Runs `body` with a new house's import library, and removes the house.
    private func withLibrary(_ body: (ImportLibrary, URL) throws -> Void) throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        try body(ImportLibrary(house: house), directory)
    }

    private func create(_ export: Export, in library: ImportLibrary, _ directory: URL) throws -> ImportRecord {
        let plan = directory.appending(path: UUID().uuidString)
        try export.write(to: plan)
        return try library.create(from: plan, at: date)
    }

    /// `dining-rect` with the made-up cabinets of decision 1373.
    private func cabinets() throws -> Export {
        var export = Export.row(of: [try fixtureCatalog.room("dining-rect").validated()])
        try export.addCabinets()
        return export
    }

    /// A 5 × 4 m kitchen with no openings.
    private func kitchen(_ furniture: [Export.FurnitureSpec], uid: String? = nil, floor: String = "Made-up Floor")
        -> Export.FloorSpec
    {
        var room = Export.RoomSpec(
            type: "Kitchen", label: "Made-up Kitchen", origin: Vec2(x: 2, z: 3),
            points: [Vec2(x: 0, z: 0), Vec2(x: 5, z: 0), Vec2(x: 5, z: 4), Vec2(x: 0, z: 4)], ceilingHeight: 2.5,
            furniture: furniture)
        room.uid = uid
        return .init(floorType: 0, floorName: floor, rooms: [room])
    }

    private func bytes(_ room: Room) throws -> Data { try ContractCoding.encoder.encode(room) }

    // MARK: Groups

    @Test func theMadeUpPlansCabinetsGroupByRun() throws {
        try withLibrary { library, directory in
            let record = try create(try cabinets(), in: library, directory)
            let room = record.rooms[0].room
            let reading = library.features(of: 0, in: record.id)
            let groups = FeatureProposalGroups.groups(of: reading, in: room)
            #expect(groups.count == 2)
            #expect(Set(groups[0].proposalIDs) == Set((1...8).map { "mu-cab-\($0)" }))
            #expect(groups[0].id == "run:" + groups[0].proposalIDs[0])
            let wall = try #require(
                CabinetRuns.find(in: reading.adding(Set(reading.proposals.map(\.id)), to: room))
                    .first { !$0.wallIDs.isEmpty }?.wallIDs.first)
            #expect(groups[0].title == "Base cabinets along \(wall): 5, 7′ 6″, with 3 wall cabinets")
            #expect(groups[1].proposalIDs == ["mu-cab-9"] && groups[1].title == reading.proposals[8].words)

            let lines = reading.proposals.map { FeatureProposalGroups.line(for: $0, in: room) }
            #expect(lines[0].hasPrefix("Base cabinet against \(wall), "))
            #expect(lines[1].contains(" · slid 0′ 1″ back inside"))
            #expect(lines.indices.filter { lines[$0].contains("slid") } == [1])
            #expect(lines.indices.filter { lines[$0].contains(" · height to confirm") } == [3])
            #expect(lines.indices.filter { lines[$0].contains(" · hung at 4′ 6″, to confirm") } == [5, 6, 7])
        }
    }

    /// The Add sheet's line and the review's box say what was assumed of an object in the same words.
    @Test func theAddSheetAndTheReviewSayTheSameOfAnObject() throws {
        try withLibrary { library, directory in
            let record = try create(try cabinets(), in: library, directory)
            let reading = library.features(of: 0, in: record.id)
            let slug = try library.add(
                0, of: record.id, name: "Made-up Kitchen", ceilingHeight: record.rooms[0].room.ceilingHeight,
                roomType: .other
            ).slug
            let plan = try BuiltInsFinder.review(forRoom: slug, house: library.house).plan
            func said(_ line: String) -> [String] {
                line.components(separatedBy: " · ").filter {
                    $0.hasPrefix("slid ") || $0.hasSuffix("to confirm") || $0.contains("assumed")
                }
            }
            #expect(plan.proposals.map(\.id) == reading.proposals.map(\.id))
            let lines = reading.proposals.map { said(FeatureProposalGroups.line(for: $0, in: record.rooms[0].room)) }
            #expect(plan.proposals.map { said(RoomUpdateText.label($0, in: plan)) } == lines)
            #expect(lines[1] == ["slid 0′ 1″ back inside"] && lines[3] == ["height to confirm"])
            #expect(lines[5] == ["hung at 4′ 6″, to confirm"])
        }
    }

    @Test func otherObjectsFollowTheRunsAndUnplacedOnesComeLast() throws {
        let export = Export(floors: [
            kitchen([
                .plain("fireplace", width: 1, depth: 0.4, height: 1, at: Vec2(x: 8, z: 2), uid: "mu-far"),
                .plain("radiator2", width: 1, depth: 0.2, height: 0.6, at: Vec2(x: 2.5, z: 3.9), uid: "mu-rad"),
                .plain("basecabinet15.us", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 2, z: 0.3), uid: "mu-a"),
                .plain("basecabinet15.us", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 2.6, z: 0.3), uid: "mu-b"),
            ])
        ])
        try withLibrary { library, directory in
            let record = try create(export, in: library, directory)
            let reading = library.features(of: 0, in: record.id)
            let groups = FeatureProposalGroups.groups(of: reading, in: record.rooms[0].room)
            #expect(groups.map { Set($0.proposalIDs) } == [["mu-a", "mu-b"], ["mu-rad"], ["mu-far"]])
            #expect(groups.dropFirst().map(\.title) == ["Radiator", "Fireplace"])
            let far = FeatureProposalGroups.line(for: reading.proposals[0], in: record.rooms[0].room)
            #expect(far == "Fireplace: outside the room, so not brought in")
            let radiator = FeatureProposalGroups.line(for: reading.proposals[1], in: record.rooms[0].room)
            #expect(radiator.contains(" · matched by name"))
        }
    }

    // MARK: Adding a room

    @Test func addingARoomWritesItsChosenFeatures() throws {
        try withLibrary { library, directory in
            let record = try create(try cabinets(), in: library, directory)
            let chosen = Set((1...5).map { "mu-cab-\($0)" })
            let added = try library.add(
                0, of: record.id, name: "Made-up Dining", ceilingHeight: record.rooms[0].room.ceilingHeight,
                roomType: .other, features: chosen)
            let room = try library.house.store(forRoom: added.slug).room()
            #expect(room.fixedFeatures.map(\.id) == (1...5).map { "baseCabinet-\($0)" })
            #expect(Set(room.fixedFeatures.compactMap(\.sourceUID)) == chosen)
            #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
            // The record says nothing of them.
            let stored = try library.record(record.id)
            #expect(stored.schemaVersion == 1 && stored.rooms[0].status == .added(slug: added.slug))
        }
    }

    @Test func addingWithNoneChosenWritesTodaysRoom() throws {
        try withLibrary { library, directory in
            let record = try create(try cabinets(), in: library, directory)
            let found = record.rooms[0].room
            let added = try library.add(
                0, of: record.id, name: "Made-up Dining", ceilingHeight: found.ceilingHeight, roomType: .other)
            var expected = try found.answering(.ceilingHeight(found.ceilingHeight))
            (expected.name, expected.id, expected.roomType) = ("Made-up Dining", added.slug, .other)
            let room = try library.house.store(forRoom: added.slug).room()
            #expect(try bytes(room) == bytes(expected))
            #expect(room.fixedFeatures.isEmpty && room.schemaVersion < Room.cabinetrySchemaVersion)
        }
    }

    @Test func aRoomTakesItsFeaturesAndItsCloset() throws {
        var export = Export.withClosets([try fixtureCatalog.room("bedroom-rect").validated()])
        export.floors[0].rooms[0].furniture.append(
            .plain("islandkitchen", width: 1, depth: 0.6, height: 0.9, at: Vec2(x: 2, z: 2), uid: "mu-island"))
        try withLibrary { library, directory in
            let record = try create(export, in: library, directory)
            let added = try library.addReporting(
                0, of: record.id, name: "Made-up Bedroom", ceilingHeight: record.rooms[0].room.ceilingHeight,
                roomType: .bedroom, closets: nil, features: ["mu-island"])
            let room = try library.house.store(forRoom: added.room.slug).room()
            #expect(added.notAttached.isEmpty)
            #expect(room.closets?.map(\.name) == ["Made-up Reach-in"])
            #expect(room.fixedFeatures.map(\.id) == ["island-1"])
            #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
        }
    }

    /// A closet lower than its door is left out with its own words (decision 1430), and the objects chosen with it come in.
    @Test func aLowClosetIsLeftOutAndTheChosenObjectsAreNot() throws {
        var export = Export.withClosets([try fixtureCatalog.room("bedroom-rect").validated()])
        export.floors[0].rooms[0].furniture.append(
            .plain("islandkitchen", width: 1, depth: 0.6, height: 0.9, at: Vec2(x: 2, z: 2), uid: "mu-island"))
        try withLibrary { library, directory in
            var record = try create(export, in: library, directory)
            let closet = try #require(record.rooms[0].adjoining?.firstIndex { $0.recognized })
            record.rooms[0].adjoining?[closet].closet.ceilingHeight = 1.9
            try library.save(record)
            let added = try library.addReporting(
                0, of: record.id, name: "Made-up Bedroom", ceilingHeight: record.rooms[0].room.ceilingHeight,
                roomType: .bedroom, closets: nil, features: ["mu-island"])
            let words = try #require(added.notAttached.first)
            #expect(added.notAttached.count == 1 && words.hasPrefix("Made-up Reach-in was not attached: "))
            #expect(!words.contains("object"))
            let room = try library.house.store(forRoom: added.room.slug).room()
            #expect(room.closets == nil && room.fixedFeatures.map(\.id) == ["island-1"])
            #expect(added.builtInsLeft.isEmpty)
        }
    }

    @Test func aWallCabinetFitsTheCeilingTheOwnerTyped() throws {
        let export = Export(floors: [
            kitchen([
                .plain("wallcabinet", width: 0.8, depth: 0.3, height: 0.762, at: Vec2(x: 2, z: 0.15), uid: "mu-wall")
            ])
        ])
        try withLibrary { library, directory in
            let record = try create(export, in: library, directory)
            #expect(library.features(of: 0, in: record.id).proposals[0].feature.elevation == 1.372)
            let added = try library.add(
                0, of: record.id, name: "Made-up Kitchen", ceilingHeight: 2.1, roomType: .other,
                features: ["mu-wall"])
            let cabinet = try #require(try library.house.store(forRoom: added.slug).room().fixedFeatures.first)
            #expect(abs(cabinet.bottom - (2.1 - 0.762)) < 1e-9 && cabinet.top <= 2.1 + 1e-9)
        }
    }

    // MARK: Refusals

    @Test func aRoomThatWouldNotValidateWithThemIsNotAdded() throws {
        try withLibrary { library, directory in
            var record = try create(try cabinets(), in: library, directory)
            // A feature of the found room that already carries the first cabinet's ID.
            record.rooms[0].room = library.features(of: 0, in: record.id)
                .adding(["mu-cab-1"], to: record.rooms[0].room)
            try library.save(record)
            #expect {
                try library.add(
                    0, of: record.id, name: "Made-up Dining", ceilingHeight: record.rooms[0].room.ceilingHeight,
                    roomType: .other, features: ["mu-cab-1"])
            } throws: { error in
                if case ImportLibraryError.objectDoesNotValidate = error { true } else { false }
            }
            #expect(try library.house.rooms().isEmpty)
            #expect(try library.record(record.id).rooms[0].status == .pending)
        }
    }

    /// The object that keeps the room out is named, not the room and not one chosen with it.
    @Test func theObjectThatDoesNotFitIsNamed() throws {
        let export = Export(floors: [
            kitchen([
                .plain("basecabinet15.us", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 1, z: 0.3), uid: "mu-a"),
                // As deep as the kitchen, so its front is at the far wall.
                .plain(
                    "fireplace", width: 1, depth: 3.98, height: 1, at: Vec2(x: 2.5, z: 1.99), uid: "mu-fire"),
            ])
        ])
        try withLibrary { library, directory in
            let record = try create(export, in: library, directory)
            let reading = library.features(of: 0, in: record.id)
            #expect(reading.proposals.allSatisfy { $0.placement == .placed })
            #expect {
                try library.add(
                    0, of: record.id, name: "Made-up Kitchen", ceilingHeight: 2.5, roomType: .other,
                    features: ["mu-a", "mu-fire"])
            } throws: { error in
                let words = (error as? ImportLibraryError)?.description ?? ""
                return words.hasPrefix("This object keeps the room from being added: Fireplace against ")
                    && words.contains("faces a wall") && !words.contains("Base cabinet")
            }
            #expect(try library.house.rooms().isEmpty)
        }
    }

    /// Read under another ceiling, what hangs fits under it.
    @Test func theObjectsAreReadUnderTheCeilingTyped() throws {
        let export = Export(floors: [
            kitchen([
                .plain("wallcabinet", width: 0.8, depth: 0.3, height: 0.762, at: Vec2(x: 2, z: 0.15), uid: "mu-wall")
            ])
        ])
        try withLibrary { library, directory in
            let record = try create(export, in: library, directory)
            let low = try #require(library.features(of: 0, in: record.id, ceilingHeight: 2.1).proposals.first)
            #expect(abs((low.feature.elevation ?? 0) - (2.1 - 0.762)) < 1e-9)
            // A height no room can have reads the plan's.
            #expect(
                library.features(of: 0, in: record.id, ceilingHeight: -1) == library.features(of: 0, in: record.id))
        }
    }

    @Test func aChosenObjectThePlanDoesNotPlaceIsRefused() throws {
        try withLibrary { library, directory in
            let record = try create(try cabinets(), in: library, directory)
            #expect(throws: ImportLibraryError.unknownFeature("mu-cab-99")) {
                try library.add(
                    0, of: record.id, name: "Made-up Dining", ceilingHeight: record.rooms[0].room.ceilingHeight,
                    roomType: .other, features: ["mu-cab-1", "mu-cab-99"])
            }
            #expect(try library.house.rooms().isEmpty)
        }
    }

    // MARK: Reading

    @Test func aCaptureRoomHasNoFeatures() throws {
        try withLibrary { library, directory in
            var record = try create(try cabinets(), in: library, directory)
            #expect(library.features(of: 9, in: record.id) == .none)
            #expect(library.features(of: 0, in: "20260101-000000") == .none)
            record.kind = .visionPro
            try library.save(record)
            #expect(library.features(of: 0, in: record.id) == .none)
        }
    }

    @Test func theHousesCatalogNamesAreUsed() throws {
        try withLibrary { library, directory in
            let record = try create(try cabinets(), in: library, directory)
            #expect(library.features(of: 0, in: record.id).proposals.count == 9)
            let names = #"{ "furniture-00000000-0000-4000-8000-00000000000c": "Base Cabinet 15\"" }"#
            try Data(names.utf8).write(to: library.url.appending(path: SymbolNames.fileName))
            let reading = library.features(of: 0, in: record.id)
            #expect(reading.proposals.count == 10 && reading.proposals.last?.matchedByName == true)
        }
    }

    @Test func twoFloorsOfOneNameKeepTheirOwnFeatures() throws {
        let cabinet = { (uid: String) in
            Export.FurnitureSpec.plain(
                "basecabinet15.us", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 2, z: 0.3), uid: uid)
        }
        let export = Export(floors: [
            kitchen([cabinet("mu-lower")], uid: "mu-room-1"), kitchen([cabinet("mu-upper")], uid: "mu-room-2"),
        ])
        try withLibrary { library, directory in
            let record = try create(export, in: library, directory)
            #expect(
                record.rooms.indices.map { library.features(of: $0, in: record.id).proposals.map(\.id) }
                    == [["mu-lower"], ["mu-upper"]])
        }
    }

    @Test func featureNumbersStartAboveTheRoomsOwn() throws {
        try withLibrary { library, directory in
            let record = try create(try cabinets(), in: library, directory)
            let reading = library.features(of: 0, in: record.id)
            var room = record.rooms[0].room
            var own = reading.proposals[8].feature
            (own.id, own.kind, own.sourceUID) = ("baseCabinet-4", .baseCabinet, nil)
            room.fixedFeatures = [own]
            let ids = { (room: Room) in room.fixedFeatures.map(\.id) }
            #expect(
                ids(reading.adding(["mu-cab-1", "mu-cab-6"], to: room)) == [
                    "baseCabinet-4", "baseCabinet-5", "wallCabinet-1",
                ])
            #expect(
                ids(reading.adding(["mu-cab-1"], to: room, usedIDs: ["baseCabinet-7", "wall-9"])) == [
                    "baseCabinet-4", "baseCabinet-8",
                ])
            #expect(reading.adding([], to: room) == room)
        }
    }

    /// Shelving is counted in sets, wherever a count of it is said.
    @Test func shelvingIsCountedInSets() throws {
        func shelf(_ index: Int, isHung: Bool = false, kind: FixedFeature.Kind = .shelving) -> FeatureProposal {
            FeatureProposal(
                id: "mu-\(index)\(isHung ? "-hung" : "")", symbol: "made-up", words: "Built-in shelving",
                feature: FixedFeature(
                    id: "", kind: kind,
                    footprint: OrientedBox(
                        center: Vec2(x: 1 + 0.6 * Double(index), z: 0.15), width: 0.6, depth: 0.3, yawDegrees: 0),
                    height: isHung ? 0.7 : 0.9, blocksFloor: !isHung, elevation: isHung ? 1.4 : nil),
                heightFromFile: true, isExact: true, placement: .placed)
        }
        let room = try fixtureCatalog.room("living-rect").validated()
        func title(_ proposals: [FeatureProposal]) throws -> String {
            let groups = FeatureProposalGroups.groups(of: proposals, in: room)
            #expect(groups.count == 1)
            return try #require(groups.first).title
        }
        let standing = try title([shelf(0), shelf(1)])
        #expect(standing.hasPrefix("Built-in shelving along ") && standing.contains(": 2 sets, "), "\(standing)")
        let cabinets = [shelf(0, kind: .baseCabinet), shelf(1, kind: .baseCabinet)]
        #expect(try title(cabinets + [shelf(0, isHung: true)]).hasSuffix(", with 1 set of built-in shelves"))
        #expect(
            try title(cabinets + [shelf(0, isHung: true), shelf(1, isHung: true)])
                .hasSuffix(", with 2 sets of built-in shelves"))
    }
}
