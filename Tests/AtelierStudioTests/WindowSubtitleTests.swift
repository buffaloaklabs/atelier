import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The window's subtitle (decision 413).
struct WindowSubtitleTests {
    @Test func theSubtitleNamesTheHouseAndTheRoomsSize() throws {
        let room = try fixtureCatalog.room("living-rect")
        #expect(WindowSubtitle.text(house: "Fixture House", room: room) == "Fixture House · 14′ 0″ × 16′ 0″")
    }

    @Test func theSubtitleUsesTheBoundingBoxOfAnLShapedRoom() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let width = (room.outline.map(\.x).max() ?? 0) - (room.outline.map(\.x).min() ?? 0)
        let depth = (room.outline.map(\.z).max() ?? 0) - (room.outline.map(\.z).min() ?? 0)
        #expect(
            WindowSubtitle.text(house: "H", room: room)
                == "H · \(Length.feetAndInches(width)) × \(Length.feetAndInches(depth))")
        // Wider than any one of its walls along x.
        #expect(room.walls.allSatisfy { $0.length <= width + 1e-9 })
    }
}
