import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The hint that Option stands a cushion on what is under it (decision 2067), in `living-rect/good`.
struct StandingHintTests {
    private let overSofa = Vec2(x: 1.8, z: 4.4)

    private func piece(_ kind: FurnitureKind) -> Piece {
        Piece(
            id: "made-up", name: "Made-up", kind: kind, size: ItemSize(width: 0.45, depth: 0.2, height: 0.4),
            status: .considering)
    }

    private func hint(_ kind: FurnitureKind, at point: Vec2, locking lockedID: String? = nil) throws -> String? {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        for index in layout.items.indices where layout.items[index].id == lockedID { layout.items[index].locked = true }
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let preview = PiecePlacing.preview(piece(kind), at: point, in: layout, room: room)
        return StandingHint.hint(for: piece(kind), doing: preview, at: point, in: layout, room: room)
    }

    @Test func aCushionOverASofaSaysHoldOption() throws {
        #expect(try hint(.other, at: overSofa) == "Hold Option to stand it on sofa-1")
    }

    @Test func nothingIsSaidWhereOptionWouldDoNothing() throws {
        #expect(try hint(.other, at: Vec2(x: 3.4, z: 1.4)) == nil)
        #expect(try hint(.other, at: overSofa, locking: "sofa-1") == nil)
        // A chair goes on the floor, whatever it is dragged past.
        #expect(try hint(.diningChair, at: overSofa) == nil)
    }

    @Test func thePiecesRowNamesOption() {
        #expect(StandingHint.rowHelp.contains("holding Option"))
    }
}
