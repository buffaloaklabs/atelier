import Foundation
import Testing

@testable import AtelierCore

/// A window's covering (decision 880), coverings on a room and a door's glass (decision 881), and a layout's proposed
/// coverings with the one reader that resolves them (decision 882).
struct CoveringContractTests {
    static let linen = WindowCovering(
        type: .drapery, mount: .outside, opacity: .lightFiltering, material: "linen",
        color: LabColor(l: 92, a: 1, b: 6), description: "warm white linen drapery, floor length", length: .floor,
        product: CoveringProduct(catalogID: "example-shades", entryID: "linen-1", name: "Example Linen"),
        source: .designer)
    static let honeycomb = WindowCovering(type: .honeycomb, mount: .inside, source: .lab)
    static let bare = WindowCovering(type: .none, source: .lab)

    static func covered(_ coverings: [OpeningCovering]) -> Room {
        var room = Samples.room
        room.coverings = coverings
        return room
    }

    static func glazedRoom() -> Room {
        var room = Samples.room
        room.openings[0].glazed = true
        return room
    }

    private func paths(_ room: Room) -> [String] { room.normalized().issues.map(\.path) }

    // MARK: The covering

    @Test func aCoveringRoundTrips() throws {
        for covering in [Self.linen, Self.honeycomb, Self.bare] {
            let data = try ContractCoding.encoder.encode(covering)
            #expect(try ContractCoding.decoder.decode(WindowCovering.self, from: data) == covering)
        }
        let text = String(decoding: try ContractCoding.encoder.encode(Self.bare), as: UTF8.self)
        #expect(text.contains("\"type\" : \"none\""))
        #expect(!text.contains("mount"))
        let imported = WindowCovering(type: .woodBlind, source: .imported(from: .houseProject, value: "wood"))
        let data = try ContractCoding.encoder.encode(imported)
        #expect(String(decoding: data, as: UTF8.self).contains("houseProject"))
        #expect(try ContractCoding.decoder.decode(WindowCovering.self, from: data) == imported)
    }

