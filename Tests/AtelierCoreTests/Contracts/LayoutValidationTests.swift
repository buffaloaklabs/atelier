import Testing

@testable import AtelierCore

struct LayoutValidationTests {
    private let room = Samples.room

    private func issues(_ layout: Layout) -> [ValidationIssue] {
        do {
            _ = try layout.validated(in: room)
            return []
        } catch {
            return error.issues
        }
    }

    @Test func emptyLayoutIsValid() throws {
        let valid = try makeLayout().validated(in: room)
        #expect(valid.items.isEmpty)
    }

    @Test func sampleLayoutIsValid() throws {
        _ = try Samples.layout.validated(in: room)
    }

    @Test func zeroWidthIsRejected() {
        let found = issues(makeLayout(items: [makeItem(id: "chair-1", width: 0)]))
        #expect(found.contains { $0.path == "/items/0/size/width" && $0.problem.contains("greater than zero") })
    }

    @Test func negativeDepthIsRejected() {
        let found = issues(makeLayout(items: [makeItem(id: "a"), makeItem(id: "chair-1", depth: -0.5)]))
        #expect(found.contains { $0.path == "/items/1/size/depth" && $0.problem.contains("greater than zero") })
    }

    @Test func duplicateItemIDsAreRejected() {
        let found = issues(makeLayout(items: [makeItem(id: "chair-1"), makeItem(id: "chair-1")]))
        #expect(found.contains { $0.path == "/items/1/id" && $0.problem.contains("duplicates item 'chair-1'") })
    }

    @Test func unknownZoneIDIsRejected() {
        let found = issues(makeLayout(items: [makeItem(id: "chair-1", zoneID: "reading")]))
        #expect(found.contains { $0.path == "/items/0/zoneID" && $0.problem.contains("unknown zone 'reading'") })
    }

    @Test func aZoneCannotFaceOneOfItsOwnSeats() {
        let zone = Zone(id: "conversation", purpose: .conversation, focalPoint: .item(id: "sofa-1"))
        let sofa = makeItem(id: "sofa-1", kind: .sofa, width: 2.0, depth: 0.9, zoneID: "conversation")
        let found = issues(makeLayout(items: [sofa], zones: [zone]))
        #expect(found.map(\.path) == ["/zones/0/focalPoint"], "\(found)")
        #expect(found.first?.problem.contains("cannot face itself") == true)
    }

    @Test func aZoneMayFaceASeatOfAnotherZoneOrItsOwnBed() throws {
        let zones = [
            Zone(id: "reading", purpose: .reading, focalPoint: .item(id: "sofa-1")),
            Zone(id: "conversation", purpose: .conversation),
            Zone(id: "sleeping", purpose: .sleeping, focalPoint: .item(id: "bed-1")),
        ]
        let items = [
            makeItem(id: "sofa-1", kind: .sofa, width: 2.0, depth: 0.9, zoneID: "conversation"),
            makeItem(id: "bed-1", kind: .bed, width: 1.5, depth: 2.0, zoneID: "sleeping"),
        ]
        _ = try makeLayout(items: items, zones: zones).validated(in: room)
    }

    @Test func focalPointNamingAMissingItemIsRejected() {
        let zone = Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv-9"))
        let found = issues(makeLayout(zones: [zone]))
        #expect(found.contains { $0.path == "/zones/0/focalPoint" && $0.problem.contains("unknown item 'tv-9'") })
    }

    @Test func focalPointsNamingMissingRoomPartsAreRejected() {
        let zones = [
            Zone(id: "a", purpose: .media, focalPoint: .opening(id: "window-9")),
            Zone(id: "b", purpose: .media, focalPoint: .feature(id: "column-9")),
            Zone(id: "c", purpose: .media, focalPoint: .wallPoint(wallID: "wall-9", offset: 1)),
            Zone(id: "d", purpose: .media, focalPoint: .wallPoint(wallID: "wall-1", offset: 9)),
        ]
        let paths = issues(makeLayout(zones: zones)).map(\.path)
        #expect(paths == ["/zones/0/focalPoint", "/zones/1/focalPoint", "/zones/2/focalPoint", "/zones/3/focalPoint"])
    }

    @Test func nonFiniteCoordinatesAreRejected() {
        let items = [
            makeItem(id: "a", position: Vec2(x: .nan, z: 1)),
            makeItem(id: "b", yawDegrees: .infinity),
        ]
        let found = issues(makeLayout(items: items))
        #expect(found.contains { $0.path == "/items/0/position" && $0.problem.contains("not finite") })
        #expect(found.contains { $0.path == "/items/1/yawDegrees" && $0.problem.contains("not finite") })
    }

    @Test func yawOutsideZeroTo360IsReported() {
        let items = [
            makeItem(id: "a", yawDegrees: -90), makeItem(id: "b", yawDegrees: 360), makeItem(id: "c", yawDegrees: 725),
            makeItem(id: "d", yawDegrees: 359.5),
        ]
        let found = issues(makeLayout(items: items))
        #expect(found.map(\.path) == ["/items/0/yawDegrees", "/items/1/yawDegrees", "/items/2/yawDegrees"])
        #expect(found.allSatisfy { $0.problem.contains("[0, 360)") })
    }

    @Test func validationLeavesAValidLayoutUnchanged() throws {
        let layout = makeLayout(items: [makeItem(id: "a", yawDegrees: 270)])
        #expect(try layout.validated(in: room) == layout)
    }

    @Test func angleNormalizationIsForModelOutput() {
        #expect([-90, 360, 725, 0, 359.5].map(Angle.normalized) == [270, 0, 5, 0, 359.5])
        #expect(Angle.normalized(-0.0).sign == .plus)
    }

    @Test func layoutForAnotherRoomIsRejected() {
        let found = issues(makeLayout(roomID: "room-2"))
        #expect(found.contains { $0.path == "/roomID" && $0.problem.contains("room-2") })
    }

    @Test func badPaletteHexIsRejected() {
        var layout = Samples.layout
        layout.style?.palette.accent.hex = "rust"
        let found = issues(layout)
        #expect(found.contains { $0.path == "/style/palette/accent/hex" })
    }

    @Test func invalidLayoutThrowsRatherThanCrashing() {
        let items = [
            makeItem(id: "a", width: .nan, position: Vec2(x: .infinity, z: -.infinity)),
            makeItem(id: "a", width: -1, depth: 0),
        ]
        #expect(throws: ValidationError.self) { try makeLayout(items: items).validated(in: room) }
    }
}
