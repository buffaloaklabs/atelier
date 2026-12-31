import Foundation
import Testing

@testable import AtelierCore

/// A layout's proposed finish may be the designer's, at versions of its own; a room's never is (decision 1263).
struct DesignerFinishTests {
    static let green = LabColor(l: 52, a: -18, b: 14)
    static let designed = SurfaceFinish(
        kind: .paint, color: green, lrv: 20, name: "Made-up Sage", source: .designer)
    static let typed = SurfaceFinish(kind: .paint, color: green, source: .hex)
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    /// The designer's finish in each place a proposal holds one.
    static let everyPlace = [
        RoomSurfaces(floor: SurfaceFinish(kind: .wood, color: green, source: .designer)),
        RoomSurfaces(walls: designed),
        RoomSurfaces(walls: typed, wallFinishes: [WallFinish(wallID: "wall-3", finish: designed)]),
    ]

    private func proposing(_ surfaces: RoomSurfaces?, on layout: Layout = Samples.layout) -> Layout {
        var copy = layout
        copy.proposedSurfaces = surfaces
        return copy
    }

    private func issues(_ value: some Encodable, against schema: JSONSchema) throws -> [ValidationIssue] {
        JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(value), against: schema, definitions: ContractSchemas.definitions)
    }

    private func roomPaths(_ surfaces: RoomSurfaces) -> [String] {
        var room = Samples.room
        room.surfaces = surfaces
        do {
            _ = try room.validated()
            return []
        } catch {
            return error.issues.map(\.path)
        }
    }

    // MARK: On a layout

    @Test func aLayoutProposalMayBeTheDesigners() throws {
        #expect(Layout.designerFinishSchemaVersion == 9)
        for surfaces in Self.everyPlace {
            #expect(surfaces.hasDesignerFinish)
            let layout = try proposing(surfaces).validated(in: Samples.room)
            #expect(layout.schemaVersion == 9)
            #expect(layout.proposedSurfaces == surfaces)
            let data = try ContractCoding.encoder.encode(layout)
            #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == layout)
            #expect(try issues(layout, against: Layout.jsonSchema) == [])
        }
    }

    @Test func aLayoutWithoutADesignerFinishKeepsItsVersion() throws {
        let image = SurfaceFinish(kind: .paint, source: .image, image: Samples.wallImage)
        let floorImage = SurfaceFinish(kind: .wood, source: .image, image: Samples.wallImage)
        let cases: [(RoomSurfaces?, Int)] = [
            (nil, 1), (RoomSurfaces(walls: Self.typed), 2), (RoomSurfaces(walls: image), 3),
            (RoomSurfaces(floor: floorImage), 7),
        ]
        for (surfaces, version) in cases {
            #expect(surfaces?.hasDesignerFinish != true)
            #expect(try proposing(surfaces).validated(in: Samples.room).schemaVersion == version)
            #expect(Layout.schemaVersion(forProposedSurfaces: surfaces) == version)
        }
        var covered = Samples.layout
        covered.proposedCoverings = [
            OpeningCovering(openingID: "window-1", covering: WindowCovering(type: .roman, source: .designer))
        ]
        // A covering of the designer's is an older version's (decision 882).
        #expect(try covered.validated(in: Samples.room).schemaVersion == 5)
    }

    @Test func aDesignerFinishOutranksEveryOtherReasonForAVersion() throws {
        var layout = proposing(
            RoomSurfaces(
                floor: SurfaceFinish(kind: .wood, source: .image, image: Samples.wallImage), walls: Self.designed))
        layout.proposedCoverings = [
            OpeningCovering(openingID: "window-1", covering: WindowCovering(type: .roman, source: .designer))
        ]
        #expect(try layout.validated(in: Samples.room).schemaVersion == 9)
        #expect(Layout.schemaVersion(forProposedSurfaces: layout.proposedSurfaces) == 9)
        #expect(
            Layout.schemaVersion(
                forProposedSurfaces: layout.proposedSurfaces, items: layout.items,
                proposedCoverings: layout.proposedCoverings) == 9)
    }

    /// Both an ignored finding (version 8, decision 1403) and the designer's finish: the higher, and each way of
    /// leaving one out falls to what the other needs.
    @Test func aDesignerFinishAndAnIgnoredFindingAreVersionNine() throws {
        let both = try proposing(RoomSurfaces(walls: Self.designed), on: Samples.layoutWithIgnores)
            .validated(in: Samples.room)
        #expect(both.ignoredFindings?.isEmpty == false)
        #expect(both.schemaVersion == 9 && both.lowestSchemaVersion == 9)
        #expect(try issues(both, against: Layout.jsonSchema) == [])
        let built = Layout(
            id: both.id, roomID: both.roomID, name: both.name, items: both.items, zones: both.zones,
            provenance: both.provenance, proposedSurfaces: both.proposedSurfaces, ignoredFindings: both.ignoredFindings)
        #expect(built.schemaVersion == 9)

        #expect(both.withoutIgnoredFindings().schemaVersion == 9)
        #expect(both.withoutProposedSurfaces().schemaVersion == Layout.ignoredFindingsSchemaVersion)
        #expect(both.withoutProposals().schemaVersion == Layout.ignoredFindingsSchemaVersion)
        #expect(both.withoutProposals().withoutIgnoredFindings().schemaVersion == 1)
        #expect(both.withoutIgnoredFindings().withoutProposals().schemaVersion == 1)
        // The designer's finish typed over by a person leaves the ignore's version.
        let edited = proposing(RoomSurfaces(walls: Self.typed), on: both)
        #expect(try edited.validated(in: Samples.room).schemaVersion == Layout.ignoredFindingsSchemaVersion)
    }

    @Test func aLayoutNewerThanTheNewestIsRefused() throws {
        #expect(Layout.currentSchemaVersion == Layout.coveringMakeSchemaVersion)
        #expect(Layout.currentSchemaVersion > Layout.ignoredFindingsSchemaVersion)
        var newer = proposing(RoomSurfaces(walls: Self.designed))
        newer.schemaVersion = Layout.currentSchemaVersion + 1
        #expect {
            try newer.validated(in: Samples.room)
        } throws: { error in
            (error as? ValidationError)?.issues.map(\.path) == ["/schemaVersion"]
        }
    }

    @Test func aFinishIsNeverFromTheHouseProject() throws {
        let finish = SurfaceFinish(
            kind: .paint, color: Self.green, source: .imported(from: .houseProject, value: "Made-up"))
        #expect(roomPaths(RoomSurfaces(walls: finish)) == ["/surfaces/walls/source/from"])
        #expect {
            try proposing(RoomSurfaces(walls: finish)).validated(in: Samples.room)
        } throws: { error in
            (error as? ValidationError)?.issues.map(\.path) == ["/proposedSurfaces/walls/source/from"]
        }
        #expect(try !issues(finish, against: SurfaceFinish.jsonSchema).isEmpty)
    }

    // MARK: On a room

    @Test func aRoomRefusesADesignerFinish() throws {
        #expect(
            Self.everyPlace.map(roomPaths) == [
                ["/surfaces/floor/source"], ["/surfaces/walls/source"], ["/surfaces/wallFinishes/0/finish/source"],
            ])
        // The room's version does not rise for a source it refuses.
        var room = Samples.room
        room.surfaces = RoomSurfaces(walls: Self.designed)
        #expect(room.lowestSchemaVersion == 3)
    }

    /// The ways a room's finishes change: an answer, the store's `replaceRoom` that writes it (decision 352) and an
    /// update from a newer plan (decision 1047). Each refuses, and nothing is written.
    @Test func noWriteOfTheRoomTakesADesignerFinish() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let store = try ProjectStore.create(
            at: directory.appendingPathComponent("Living.atelier"), name: "Living room",
            room: try Samples.room.validated())
        let room = try store.room()
        let answer = RoomAnswer.surfaces(RoomSurfaces(walls: Self.designed))
        #expect(throws: RoomAnswerError.self) { try room.answering(answer) }
        var answered = room
        answered.surfaces = RoomSurfaces(walls: Self.designed)
        let refusal: (any Error) -> Bool = { error in
            guard case .invalid(let file, let reason) = error as? ProjectStoreError else { return false }
            return file == "room.json" && reason.contains("/surfaces/walls/source")
        }
        #expect {
            try store.replaceRoom(
                with: answered, expecting: room,
                recording: HistoryEntry(timestamp: Self.date, variant: "main", roomAnswer: answer, actor: .user))
        } throws: {
            refusal($0)
        }
        #expect {
            try store.updateRoom(
                RoomUpdateWrite(
                    room: answered, expected: room, variants: [], activeVariant: nil,
                    record: RoomUpdateRecord(
                        importID: "20261222-120000", foundRoom: "Made-up Living", floor: nil, sourceUID: nil,
                        beforeFile: "", addedVariants: []),
                    historyVariant: "main", timestamp: Self.date))
        } throws: {
            refusal($0)
        }
        #expect(try store.room() == room)
        #expect(try store.history().isEmpty)
    }

    // MARK: In the history

    @Test func aSetSurfacesLineWithADesignerFinishIsNineteen() throws {
        #expect(HistoryEntry.designerFinishSchemaVersion == 19)
        // The newest a line is written at; the numbers below it are not contiguous (none is 15).
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.coveringMakeSchemaVersion)
        let tiled = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .image, image: Samples.wallImage), walls: Self.designed)
        for surfaces in Self.everyPlace + [tiled] {
            for request in [nil, EditRequestRecord(words: "Try a sage wall", requested: .setSurfaces(surfaces))] {
                let line = HistoryEntry(
                    timestamp: Self.date, variant: "main", operation: .setSurfaces(surfaces), actor: .designer,
                    request: request)
                #expect(line.schemaVersion == 19)
                let data = try ContractCoding.encoder.encode(line)
                #expect(try ContractCoding.decoder.decode(HistoryEntry.self, from: data) == line)
                #expect(try issues(line, against: HistoryEntry.jsonSchema) == [])
            }
        }
        let typed = HistoryEntry(
            timestamp: Self.date, variant: "main", operation: .setSurfaces(RoomSurfaces(walls: Self.typed)),
            actor: .user)
        #expect(typed.schemaVersion == HistoryEntry.roomSurfacesSchemaVersion)
    }

    @Test func anEditSetsTheDesignersFinishAndTakesItAway() throws {
        let room = try PreparedRoom(Samples.room.validated())
        let set = try #require(
            EditApplier.apply(
                [.setSurfaces(RoomSurfaces(walls: Self.designed))], to: Samples.layoutWithIgnores, in: room
            ).layout)
        #expect(set.schemaVersion == 9)
        let cleared = try #require(EditApplier.apply([.setSurfaces(nil)], to: set, in: room).layout)
        #expect(cleared.schemaVersion == Layout.ignoredFindingsSchemaVersion)
    }
}