    @Test func aCoveringsProblemsAreReportedWithTheirPaths() {
        var covering = WindowCovering(
            type: .roller, material: "  ", color: LabColor(l: 120, a: 0, b: 0),
            description: String(repeating: "x", count: 301), length: .floor,
            product: CoveringProduct(catalogID: "", entryID: "e", name: " "), source: .image)
        var issues = IssueList()
        covering.check(at: "/c", into: &issues)
        #expect(
            Set(issues.items.map(\.path))
                == [
                    "/c/material", "/c/color/l", "/c/description", "/c/length", "/c/product/catalogID",
                    "/c/product/name", "/c/source",
                ])
        covering = Self.linen
        issues = IssueList()
        covering.check(at: "/c", into: &issues)
        #expect(issues.isEmpty)
    }

    @Test func aSurfaceFinishRefusesTheCoveringsOwnSources() {
        for source in [FinishSource.designer, .imported(from: .houseProject, value: "wood")] {
            var issues = IssueList()
            SurfaceFinish(kind: .paint, source: source).check(at: "/f", into: &issues)
            #expect(!issues.isEmpty, "\(source)")
        }
    }

    @Test func everyTypeHasAValidDefaultColor() {
        for type in CoveringType.allCases {
            var issues = IssueList()
            type.defaultColor.check(at: "/c", into: &issues)
            #expect(issues.isEmpty)
        }
        #expect(Self.honeycomb.shownColor == CoveringType.honeycomb.defaultColor)
    }

    // MARK: On the room

    @Test func everyFixtureRoomKeepsItsVersionAndBytes() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        for name in catalog.rooms() {
            let data = try Data(contentsOf: catalog.roomURL(name))
            let room = try ContractCoding.decoder.decode(Room.self, from: data)
            #expect(room.coverings == nil)
            // `bedroom-closets` is version 10 for its closets alone, `dining-cabinets` later still for its cabinets.
            switch name {
            case "bedroom-closets": #expect(room.schemaVersion == 10)
            case "bedroom-closet-shelves": #expect(room.schemaVersion == Room.closetFeaturesSchemaVersion)
            case "dining-cabinets": #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
            default: #expect(room.schemaVersion < 6, "\(name)")
            }
            let text = String(decoding: try ContractCoding.encoder.encode(room), as: UTF8.self)
            #expect(!text.contains("coverings") && !text.contains("glazed") && !text.contains("sourceUID"))
        }
    }

    @Test func coveringsGlassAndASourceUIDEachMakeVersionSix() throws {
        #expect(Room.currentSchemaVersion == Room.closetFeaturesSchemaVersion)
        #expect(Samples.room.schemaVersion == 1)
        let covered = Self.covered([OpeningCovering(openingID: "window-1", covering: Self.honeycomb)])
        #expect(try covered.validated().schemaVersion == 6)
        #expect(try Self.glazedRoom().validated().schemaVersion == 6)
        var tagged = Samples.room
        tagged.openings[2].sourceUID = "made-up-uid-1"
        #expect(try tagged.validated().schemaVersion == 6)
        let data = try ContractCoding.encoder.encode(try covered.validated())
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == covered.validated())
    }

    @Test func aRoomsCoveringsAreValidatedAgainstItsOpenings() {
        let wrong = Self.covered([
            OpeningCovering(openingID: "window-1", covering: Self.honeycomb),
            OpeningCovering(openingID: "window-9", covering: Self.honeycomb),
            OpeningCovering(openingID: "passage-1", covering: Self.honeycomb),
            OpeningCovering(openingID: "door-1", covering: Self.honeycomb),
            OpeningCovering(
                openingID: "window-1", covering: WindowCovering(type: .roller, mount: .onDoor, source: .lab)),
        ])
        #expect(
            Set(paths(wrong))
                == [
                    "/coverings", "/coverings/1/openingID", "/coverings/2/openingID", "/coverings/3/openingID",
                    "/coverings/4/openingID", "/coverings/4/covering/mount",
                ])
        #expect(paths(Self.covered([])) == ["/coverings"])
        var glazed = Self.glazedRoom()
        glazed.coverings = [
            OpeningCovering(openingID: "window-1", covering: Self.honeycomb),
            OpeningCovering(openingID: "door-1", covering: WindowCovering(type: .roller, mount: .onDoor, source: .lab)),
        ]
        #expect(paths(glazed) == ["/coverings"])
        glazed.coverings?.reverse()
        #expect(paths(glazed).isEmpty)
        var onWindow = Samples.room
        onWindow.openings[2].glazed = true
        onWindow.openings[0].sourceUID = " "
        #expect(Set(paths(onWindow)) == ["/openings/2/glazed", "/openings/0/sourceUID"])
    }

    // MARK: On the layout

    @Test func aLayoutWithProposedCoveringsIsVersionFiveAndBackToOneWhenCleared() throws {
        #expect(Layout.currentSchemaVersion == Layout.designerFinishSchemaVersion)
        var layout = Samples.layout
        layout.proposedCoverings = [OpeningCovering(openingID: "window-1", covering: Self.linen)]
        let proposed = try layout.validated(in: Samples.room)
        #expect(proposed.schemaVersion == 5)
        let data = try ContractCoding.encoder.encode(proposed)
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == proposed)
        #expect(proposed.withoutProposals().schemaVersion == 1)
        #expect(proposed.withoutProposals().proposedCoverings == nil)
        layout.proposedCoverings = nil
        layout.schemaVersion = 5
        #expect(try layout.validated(in: Samples.room).schemaVersion == 1)
    }

    @Test func aProposalNamingAnOpeningTheRoomCannotCoverIsReported() {
        var layout = Samples.layout
        layout.proposedCoverings = [
            OpeningCovering(openingID: "door-1", covering: Self.honeycomb),
            OpeningCovering(openingID: "window-7", covering: Self.honeycomb),
        ]
        #expect(throws: ValidationError.self) { try layout.validated(in: Samples.room) }
        do {
            _ = try layout.validated(in: Samples.room)
        } catch {
            #expect(
                Set(error.issues.map(\.path)) == ["/proposedCoverings/0/openingID", "/proposedCoverings/1/openingID"])
        }
        do {
            _ = try layout.validated(in: Self.glazedRoom())
        } catch {
            #expect(error.issues.map(\.path) == ["/proposedCoverings/1/openingID"])
        }
    }

    @Test func effectiveTakesTheLayoutsProposalElseTheRooms() {
        var room = Self.glazedRoom()
        let roller = WindowCovering(type: .roller, mount: .onDoor, source: .lab)
        #expect(OpeningCovering.effective(room: room, layout: nil).isEmpty)
        room.coverings = [OpeningCovering(openingID: "window-1", covering: Self.honeycomb)]
        #expect(OpeningCovering.effective(room: room, layout: nil) == room.coverings)
        var layout = Samples.layout
        #expect(OpeningCovering.effective(room: room, layout: layout) == room.coverings)
        layout.proposedCoverings = [
            OpeningCovering(openingID: "door-1", covering: roller),
            OpeningCovering(openingID: "window-1", covering: Self.bare),
        ]
        // In opening order: door-1 comes before window-1.
        #expect(
            OpeningCovering.effective(room: room, layout: layout) == [
                OpeningCovering(openingID: "door-1", covering: roller),
                OpeningCovering(openingID: "window-1", covering: Self.bare),
            ])
        room.coverings = nil
        layout.proposedCoverings = [OpeningCovering(openingID: "window-1", covering: Self.linen)]
        #expect(
            OpeningCovering.effective(room: room, layout: layout) == [
                OpeningCovering(openingID: "window-1", covering: Self.linen)
            ])
    }
}
