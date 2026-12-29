import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// `PiecePlacements`: where each piece stands across the house's rooms and layouts, active layouts first.
final class PiecePlacementsTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func choose(_ pieceID: String, on itemID: String, in variant: String) throws {
        let store = try house.store(forRoom: "living-rect")
        var session = try EditSession.open(
            store: store, variant: variant, room: try PreparedRoom(store.room()), profiles: [])
        let piece = try #require(try PieceCatalog(house: house).piece(pieceID))
        guard case .applied = try session.apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece))) else {
            Issue.record("setPiece did not apply")
            return
        }
    }

    @Test func everyItemNamingAPieceIsFound() throws {
        // The inactive layout first, so the order shows the active one is put first.
        try choose("harbor-sofa", on: "sofa-1", in: "walkway-20-inches")
        try choose("harbor-sofa", on: "sofa-1", in: "good")
        try choose("paper-shade-lamp", on: "table-lamp-1", in: "good")
        let read = PiecePlacements.read(house: house)
        #expect(read.problems.isEmpty)
        let harbor = try #require(read.byPiece["harbor-sofa"])
        #expect(harbor.map(\.variant) == ["good", "walkway-20-inches"])
        #expect(harbor.map(\.isActive) == [true, false])
        #expect(harbor.allSatisfy { $0.roomSlug == "living-rect" && $0.itemID == "sofa-1" })
        #expect(read.byPiece["paper-shade-lamp"]?.count == 1)
        #expect(read.byPiece["grand-sofa"] == nil)
        #expect(PiecePlacements.summary(harbor) == "In living-rect")
        #expect(PiecePlacements.summary(Array(harbor.dropFirst())) == "In 1 layout of living-rect")
        #expect(PiecePlacements.summary([]) == "Not placed")
    }

    /// A reading that was replaced stops at its next room (decision 2037).
    @Test func aCanceledReadingStops() async throws {
        try choose("harbor-sofa", on: "sofa-1", in: "good")
        let house = house
        let reading = Task.detached {
            while !Task.isCancelled { await Task.yield() }
            return PiecePlacements.read(house: house).byPiece
        }
        reading.cancel()
        #expect(await reading.value.isEmpty)
    }

    @Test func anUnreadableRoomIsListedNotThrown() throws {
        try choose("harbor-sofa", on: "sofa-1", in: "good")
        let package = try house.store(forRoom: "bedroom-rect").url
        try Data("not json".utf8).write(to: package.appending(path: "project.json"))
        let read = PiecePlacements.read(house: house)
        #expect(read.problems.count == 1)
        #expect(read.problems.first?.hasPrefix("bedroom-rect") == true)
        #expect(read.byPiece["harbor-sofa"]?.count == 1)
    }
}
