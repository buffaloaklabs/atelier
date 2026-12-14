import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct SidebarGroupsTests {
    private let baseDate = Date(timeIntervalSince1970: 1_790_000_000)

    private func sampleRoom() throws -> Room {
        try fixtureCatalog.room("living-rect").validated()
    }

    private func foundRoom(name: String, floor: String?, status: FoundRoom.Status, room: Room) -> FoundRoom {
        FoundRoom(
            name: name, floor: floor, proposals: .none, ceilingSource: floor == nil ? nil : "from the room",
            unconfirmed: [], issues: [], room: room, log: ExtractionLog(), status: status)
    }

    private func importRecord(
        id: String, kind: ImportSourceKind = .magicPlan, importedAt: Date, rooms: [FoundRoom]
    ) -> ImportRecord {
        ImportRecord(
            id: id, kind: kind, sourcePath: "/made-up/\(id)", importedAt: importedAt, log: ExtractionLog(),
            rooms: rooms)
    }

    private func piece(id: String, name: String, kind: FurnitureKind, status: Piece.Status) -> Piece {
        Piece(
            id: id, name: name, kind: kind, size: ItemSize(width: 1, depth: 0.8, height: 0.8), status: status)
    }

    // MARK: - Floors

    @Test func floorsNoImportsReturnsEmpty() {
        #expect(SidebarGroups.floors(roomSlugs: ["made-up-living", "made-up-bedroom"], imports: []) == [])
    }

    @Test func floorsCapturesOnlyReturnsEmpty() throws {
        let room = try sampleRoom()
        let record = importRecord(
            id: "20261214-100000", kind: .visionPro, importedAt: baseDate,
            rooms: [foundRoom(name: "Made-up Living", floor: nil, status: .added(slug: "made-up-living"), room: room)])
        #expect(SidebarGroups.floors(roomSlugs: ["made-up-living", "made-up-bedroom"], imports: [record]) == [])
    }

    @Test func floorsGroupsInHouseOrderWithOtherRoomsLast() throws {
        let room = try sampleRoom()
        let plan = importRecord(
            id: "20261214-100000", importedAt: baseDate,
            rooms: [
                foundRoom(
                    name: "Made-up Living", floor: "Made-up Downstairs", status: .added(slug: "made-up-living"),
                    room: room),
                foundRoom(
                    name: "Made-up Study", floor: "Made-up Upstairs", status: .added(slug: "made-up-study"),
                    room: room),
                foundRoom(
                    name: "Made-up Bedroom", floor: "Made-up Upstairs", status: .added(slug: "made-up-bedroom"),
                    room: room),
            ])
        let capture = importRecord(
            id: "20261214-100500", kind: .roomPlan, importedAt: baseDate.addingTimeInterval(300),
            rooms: [foundRoom(name: "Made-up Patio", floor: nil, status: .added(slug: "made-up-patio"), room: room)])

        let grouped = SidebarGroups.floors(
            roomSlugs: ["made-up-study", "made-up-patio", "made-up-living", "made-up-bedroom"],
            imports: [plan, capture])
        #expect(
            grouped == [
                SidebarGroups.FloorGroup(title: "Made-up Upstairs", slugs: ["made-up-study", "made-up-bedroom"]),
                SidebarGroups.FloorGroup(title: "Made-up Downstairs", slugs: ["made-up-living"]),
                SidebarGroups.FloorGroup(title: "Other rooms", slugs: ["made-up-patio"]),
            ])

        let withoutOther = SidebarGroups.floors(
            roomSlugs: ["made-up-study", "made-up-living", "made-up-bedroom"], imports: [plan, capture])
        #expect(
            withoutOther == [
                SidebarGroups.FloorGroup(title: "Made-up Upstairs", slugs: ["made-up-study", "made-up-bedroom"]),
                SidebarGroups.FloorGroup(title: "Made-up Downstairs", slugs: ["made-up-living"]),
            ])
    }

    @Test func floorsUsesLatestImportWhenAddedTwice() throws {
        let room = try sampleRoom()
        let older = importRecord(
            id: "20261214-100000", importedAt: baseDate,
            rooms: [
                foundRoom(
                    name: "Made-up Living", floor: "Made-up First Floor", status: .added(slug: "made-up-living"),
                    room: room)
            ])
        let newer = importRecord(
            id: "20261214-100100", importedAt: baseDate.addingTimeInterval(60),
            rooms: [
                foundRoom(
                    name: "Made-up Living", floor: "Made-up Second Floor", status: .added(slug: "made-up-living"),
                    room: room)
            ])
        // Passing older first ensures `floors` sorts by `importedAt` itself.
        let grouped = SidebarGroups.floors(roomSlugs: ["made-up-living"], imports: [older, newer])
        #expect(grouped == [SidebarGroups.FloorGroup(title: "Made-up Second Floor", slugs: ["made-up-living"])])

        let newerCapture = importRecord(
            id: "20261214-100200", kind: .visionPro, importedAt: baseDate.addingTimeInterval(120),
            rooms: [foundRoom(name: "Made-up Living", floor: nil, status: .added(slug: "made-up-living"), room: room)])
        // A later capture has no floor, so the room keeps the floor the MagicPlan import gave it.
        #expect(
            SidebarGroups.floors(roomSlugs: ["made-up-living"], imports: [older, newerCapture])
                == [SidebarGroups.FloorGroup(title: "Made-up First Floor", slugs: ["made-up-living"])])
    }

    @Test func floorsIgnoresSlugsNotInHouse() throws {
        let room = try sampleRoom()
        let record = importRecord(
            id: "20261214-100000", importedAt: baseDate,
            rooms: [
                foundRoom(
                    name: "Made-up Deleted", floor: "Made-up Attic", status: .added(slug: "made-up-deleted"),
                    room: room),
                foundRoom(name: "Made-up Pending", floor: "Made-up Basement", status: .pending, room: room),
                foundRoom(name: "Made-up Skipped", floor: "Made-up Basement", status: .skipped, room: room),
            ])
        #expect(SidebarGroups.floors(roomSlugs: ["made-up-living"], imports: [record]) == [])

        let withHouseRoom = importRecord(
            id: "20261214-100100", importedAt: baseDate.addingTimeInterval(60),
            rooms: [
                foundRoom(
                    name: "Made-up Living", floor: "Made-up Main", status: .added(slug: "made-up-living"), room: room)
            ])
        let grouped = SidebarGroups.floors(roomSlugs: ["made-up-living"], imports: [record, withHouseRoom])
        #expect(grouped == [SidebarGroups.FloorGroup(title: "Made-up Main", slugs: ["made-up-living"])])
    }

    // MARK: - Kinds

    @Test func kindsEmptyInputReturnsEmpty() {
        #expect(SidebarGroups.kinds([]) == [])
    }

    @Test func kindsGroupsCountsAndOrdersInside() {
        let pieces = [
            piece(id: "oak-table", name: "Made-up Oak Table", kind: .coffeeTable, status: .chosen),
            piece(id: "zebra-sofa", name: "Made-up Zebra Sofa", kind: .sofa, status: .owned),
            piece(id: "alpha-sofa", name: "Made-up Alpha Sofa", kind: .sofa, status: .considering),
            piece(id: "beta-sofa", name: "Made-up Beta Sofa", kind: .sofa, status: .chosen),
            piece(id: "cedar-sofa", name: "Made-up Cedar Sofa", kind: .sofa, status: .owned),
            piece(id: "lounge-chair", name: "Made-up Lounge Chair", kind: .armchair, status: .considering),
        ]

        let groups = SidebarGroups.kinds(pieces)
        #expect(groups.map(\.kind) == [.armchair, .coffeeTable, .sofa])
        #expect(groups.map(\.title) == ["Armchair (1)", "Coffee table (1)", "Sofa (4)"])
        #expect(groups[2].pieces.map(\.id) == ["cedar-sofa", "zebra-sofa", "beta-sofa", "alpha-sofa"])
    }
}
